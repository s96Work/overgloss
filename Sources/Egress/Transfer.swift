import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One request, from start to end, with our own rules for redirects and time limits.
final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Limits: Sendable {
        /// Until the answer starts.
        var firstByte: Duration
        /// Without any news after that.
        var idle: Duration
        var total: Duration?
    }

    /// Both run on the session's own queue, one at a time. Throwing ends the transfer.
    struct Handler: Sendable {
        let response: @Sendable (HTTPURLResponse) throws -> Void
        let data: @Sendable (Data) throws -> Void
    }

    private struct State {
        var continuation: CheckedContinuation<HTTPURLResponse, any Error>?
        var task: URLSessionDataTask?
        var response: HTTPURLResponse?
        /// The first reason to stop wins over whatever the system reports after it.
        var failure: (any Error)?
        var lastNews = ContinuousClock.now
        var bytes: Int64 = 0
        /// False until the system was told to start, so before anything left.
        var hasStarted = false
    }

    private let request: URLRequest
    private let mayStart: @Sendable () -> Bool
    private let mayRedirect: @Sendable (URL) -> Bool
    private let limits: Limits
    private let usesProxies: Bool
    private let handler: Handler
    private let lock = NSLock()
    private var state = State()
    private let started = ContinuousClock.now

    init(
        _ request: URLRequest, limits: Limits, usesProxies: Bool = true, mayStart: @escaping @Sendable () -> Bool = { true },
        mayRedirect: @escaping @Sendable (URL) -> Bool, handler: Handler
    ) {
        self.request = request
        self.limits = limits
        self.usesProxies = usesProxies
        self.mayStart = mayStart
        self.mayRedirect = mayRedirect
        self.handler = handler
    }

    /// No cookies, no cache, no stored logins, and nothing in the headers about the user.
    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.setValue("Overgloss", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.httpShouldHandleCookies = false
        return request
    }

    static func configuration(usesProxies: Bool = true) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        // An empty list, unlike none, also switches off the ones from System Settings.
        if !usesProxies { configuration.connectionProxyDictionary = [:] }
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        // Our own clock decides. These only have to be longer.
        configuration.timeoutIntervalForRequest = 600
        configuration.timeoutIntervalForResource = 7 * 24 * 3600
        return configuration
    }

    /// Returns when the last byte was handled. Logs the request however it ends, once it started.
    func run(log: EgressLog) async throws -> HTTPURLResponse {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: Self.configuration(usesProxies: usesProxies), delegate: self, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        let watch = Task { await self.watch() }
        defer { watch.cancel() }
        defer {
            let (status, bytes, hasStarted) = lock.withLock { (state.response?.statusCode ?? 0, state.bytes, state.hasStarted) }
            if hasStarted {
                log(
                    EgressRecord(
                        host: request.url.flatMap(EgressPolicy.host) ?? "", status: status,
                        milliseconds: Int((ContinuousClock.now - started) / .milliseconds(1)), bytes: bytes))
            }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request)
                let isStopped: Bool = lock.withLock {
                    state.continuation = continuation
                    state.task = task
                    state.lastNews = .now
                    return state.failure != nil
                }
                // Asked last, and outside the lock: it looks at the user's settings.
                if !isStopped, !mayStart() { stop(EgressError.withdrawn) }
                let refusal: (any Error)? = lock.withLock {
                    guard let failure = state.failure else {
                        state.hasStarted = true
                        return nil
                    }
                    return failure
                }
                guard let refusal else { return task.resume() }
                // The system may never report the end of a task that never started.
                task.cancel()
                let waiting = lock.withLock {
                    defer { state.continuation = nil }
                    return state.continuation
                }
                waiting?.resume(throwing: refusal)
            }
        } onCancel: {
            stop(EgressError.cancelled)
        }
    }

    private func stop(_ error: any Error) {
        let task: URLSessionDataTask? = lock.withLock {
            if state.failure == nil { state.failure = error }
            return state.task
        }
        task?.cancel()
    }

    private func watch() async {
        let shortest = [limits.firstByte, limits.idle, limits.total ?? limits.idle].min() ?? limits.idle
        let step = max(.milliseconds(10), min(.seconds(1), shortest / 5))
        while !Task.isCancelled {
            try? await Task.sleep(for: step)
            let now = ContinuousClock.now
            let isLate = lock.withLock {
                let limit = state.response == nil ? limits.firstByte : limits.idle
                if let total = limits.total, now - started > total { return true }
                return now - state.lastNews > limit
            }
            if isLate { return stop(EgressError.timedOut) }
        }
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let url = newRequest.url, mayRedirect(url) else {
            completionHandler(nil)
            return stop(EgressError.hostNotAllowed)
        }
        // Our headers, not the ones the system made up, and never a referrer.
        var next = Self.request(url)
        next.setValue(request.value(forHTTPHeaderField: "Range"), forHTTPHeaderField: "Range")
        completionHandler(next)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let response = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return stop(EgressError.offline)
        }
        lock.withLock {
            state.response = response
            state.lastNews = .now
        }
        do {
            try handler.response(response)
            completionHandler(.allow)
        } catch {
            completionHandler(.cancel)
            stop(error)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let hasStopped = lock.withLock {
            state.lastNews = .now
            state.bytes += Int64(data.count)
            return state.failure != nil
        }
        guard !hasStopped else { return }
        do { try handler.data(data) } catch { stop(error) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, result): (CheckedContinuation<HTTPURLResponse, any Error>?, Result<HTTPURLResponse, any Error>) =
            lock.withLock {
                let waiting = state.continuation
                state.continuation = nil
                if let failure = state.failure { return (waiting, .failure(failure)) }
                if let error { return (waiting, .failure(Self.mapped(error))) }
                guard let response = state.response else { return (waiting, .failure(EgressError.offline)) }
                return (waiting, .success(response))
            }
        continuation?.resume(with: result)
    }

    private static func mapped(_ error: any Error) -> EgressError {
        switch (error as? URLError)?.code {
        case .cancelled: .cancelled
        case .timedOut: .timedOut
        default: .offline
        }
    }
}
