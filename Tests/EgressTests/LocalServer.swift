import Foundation

#if canImport(Glibc)
import Glibc
private let stream = Int32(SOCK_STREAM.rawValue)
private let noSignal = Int32(MSG_NOSIGNAL)
#else
import Darwin
private let stream = SOCK_STREAM
private let noSignal: Int32 = 0
#endif

/// A tiny web server on this machine. A test decides every answer, also the broken ones.
final class LocalServer: @unchecked Sendable {
    struct Request: Sendable {
        let path: String
        /// Names in lower case.
        let headers: [String: String]
        var method = "GET"
        var body = Data()
    }

    enum Step: Sendable {
        case send(Data)
        case wait(Duration)
        /// Waits until this is true, for 10 seconds at most.
        case until(@Sendable () -> Bool)
        static func text(_ text: String) -> Step { .send(Data(text.utf8)) }
    }

    let port: UInt16
    private let listening: Int32
    private let answer: @Sendable (Request) -> [Step]
    private let lock = NSLock()
    private var seen: [Request] = []

    var requests: [Request] { lock.withLock { seen } }
    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)\(path)")! }

    init(_ answer: @escaping @Sendable (Request) -> [Step]) throws {
        self.answer = answer
        let door = socket(AF_INET, stream, 0)
        listening = door
        var yes: Int32 = 1
        setsockopt(door, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isBound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(door, $0, length) == 0 && listen(door, 16) == 0 && getsockname(door, $0, &length) == 0
            }
        }
        guard isBound else { throw POSIXError(.EADDRINUSE) }
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(door, nil, nil)
                guard client >= 0, let self else { return }
                Thread.detachNewThread { self.serve(client) }
            }
        }
    }

    deinit {
        shutdown(listening, Int32(2))
        close(listening)
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        #if canImport(Darwin)
        var yes: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var received = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        var end: Range<Data.Index>?
        while end == nil {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { return }
            received.append(contentsOf: buffer[..<count])
            end = received.range(of: Data("\r\n\r\n".utf8))
        }
        let text = String(decoding: received[..<(end?.lowerBound ?? received.endIndex)], as: UTF8.self)
        let lines = text.components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 { headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces) }
        }
        var body = received[(end?.upperBound ?? received.endIndex)...]
        while body.count < Int(headers["content-length"] ?? "") ?? 0 {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { return }
            body.append(contentsOf: buffer[..<count])
        }
        let first = lines[0].split(separator: " ")
        let request = Request(path: String(first[1]), headers: headers, method: String(first[0]), body: Data(body))
        lock.withLock { seen.append(request) }
        for step in answer(request) {
            switch step {
            case .wait(let time): usleep(UInt32(time / .microseconds(1)))
            case .until(let isTrue): for _ in 0..<1000 where !isTrue() { usleep(10_000) }
            case .send(let data):
                var rest = data[...]
                while !rest.isEmpty {
                    let sent = rest.withUnsafeBytes { send(client, $0.baseAddress, $0.count, noSignal) }
                    guard sent > 0 else { return }
                    rest = rest.dropFirst(sent)
                }
            }
        }
    }

    // MARK: - Answers

    static func ok(_ body: Data, status: String = "200 OK", headers: [String] = []) -> [Step] {
        let head = ["HTTP/1.1 \(status)", "Content-Length: \(body.count)", "Connection: close"] + headers
        return [.text(head.joined(separator: "\r\n") + "\r\n\r\n"), .send(body)]
    }

    static func redirect(_ address: String) -> [Step] {
        ok(Data(), status: "302 Found", headers: ["Location: \(address)"])
    }

    /// Serves a file and understands "Range: bytes=N-".
    static func file(_ content: Data, _ request: Request) -> [Step] {
        guard let range = request.headers["range"], let start = Int(range.dropFirst(6).dropLast()) else {
            return ok(content)
        }
        return ok(
            content.dropFirst(start), status: "206 Partial Content",
            headers: ["Content-Range: bytes \(start)-\(content.count - 1)/\(content.count)"])
    }
}
