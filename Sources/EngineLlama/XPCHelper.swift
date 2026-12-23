#if os(macOS)
import Foundation
import HelperCore

/// The helper process inside the app bundle. macOS starts it with the first message, and again
/// after it crashed or was ended.
public final class XPCHelper: HelperConnection, ReadingConnection, @unchecked Sendable {
    /// Receives text while a model writes.
    private final class Inbox: NSObject, HelperClientProtocol, @unchecked Sendable {
        private let lock = NSLock()
        private var readers: [UUID: @Sendable (String) -> Void] = [:]

        func set(_ reader: (@Sendable (String) -> Void)?, for ticket: UUID) { lock.withLock { readers[ticket] = reader } }
        func wrote(_ text: String, ticket: UUID) { lock.withLock { readers[ticket] }?(text) }
    }

    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private let inbox = Inbox()

    public init() {}

    deinit { connection?.invalidate() }

    private func currentConnection() -> NSXPCConnection {
        lock.withLock {
            if let connection { return connection }
            let new = NSXPCConnection(serviceName: HelperName.service)
            new.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
            new.exportedInterface = NSXPCInterface(with: HelperClientProtocol.self)
            new.exportedObject = inbox
            // An interrupted connection starts the helper again by itself. An invalid one is gone for good.
            let id = ObjectIdentifier(new)
            new.invalidationHandler = { [weak self] in self?.forget(id) }
            new.resume()
            connection = new
            return new
        }
    }

    private func forget(_ id: ObjectIdentifier) {
        lock.withLock { if connection.map(ObjectIdentifier.init) == id { connection = nil } }
    }

    /// Whichever comes first, the answer or the news that the helper is gone.
    private final class Once<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value, any Error>?
        init(_ continuation: CheckedContinuation<Value, any Error>) { self.continuation = continuation }
        func finish(_ result: Result<Value, HelperFailure>) {
            let waiting = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(with: result.mapError { $0 as any Error })
        }
    }

    private func ask<Value: Sendable>(
        _ work: (any HelperProtocol, Once<Value>) -> Void
    ) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            let proxy = currentConnection().remoteObjectProxyWithErrorHandler { _ in once.finish(.failure(.stopped)) }
            guard let helper = proxy as? any HelperProtocol else { return once.finish(.failure(.failed)) }
            work(helper, once)
        }
    }

    public func health() async throws -> HelperHealth {
        try await ask { helper, once in helper.health { once.finish(HelperReply.decode($0)) } }
    }

    public func load(_ file: FileHandle, _ spec: ModelSpec) async throws -> LoadReport {
        let message = try JSONEncoder().encode(spec)
        return try await ask { helper, once in helper.loadModel(file, spec: message) { once.finish(HelperReply.decode($0)) } }
    }

    public func generate(_ request: GenerateRequest, wrote: @escaping @Sendable (String) -> Void) async throws -> GenerateResult {
        let ticket = UUID(), message = try JSONEncoder().encode(request)
        inbox.set(wrote, for: ticket)
        defer { inbox.set(nil, for: ticket) }
        return try await withTaskCancellationHandler {
            try await ask { helper, once in helper.generate(ticket, request: message) { once.finish(HelperReply.decode($0)) } }
        } onCancel: {
            (currentConnection().remoteObjectProxy as? any HelperProtocol)?.cancel(ticket)
        }
    }

    public func unload() async {
        _ = try? await ask { (helper, once: Once<Bool>) in helper.unload { once.finish(.success(true)) } }
    }

    public func loadReadingModel(_ file: FileHandle, id: String) async throws {
        let _: Bool = try await ask { helper, once in
            helper.loadReadingModel(file, id: id) { once.finish(HelperReply.decode($0)) }
        }
    }

    public func readLine(_ request: ReadLineRequest, pixels: Data) async throws -> ReadLineResult {
        let message = try JSONEncoder().encode(request)
        return try await ask { helper, once in helper.readLine(message, pixels: pixels) { once.finish(HelperReply.decode($0)) } }
    }

    public func quit() { (currentConnection().remoteObjectProxy as? any HelperProtocol)?.quit() }
}
#endif
