import Foundation

/// What the app may ask of the helper. Files arrive as open handles, so the
/// helper needs no right to open anything itself.
@objc protocol HelperProtocol {
    func facts(reply: @escaping @Sendable (String) -> Void)
    func probe(path: String, reply: @escaping @Sendable (String) -> Void)
    func probe(bookmark: Data, reply: @escaping @Sendable (String) -> Void)
    func openModel(_ file: FileHandle, layers: Int, reply: @escaping @Sendable (Bool, String) -> Void)
    func run(_ message: String, maxTokens: Int, reply: @escaping @Sendable (String, String) -> Void)
    func addReader(_ language: String, file: FileHandle, reply: @escaping @Sendable (Int) -> Void)
    func readLine(_ gray: Data, width: Int, height: Int, languages: String,
                  reply: @escaping @Sendable (String, Int) -> Void)
}

func openAttempt(_ path: String) -> String {
    let fd = open(path, O_RDONLY)
    defer { if fd >= 0 { close(fd) } }
    return fd >= 0 ? "opened" : "refused: \(String(cString: strerror(errno)))"
}

/// Tries to reach an IPv4 address, and to look up a name.
func networkAttempt() -> String {
    var out: [String] = []
    for (ip, port) in [("1.1.1.1", UInt16(443)), ("127.0.0.1", 8099)] {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { out.append("socket refused: \(String(cString: strerror(errno)))"); continue }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        inet_pton(AF_INET, ip, &address.sin_addr)
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        out.append("\(ip):\(port) \(status == 0 ? "CONNECTED" : "refused: \(String(cString: strerror(errno)))")")
        close(fd)
    }
    var result: UnsafeMutablePointer<addrinfo>?
    let status = getaddrinfo("huggingface.co", "443", nil, &result)
    out.append("name lookup \(status == 0 ? "WORKED" : "refused: \(String(cString: gai_strerror(status)))")")
    if let result { freeaddrinfo(result) }
    return out.joined(separator: "; ")
}
