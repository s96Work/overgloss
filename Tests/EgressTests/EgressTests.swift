import Foundation
import Testing

@testable import Egress

@Suite("Egress: which hosts")
struct EgressPolicyTests {
    private let policy = EgressPolicy.models
    private func url(_ text: String) -> URL { URL(string: text)! }

    @Test("only the listed host, over TLS, on the usual port, without a user name")
    func start() {
        #expect(policy.allows(url("https://huggingface.co/a/b")))
        #expect(policy.allows(url("https://HuggingFace.co/a")))
        #expect(policy.allows(url("https://huggingface.co:443/a")))
        #expect(policy.allows(url("https://raw.githubusercontent.com/a/b")))
        #expect(!policy.allows(url("https://gist.githubusercontent.com/a")) && !policy.allows(url("https://github.com/a")))
        for bad in [
            "http://huggingface.co/a", "https://huggingface.co:8443/a", "https://huggingface.co.example.com/a",
            "https://user@huggingface.co/a", "https://huggingface.co@example.com/a", "https://example.com/huggingface.co",
            "https://us.aws.cdn.hf.co/a", "ftp://huggingface.co/a", "file:///etc/hosts",
        ] { #expect(!policy.allows(url(bad)), "\(bad)") }
    }

    @Test("downloads may move to the maker's storage hosts, whatever their region")
    func downloads() {
        for good in ["https://us.aws.cdn.hf.co/x", "https://cas-bridge.xethub.hf.co/x", "https://cdn-lfs.huggingface.co/x"] {
            #expect(policy.allowsDownloadRedirect(to: url(good)), "\(good)")
        }
        for bad in ["https://evil-hf.co/x", "https://hf.co.example.com/x", "http://cdn.hf.co/x", "https://cdn.hf.co:444/x"] {
            #expect(!policy.allowsDownloadRedirect(to: url(bad)), "\(bad)")
        }
    }

    @Test("other requests stay on their host")
    func others() {
        let two = EgressPolicy(hosts: ["a.example", "b.example"], downloadSuffixes: [])
        #expect(two.allowsRedirect(from: url("https://a.example/1"), to: url("https://a.example/2")))
        #expect(!two.allowsRedirect(from: url("https://a.example/1"), to: url("https://b.example/2")))
        #expect(!two.allowsRedirect(from: url("https://a.example/1"), to: url("http://a.example/2")))
    }
}

@Suite("Egress: checksum")
struct ChecksumTests {
    @Test("known values", arguments: [
        (0, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
        (3, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        (1_000_000, "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"),
    ])
    func known(length: Int, expected: String) throws {
        let content = length == 3 ? Data("abc".utf8) : Data(repeating: UInt8(ascii: "a"), count: length)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try content.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try Checksum.sha256(of: file) == expected)
    }
}

/// A folder and a file of random bytes for one test.
private final class Bench: @unchecked Sendable {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("egress-\(UUID().uuidString)")
    let content: Data
    private let lock = NSLock()
    private var stored: [EgressRecord] = []
    var records: [EgressRecord] { lock.withLock { stored } }

    init(bytes: Int = 300_000) {
        var generator = SystemRandomNumberGenerator()
        content = Data((0..<bytes / 8).flatMap { _ in withUnsafeBytes(of: generator.next()) { Array($0) } })
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func item(_ server: LocalServer, _ path: String = "/file", sha: String? = nil, bytes: Int64? = nil) throws -> DownloadItem {
        let copy = folder.appendingPathComponent("copy")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try content.write(to: copy)
        let sum = try sha ?? Checksum.sha256(of: copy)
        return DownloadItem(url: server.url(path), fileName: "m.gguf", bytes: bytes ?? Int64(content.count), sha256: sum)
    }

    func downloader(idle: Duration = .seconds(5), free: Int64? = nil, suffixes: [String] = []) -> Downloader {
        Downloader(
            folder: folder, policy: EgressPolicy(hosts: ["127.0.0.1"], downloadSuffixes: suffixes, scheme: "http"),
            idleTimeout: idle, freeSpace: { _ in free },
            log: { record in self.lock.withLock { self.stored.append(record) } })
    }

    var part: URL { folder.appendingPathComponent("m.gguf.part") }
    var file: URL { folder.appendingPathComponent("m.gguf") }
    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}

private func run(_ downloader: Downloader, _ item: DownloadItem) async throws -> [DownloadEvent] {
    var events: [DownloadEvent] = []
    for try await event in downloader.download(item) { events.append(event) }
    return events
}

@Suite("Egress: downloads", .timeLimit(.minutes(1)))
struct DownloaderTests {
    @Test("a file is checked and then moved into place; progress and one log line come along")
    func whole() async throws {
        let bench = Bench()
        let server = try LocalServer { LocalServer.file(bench.content, $0) }
        let item = try bench.item(server)
        let downloader = bench.downloader()
        #expect(downloader.file(for: item) == nil)
        let events = try await run(downloader, item)
        #expect(events.first == .progress(received: 0, total: item.bytes))
        #expect(events.suffix(3) == [.progress(received: item.bytes, total: item.bytes), .checking, .finished(bench.file)])
        #expect(try Data(contentsOf: bench.file) == bench.content)
        #expect(!bench.exists(bench.part))
        #expect(bench.records.map(\.status) == [200])
        #expect(bench.records.map(\.bytes) == [item.bytes])
        #expect(bench.records.map(\.host) == ["127.0.0.1"])
        // Asked again, it makes no request.
        #expect(try await run(downloader, item) == [.finished(bench.file)])
        #expect(server.requests.count == 1)
    }

    @Test("the request says nothing about the user")
    func headers() async throws {
        let bench = Bench()
        let server = try LocalServer { LocalServer.file(bench.content, $0) }
        _ = try await run(bench.downloader(), try bench.item(server))
        let headers = try #require(server.requests.first).headers
        #expect(headers["user-agent"] == "Overgloss")
        #expect(headers["accept-language"] == "en")
        #expect(headers["cookie"] == nil && headers["referer"] == nil)
    }

    @Test("a redirect to a listed host is followed, also when resuming; any other is refused")
    func redirects() async throws {
        let bench = Bench()
        let server = try LocalServer { request in
            request.path == "/moved" ? LocalServer.file(bench.content, request) : LocalServer.redirect("/moved")
        }
        let item = try bench.item(server)
        try bench.content.prefix(1000).write(to: bench.part)
        _ = try await run(bench.downloader(), item)
        #expect(server.requests.last?.headers["range"] == "bytes=1000-")
        #expect(try Data(contentsOf: bench.file) == bench.content)

        let other = Bench()
        let sneaky = try LocalServer { request in
            request.path == "/moved" ? LocalServer.ok(other.content) : LocalServer.redirect("http://localhost:1/moved")
        }
        await #expect(throws: EgressError.hostNotAllowed) { try await run(other.downloader(), try other.item(sneaky)) }
        #expect(!other.exists(other.file))
    }

    @Test("a host that isn't listed never gets a request")
    func otherHost() async throws {
        let bench = Bench()
        let server = try LocalServer { _ in [] }
        let real = try bench.item(server)
        let url = try #require(URL(string: "http://localhost:\(server.port)/file"))
        let item = DownloadItem(url: url, fileName: real.fileName, bytes: real.bytes, sha256: real.sha256)
        await #expect(throws: EgressError.hostNotAllowed) { try await run(bench.downloader(), item) }
        #expect(server.requests.isEmpty)
    }

    @Test("a broken connection keeps what came, and the next try continues there")
    func resume() async throws {
        let bench = Bench()
        let half = bench.content.count / 2
        let server = try LocalServer { request in
            guard request.headers["range"] == nil else { return LocalServer.file(bench.content, request) }
            let head = "HTTP/1.1 200 OK\r\nContent-Length: \(bench.content.count)\r\n\r\n"
            return [.text(head), .send(bench.content.prefix(half)), .wait(.milliseconds(100))]
        }
        let item = try bench.item(server)
        let downloader = bench.downloader()
        await #expect(throws: EgressError.offline) { try await run(downloader, item) }
        #expect(downloader.partialBytes(of: item) == Int64(half))
        #expect(!bench.exists(bench.file))
        let events = try await run(downloader, item)
        #expect(events.first == .progress(received: Int64(half), total: item.bytes))
        #expect(server.requests.last?.headers["range"] == "bytes=\(half)-")
        #expect(try Data(contentsOf: bench.file) == bench.content)
    }

    @Test("a server that can't continue sends the whole file, or is asked again from the start")
    func restarts() async throws {
        for ignoresRange in [true, false] {
            let bench = Bench()
            let server = try LocalServer { request in
                if ignoresRange || request.headers["range"] == nil { return LocalServer.ok(bench.content) }
                return LocalServer.ok(Data(), status: "416 Range Not Satisfiable")
            }
            let item = try bench.item(server)
            try Data(repeating: 7, count: 5000).write(to: bench.part)
            _ = try await run(bench.downloader(), item)
            #expect(try Data(contentsOf: bench.file) == bench.content)
        }
    }

    @Test("a wrong checksum deletes the file and never installs it")
    func tampered() async throws {
        let bench = Bench()
        var changed = bench.content
        changed[1234] ^= 1
        let body = changed
        let server = try LocalServer { LocalServer.file(body, $0) }
        let item = try bench.item(server)
        await #expect(throws: EgressError.wrongChecksum) { try await run(bench.downloader(), item) }
        #expect(!bench.exists(bench.file) && !bench.exists(bench.part))
    }

    @Test("a file of another size is refused at once")
    func size() async throws {
        let bench = Bench()
        let server = try LocalServer { LocalServer.file(bench.content, $0) }
        let item = try bench.item(server, bytes: Int64(bench.content.count) - 10)
        await #expect(throws: EgressError.wrongSize) { try await run(bench.downloader(), item) }
        #expect(!bench.exists(bench.file))
    }

    @Test("silence ends a download, slowness doesn't, and what came is kept")
    func idle() async throws {
        let bench = Bench()
        let head = "HTTP/1.1 200 OK\r\nContent-Length: \(bench.content.count)\r\n\r\n"
        let silent = try LocalServer { _ in [.text(head), .send(bench.content.prefix(1000)), .wait(.seconds(5))] }
        let item = try bench.item(silent)
        let start = ContinuousClock.now
        await #expect(throws: EgressError.timedOut) { try await run(bench.downloader(idle: .milliseconds(400)), item) }
        #expect(ContinuousClock.now - start < .seconds(3))
        #expect(bench.downloader().partialBytes(of: item) == 1000)

        let patient = Bench()
        let slow = try LocalServer { _ in
            // Longer in all than the idle limit, but never silent for that long.
            let size = patient.content.count / 8
            var steps: [LocalServer.Step] = [.text("HTTP/1.1 200 OK\r\nContent-Length: \(patient.content.count)\r\n\r\n")]
            for index in 0..<8 {
                steps += [.wait(.milliseconds(150)), .send(patient.content.dropFirst(index * size).prefix(index == 7 ? Int.max : size))]
            }
            return steps
        }
        _ = try await run(patient.downloader(idle: .milliseconds(600)), try patient.item(slow))
        #expect(patient.exists(patient.file))
    }

    @Test("too little space is noticed before anything is asked for")
    func space() async throws {
        let bench = Bench()
        let server = try LocalServer { LocalServer.file(bench.content, $0) }
        let item = try bench.item(server)
        await #expect(throws: EgressError.notEnoughSpace(needed: item.bytes + Downloader.reserve, free: 1000)) {
            try await run(bench.downloader(free: 1000), item)
        }
        #expect(server.requests.isEmpty)
        // What is already here doesn't have to fit again.
        try bench.content.prefix(200_000).write(to: bench.part)
        let free = Downloader.reserve + item.bytes - 200_000
        _ = try await run(bench.downloader(free: free), item)
    }

    @Test("pausing keeps the part, removing deletes everything")
    func pause() async throws {
        let bench = Bench()
        let head = "HTTP/1.1 200 OK\r\nContent-Length: \(bench.content.count)\r\n\r\n"
        let server = try LocalServer { _ in [.text(head), .send(bench.content.prefix(100_000)), .wait(.seconds(5))] }
        let item = try bench.item(server)
        let downloader = bench.downloader()
        let work = Task { try await run(downloader, item) }
        while downloader.partialBytes(of: item) < 100_000 { try await Task.sleep(for: .milliseconds(10)) }
        work.cancel()
        _ = await work.result
        try await Task.sleep(for: .milliseconds(100))
        #expect(downloader.partialBytes(of: item) == 100_000)
        #expect(!bench.exists(bench.file))
        try downloader.remove(item)
        #expect(downloader.partialBytes(of: item) == 0)
        #expect(!bench.exists(bench.part))
    }

    #if os(Linux)
    @Test("a disk that fills up on the way is named")
    func diskFills() async throws {
        let bench = Bench()
        let server = try LocalServer { LocalServer.file(bench.content, $0) }
        let item = try bench.item(server)
        // Writing to /dev/full always answers "no space left".
        try FileManager.default.createSymbolicLink(atPath: bench.part.path, withDestinationPath: "/dev/full")
        await #expect { try await run(bench.downloader(), item) } throws: { error in
            if case .notEnoughSpace? = error as? EgressError { true } else { false }
        }
        #expect(!bench.exists(bench.file))
    }
    #elseif os(macOS)
    @Test("a disk that fills up on the way is named, and what came is kept")
    func diskFills() async throws {
        let bench = Bench(bytes: 6_000_000)
        let server = try LocalServer { LocalServer.file(bench.content, $0) }
        let item = try bench.item(server)
        let image = bench.folder.appendingPathComponent("small.dmg").path, disk = bench.folder.appendingPathComponent("disk")
        func hdiutil(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
        }
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        try hdiutil(["create", "-quiet", "-size", "4m", "-fs", "HFS+", "-volname", "small", image])
        try hdiutil(["attach", "-quiet", "-nobrowse", "-mountpoint", disk.path, image])
        defer { try? hdiutil(["detach", "-quiet", "-force", disk.path]) }
        let downloader = Downloader(
            folder: disk, policy: EgressPolicy(hosts: ["127.0.0.1"], downloadSuffixes: [], scheme: "http"),
            idleTimeout: .seconds(5), freeSpace: { _ in nil })
        await #expect { try await run(downloader, item) } throws: { error in
            if case .notEnoughSpace? = error as? EgressError { true } else { false }
        }
        #expect(downloader.partialBytes(of: item) > 0 && downloader.file(for: item) == nil)
    }
    #endif

    @Test("two downloads of one file at once: the second is refused and can't harm the first")
    func twice() async throws {
        let bench = Bench()
        let half = bench.content.count / 2
        let server = try LocalServer { _ in
            [
                .text("HTTP/1.1 200 OK\r\nContent-Length: \(bench.content.count)\r\n\r\n"), .send(bench.content.prefix(half)),
                .wait(.milliseconds(500)), .send(bench.content.dropFirst(half)),
            ]
        }
        let item = try bench.item(server)
        let first = Task { try await run(bench.downloader(), item) }
        while bench.downloader().partialBytes(of: item) < Int64(half) { try await Task.sleep(for: .milliseconds(5)) }
        // Another copy of the app, so another downloader.
        await #expect(throws: EgressError.inUse) { try await run(bench.downloader(), item) }
        #expect(try await first.value.last == .finished(bench.file))
        #expect(try Data(contentsOf: bench.file) == bench.content)
        #expect(server.requests.count == 1)
    }

    @Test("a part that is too large, or whole but damaged, doesn't get through")
    func badParts() async throws {
        let bench = Bench()
        let server = try LocalServer { LocalServer.file(bench.content, $0) }
        let item = try bench.item(server)
        try (bench.content + Data(count: 10)).write(to: bench.part)
        _ = try await run(bench.downloader(), item)
        #expect(try Data(contentsOf: bench.file) == bench.content)
        #expect(server.requests.first?.headers["range"] == nil)

        try bench.downloader().remove(item)
        try Data(count: bench.content.count).write(to: bench.part)
        await #expect(throws: EgressError.wrongChecksum) { try await run(bench.downloader(), item) }
        #expect(!bench.exists(bench.part) && !bench.exists(bench.file))
        // Quit after the last byte, before the check: nothing is asked for again.
        try bench.content.write(to: bench.part)
        let before = server.requests.count
        _ = try await run(bench.downloader(), item)
        #expect(server.requests.count == before && bench.exists(bench.file))
    }

    @Test("a file removed while it is downloaded doesn't start over")
    func removedMeanwhile() async throws {
        let bench = Bench()
        let half = bench.content.count / 2
        let server = try LocalServer { _ in
            [
                .text("HTTP/1.1 200 OK\r\nContent-Length: \(bench.content.count)\r\n\r\n"), .send(bench.content.prefix(half)),
                .wait(.milliseconds(300)), .send(bench.content.dropFirst(half)),
            ]
        }
        let item = try bench.item(server)
        let work = Task { try await run(bench.downloader(), item) }
        while bench.downloader().partialBytes(of: item) < Int64(half) { try await Task.sleep(for: .milliseconds(5)) }
        try bench.downloader().remove(item)
        await #expect(throws: EgressError.fileProblem) { try await work.value }
        #expect(server.requests.count == 1)
    }

    @Test("an answer that continues somewhere else is refused")
    func wrongRange() async throws {
        let bench = Bench()
        let server = try LocalServer { request in
            guard request.headers["range"] != nil else { return LocalServer.ok(bench.content) }
            return LocalServer.ok(
                bench.content.dropFirst(500), status: "206 Partial Content",
                headers: ["Content-Range: bytes 500-\(bench.content.count - 1)/\(bench.content.count)"])
        }
        let item = try bench.item(server)
        try bench.content.prefix(1000).write(to: bench.part)
        _ = try await run(bench.downloader(), item)
        #expect(try Data(contentsOf: bench.file) == bench.content)
        #expect(server.requests.count == 2)
    }

    @Test("an error page is an error, not a file")
    func status() async throws {
        let bench = Bench()
        let server = try LocalServer { _ in LocalServer.ok(Data("no".utf8), status: "404 Not Found") }
        await #expect(throws: EgressError.badStatus(404)) { try await run(bench.downloader(), try bench.item(server)) }
        #expect(bench.downloader().partialBytes(of: try bench.item(server)) == 0)
    }
}

@Suite("Egress: small requests", .timeLimit(.minutes(1)))
struct GatewayTests {
    private func gateway(firstByte: Duration = .seconds(2), total: Duration = .seconds(4)) -> Gateway {
        var gateway = Gateway(policy: EgressPolicy(hosts: ["127.0.0.1"], downloadSuffixes: ["localhost"], scheme: "http"))
        gateway.firstByte = firstByte
        gateway.total = total
        return gateway
    }

    @Test("returns the body, and refuses unlisted hosts, large answers and other hosts' redirects")
    func rules() async throws {
        let server = try LocalServer { request in
            switch request.path {
            case "/away": LocalServer.redirect("http://localhost:1/x")
            case "/here": LocalServer.redirect("/ok")
            default: LocalServer.ok(Data("1.0.1".utf8))
            }
        }
        #expect(try await gateway().fetch(server.url("/ok")) == Data("1.0.1".utf8))
        #expect(try await gateway().fetch(server.url("/here")) == Data("1.0.1".utf8))
        await #expect(throws: EgressError.tooLarge) { try await gateway().fetch(server.url("/ok"), maxBytes: 4) }
        // Allowed for downloads, not here.
        await #expect(throws: EgressError.hostNotAllowed) { try await gateway().fetch(server.url("/away")) }
        await #expect(throws: EgressError.hostNotAllowed) {
            try await gateway().fetch(URL(string: "http://localhost:\(server.port)/ok")!)
        }
    }

    @Test("a busy server gets one more try, after the time it asked for")
    func retry() async throws {
        let counter = Counter()
        let server = try LocalServer { _ in
            counter.next() == 1
                ? LocalServer.ok(Data(), status: "429 Too Many Requests", headers: ["Retry-After: 1"])
                : LocalServer.ok(Data("yes".utf8))
        }
        let start = ContinuousClock.now
        #expect(try await gateway().fetch(server.url("/")) == Data("yes".utf8))
        #expect(ContinuousClock.now - start >= .seconds(1))
        let broken = try LocalServer { _ in LocalServer.ok(Data(), status: "500 Oops", headers: ["Retry-After: 0"]) }
        await #expect(throws: EgressError.badStatus(500)) { try await gateway().fetch(broken.url("/")) }
        #expect(broken.requests.count == 2)
        let busy = try LocalServer { _ in LocalServer.ok(Data(), status: "503 Busy", headers: ["Retry-After: 900"]) }
        await #expect(throws: EgressError.badStatus(503)) { try await gateway().fetch(busy.url("/")) }
        #expect(busy.requests.count == 1)
    }

    @Test("a late first byte and a long answer both end the request")
    func timeouts() async throws {
        let late = try LocalServer { _ in [.wait(.seconds(3))] }
        await #expect(throws: EgressError.timedOut) {
            try await gateway(firstByte: .milliseconds(200)).fetch(late.url("/"))
        }
        let endless = try LocalServer { _ in
            [.text("HTTP/1.1 200 OK\r\n\r\n")] + (0..<40).flatMap { _ in [.text("x"), .wait(.milliseconds(100))] }
        }
        await #expect(throws: EgressError.timedOut) {
            try await gateway(total: .milliseconds(600)).fetch(endless.url("/"))
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
    }
}
