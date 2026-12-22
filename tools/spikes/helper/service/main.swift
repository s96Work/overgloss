// The helper: App Sandbox, no network right, hardened runtime. It runs
// llama.cpp and Tesseract. Spike S5.
import Foundation

func take(_ text: UnsafeMutablePointer<CChar>?) -> String {
    guard let text else { return "" }
    defer { free(text) }
    return String(cString: text)
}

final class Helper: NSObject, HelperProtocol, @unchecked Sendable {
    // Native code is not thread-safe here; one queue runs all of it.
    private let queue = DispatchQueue(label: "native")
    private var model: UnsafeMutableRawPointer?
    private var readers: [String: Data] = [:]

    func facts(reply: @escaping @Sendable (String) -> Void) {
        queue.async {
            reply("""
                pid \(getpid()), sandboxed: \(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] ?? "no")
                network: \(networkAttempt())
                devices: \(take(og_devices()))
                """)
        }
    }

    func probe(path: String, reply: @escaping @Sendable (String) -> Void) { reply(openAttempt(path)) }

    func probe(bookmark: Data, reply: @escaping @Sendable (String) -> Void) {
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, relativeTo: nil, bookmarkDataIsStale: &stale)
            let before = openAttempt(url.path)
            let started = url.startAccessingSecurityScopedResource()
            reply("resolved; \(before); after startAccessing (\(started)): \(openAttempt(url.path))")
        } catch { reply("not resolved: \(error)") }
    }

    func openModel(_ file: FileHandle, layers: Int, reply: @escaping @Sendable (Bool, String) -> Void) {
        queue.async {
            if let old = self.model { og_model_close(old); self.model = nil }
            var log: UnsafeMutablePointer<CChar>?
            let start = ContinuousClock.now
            self.model = og_model_open(file.fileDescriptor, Int32(layers), &log)
            reply(self.model != nil, "\(ContinuousClock.now - start)\n\(take(log))")
        }
    }

    func run(_ message: String, maxTokens: Int, reply: @escaping @Sendable (String, String) -> Void) {
        queue.async {
            guard let model = self.model else { return reply("", "no model") }
            var report: UnsafeMutablePointer<CChar>?
            let text = take(og_model_run(model, message, Int32(maxTokens), &report))
            reply(text, take(report))
        }
    }

    func addReader(_ language: String, file: FileHandle, reply: @escaping @Sendable (Int) -> Void) {
        queue.async {
            let data = (try? file.readToEnd()) ?? Data()
            self.readers[language] = data
            reply(data.count)
        }
    }

    func readLine(_ gray: Data, width: Int, height: Int, languages: String,
                  reply: @escaping @Sendable (String, Int) -> Void) {
        queue.async {
            let models = languages.split(separator: "+").map { (self.readers[String($0)] ?? Data()) as NSData }
            guard gray.count == width * height, models.allSatisfy({ $0.length > 0 }) else { return reply("", -2) }
            var confidence: Int32 = 0
            let text = withExtendedLifetime(models) {
                gray.withUnsafeBytes { pixels in
                    take(og_read_line(pixels.bindMemory(to: UInt8.self).baseAddress, Int32(width), Int32(height), languages,
                                      models.map { Optional($0.bytes) }, models.map(\.length), Int32(models.count), &confidence))
                }
            }
            reply(text, Int(confidence))
        }
    }
}

final class Delegate: NSObject, NSXPCListenerDelegate {
    let helper = Helper()
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = helper
        connection.resume()
        return true
    }
}

let delegate = Delegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
