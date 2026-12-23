import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Small requests, such as asking for the newest version. Stricter than downloads: no redirect to
/// another host, 10 s until the answer starts, 30 s in all, and one more try when the server is busy.
///
/// Nothing in the app uses it yet. The version check of phase 4 will.
public struct Gateway: Sendable {
    let policy: EgressPolicy
    var firstByte: Duration = .seconds(10)
    var total: Duration = .seconds(30)
    let log: EgressLog

    public init(policy: EgressPolicy, log: @escaping EgressLog = { _ in }) {
        self.policy = policy
        self.log = log
    }

    public func fetch(_ url: URL, maxBytes: Int = 1 << 20) async throws -> Data {
        guard policy.allows(url) else { throw EgressError.hostNotAllowed }
        let deadline = ContinuousClock.now + total
        let (data, response) = try await once(url, maxBytes, until: deadline)
        if (200..<300).contains(response.statusCode) { return data }
        guard response.statusCode == 429 || response.statusCode >= 500 else {
            throw EgressError.badStatus(response.statusCode)
        }
        let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 1
        guard wait >= 0, ContinuousClock.now + .seconds(wait) < deadline else {
            throw EgressError.badStatus(response.statusCode)
        }
        try await Task.sleep(for: .seconds(wait))
        let (again, second) = try await once(url, maxBytes, until: deadline)
        guard (200..<300).contains(second.statusCode) else { throw EgressError.badStatus(second.statusCode) }
        return again
    }

    private func once(
        _ url: URL, _ maxBytes: Int, until deadline: ContinuousClock.Instant
    ) async throws -> (Data, HTTPURLResponse) {
        let body = Body()
        let transfer = Transfer(
            Transfer.request(url),
            limits: Transfer.Limits(firstByte: firstByte, idle: total, total: deadline - .now),
            mayRedirect: { [policy] in policy.allowsRedirect(from: url, to: $0) },
            handler: Transfer.Handler(
                response: { _ in },
                data: { part in
                    guard body.append(part) <= maxBytes else { throw EgressError.tooLarge }
                }))
        let response = try await transfer.run(log: log)
        return (body.data, response)
    }

    private final class Body: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = Data()
        var data: Data { lock.withLock { stored } }
        func append(_ part: Data) -> Int {
            lock.withLock {
                stored.append(part)
                return stored.count
            }
        }
    }
}
