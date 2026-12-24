import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The one request a cloud engine may make: a POST to Anthropic's Messages API. The address and the headers are
/// fixed here, so no caller can send text anywhere else.
///
/// No redirects, no cookies, no cache, and no proxy from the system settings, which could keep a copy.
public struct CloudGateway: Sendable {
    public enum Part: Sendable, Equatable {
        /// Once, before any data. The two values are the headers `retry-after` and `x-should-retry`.
        case started(status: Int, retryAfter: Double?, shouldRetry: Bool?)
        case data(Data)
    }

    static let messages = URL(string: "https://api.anthropic.com/v1/messages")
    /// The version of the API that the request and the answers are written for.
    static let version = "2026-10-21"

    let address: URL?
    let policy: EgressPolicy
    /// While the model thinks, the server sends a sign of life now and then.
    var limits = Transfer.Limits(firstByte: .seconds(30), idle: .seconds(45), total: .seconds(180))
    var maxBytes = 4 << 20
    let log: EgressLog

    public init(log: @escaping EgressLog = { _ in }) {
        self.init(address: Self.messages, policy: .anthropic, log: log)
    }

    /// For tests, which talk to a server on the same machine.
    init(address: URL?, policy: EgressPolicy, log: @escaping EgressLog = { _ in }) {
        self.address = address
        self.policy = policy
        self.log = log
    }

    /// Throws `EgressError`. An answer that isn't 200 comes as parts too, because its body says why.
    ///
    /// `mayLeave` is asked right before the request starts, when everything else is ready. With a no, no connection is
    /// opened and nothing is logged.
    public func send(_ body: Data, key: String, mayLeave: @escaping @Sendable () -> Bool) -> AsyncThrowingStream<Part, any Error> {
        AsyncThrowingStream { output in
            guard let address, policy.allowsPost(address) else { return output.finish(throwing: EgressError.hostNotAllowed) }
            var request = Transfer.request(address)
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue(Self.version, forHTTPHeaderField: "anthropic-version")
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            let counter = Counter(), maxBytes = maxBytes
            let transfer = Transfer(
                request, limits: limits, usesProxies: false, mayStart: mayLeave, mayRedirect: { _ in false },
                handler: Transfer.Handler(
                    response: { response in
                        output.yield(
                            .started(
                                status: response.statusCode,
                                retryAfter: response.value(forHTTPHeaderField: "retry-after").flatMap(Double.init).flatMap { $0 >= 0 ? $0 : nil },
                                shouldRetry: response.value(forHTTPHeaderField: "x-should-retry").flatMap { Bool($0.lowercased()) }))
                    },
                    data: { part in
                        guard counter.add(part.count) <= maxBytes else { throw EgressError.tooLarge }
                        output.yield(.data(part))
                    }))
            let work = Task { [log] in
                do {
                    _ = try await transfer.run(log: log)
                    output.finish()
                } catch {
                    output.finish(throwing: error)
                }
            }
            output.onTermination = { _ in work.cancel() }
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var number = 0
        func add(_ count: Int) -> Int {
            lock.withLock {
                number += count
                return number
            }
        }
    }
}
