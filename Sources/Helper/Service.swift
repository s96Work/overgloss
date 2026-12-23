#if os(macOS)
import Foundation
import HelperCore
import LlamaRuntime
import TesseractRuntime

enum Shared {
    static let host = ModelHost { try LlamaModel($0, $1) }
    /// Has its own threads, so a line is read while a translation is being written.
    static let reading = ReadingHost { try TesseractReader(name: $0, model: $1) }

    /// Gives memory back when the Mac runs short of it.
    static func watchMemory() {
        let pressure = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical], queue: .global())
        pressure.setEventHandler {
            let event = pressure.data
            if event.contains(.critical) {
                host.memoryPressure(isCritical: true)
                reading.release()
            } else if event.contains(.warning) {
                host.memoryPressure(isCritical: false)
            } else {
                host.memoryIsFine()
            }
        }
        pressure.activate()
    }
}

/// One for each connection, so that text goes back to the app that asked.
final class Connection: NSObject, HelperProtocol {
    private weak var connection: NSXPCConnection?
    init(_ connection: NSXPCConnection) { self.connection = connection }

    func health(reply: @escaping @Sendable (Data) -> Void) {
        reply(HelperReply<HelperHealth>(.success(Shared.host.health)).data)
    }

    func loadModel(_ file: FileHandle, spec: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard let spec = try? JSONDecoder().decode(ModelSpec.self, from: spec) else {
            return reply(HelperReply<LoadReport>(.failure(.failed)).data)
        }
        Shared.host.load(file, spec) { reply(HelperReply($0).data) }
    }

    func generate(_ ticket: UUID, request: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard let request = try? JSONDecoder().decode(GenerateRequest.self, from: request) else {
            return reply(HelperReply<GenerateResult>(.failure(.failed)).data)
        }
        let client = connection?.remoteObjectProxyWithErrorHandler { _ in Shared.host.cancel(ticket) } as? HelperClientProtocol
        nonisolated(unsafe) let output = client
        Shared.host.generate(ticket, request, wrote: { output?.wrote($0, ticket: ticket) }, done: { reply(HelperReply($0).data) })
    }

    func loadReadingModel(_ file: FileHandle, id: String, reply: @escaping @Sendable (Data) -> Void) {
        reply(HelperReply(Shared.reading.load(file, id: id)).data)
    }

    func readLine(_ request: Data, pixels: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard let request = try? JSONDecoder().decode(ReadLineRequest.self, from: request) else {
            return reply(HelperReply<ReadLineResult>(.failure(.failed)).data)
        }
        Shared.reading.read(request, pixels: pixels) { reply(HelperReply($0).data) }
    }

    func cancel(_ ticket: UUID) { Shared.host.cancel(ticket) }
    func unload(reply: @escaping @Sendable () -> Void) { Shared.host.unload(done: reply) }
    func quit() { _exit(0) }
}

final class ConnectionDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = Connection(connection)
        connection.remoteObjectInterface = NSXPCInterface(with: HelperClientProtocol.self)
        connection.resume()
        return true
    }
}
#endif
