import Egress
import EngineCloud
import Foundation
import OverglossCore

/// The only way from the app to a cloud engine. It gets a finished request, with the secrets already taken out,
/// and hands it to the egress gateway, which knows one address.
struct CloudAccess: CloudTransport {
    private let gateway: CloudGateway

    init(log: any DiagnosticLogging) {
        gateway = CloudGateway { request in
            log.record(.request(host: request.host, status: request.status, milliseconds: request.milliseconds, bytes: request.bytes))
        }
    }

    func send(_ body: Data, key: CloudKey, mayLeave: @escaping @Sendable () -> Bool) -> AsyncThrowingStream<CloudAnswer, any Error> {
        let parts = key.use { gateway.send(body, key: $0, mayLeave: mayLeave) }
        return AsyncThrowingStream { output in
            let work = Task {
                do {
                    for try await part in parts {
                        switch part {
                        case .started(let status, let retryAfter, let shouldRetry):
                            output.yield(.started(CloudStatus(code: status, retryAfter: retryAfter, shouldRetry: shouldRetry)))
                        case .data(let data): output.yield(.data(data))
                        }
                    }
                    output.finish()
                } catch let error as EgressError {
                    output.finish(throwing: CloudBridge.error(for: error.logCode))
                } catch {
                    output.finish(throwing: error)
                }
            }
            output.onTermination = { _ in work.cancel() }
        }
    }
}
