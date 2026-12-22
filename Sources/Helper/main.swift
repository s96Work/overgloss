#if os(macOS)
import Foundation
import HelperCore
import LlamaRuntime

// The helper: a separate process in the App Sandbox without any network right. It hosts the C and
// C++ libraries that read text from the screen. Tesseract joins llama.cpp here in phase 2b.

let host = ModelHost { try LlamaModel($0, $1) }

/// One for each connection, so that text goes back to the app that asked.
final class Connection: NSObject, HelperProtocol {
    private weak var connection: NSXPCConnection?
    init(_ connection: NSXPCConnection) { self.connection = connection }

    func health(reply: @escaping @Sendable (Data) -> Void) {
        reply(HelperReply<HelperHealth>(.success(host.health)).data)
    }

    func loadModel(_ file: FileHandle, spec: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard let spec = try? JSONDecoder().decode(ModelSpec.self, from: spec) else {
            return reply(HelperReply<LoadReport>(.failure(.failed)).data)
        }
        host.load(file, spec) { reply(HelperReply($0).data) }
    }

    func generate(_ ticket: UUID, request: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard let request = try? JSONDecoder().decode(GenerateRequest.self, from: request) else {
            return reply(HelperReply<GenerateResult>(.failure(.failed)).data)
        }
        let client = connection?.remoteObjectProxyWithErrorHandler { _ in host.cancel(ticket) } as? HelperClientProtocol
        nonisolated(unsafe) let output = client
        host.generate(ticket, request, wrote: { output?.wrote($0, ticket: ticket) }, done: { reply(HelperReply($0).data) })
    }

    func cancel(_ ticket: UUID) { host.cancel(ticket) }
    func unload(reply: @escaping @Sendable () -> Void) { host.unload(done: reply) }
    func quit() { _exit(0) }
}

final class Delegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = Connection(connection)
        connection.remoteObjectInterface = NSXPCInterface(with: HelperClientProtocol.self)
        connection.resume()
        return true
    }
}

let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .global())
pressure.setEventHandler {
    let event = pressure.data
    if event.contains(.critical) {
        host.memoryPressure(isCritical: true)
    } else if event.contains(.warning) {
        host.memoryPressure(isCritical: false)
    } else {
        host.memoryIsFine()
    }
}
pressure.activate()

let delegate = Delegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
#endif
