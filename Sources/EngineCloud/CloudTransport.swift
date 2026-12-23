import Foundation
import OverglossCore

/// The way out. This module has no network code: the app passes in the egress gateway, and tests a fake.
public protocol CloudTransport: Sendable {
    /// Sends one request to the Messages API and returns the answer as it comes. Throws `OverglossError`.
    /// Ending the stream's consumer ends the request.
    func send(_ body: Data, key: CloudKey) -> AsyncThrowingStream<CloudAnswer, any Error>
}

public enum CloudAnswer: Sendable, Equatable {
    /// Comes once, before any data.
    case started(CloudStatus)
    case data(Data)
}

public struct CloudStatus: Sendable, Equatable {
    public let code: Int
    /// In seconds, from `retry-after`.
    public let retryAfter: Double?
    /// From `x-should-retry`.
    public let shouldRetry: Bool?

    public init(code: Int, retryAfter: Double? = nil, shouldRetry: Bool? = nil) {
        self.code = code
        self.retryAfter = retryAfter
        self.shouldRetry = shouldRetry
    }
}
