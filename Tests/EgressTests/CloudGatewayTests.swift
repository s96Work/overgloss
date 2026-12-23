import EngineCloud
import Foundation
import OverglossCore
import OverglossTestSupport
import Testing

@testable import Egress

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func url(_ text: String) -> URL { URL(string: text)! }

@Suite("Egress: the way to the cloud engine", .timeLimit(.minutes(1)))
struct CloudGatewayTests {
    private func gateway(_ server: LocalServer, path: String = "/v1/messages", records: Records = Records()) -> CloudGateway {
        CloudGateway(
            address: server.url(path), policy: EgressPolicy(hosts: ["127.0.0.1"], downloadSuffixes: [], postPaths: ["/v1/messages"], scheme: "http"),
            log: { records.add($0) })
    }

    final class Records: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [EgressRecord] = []
        var all: [EgressRecord] { lock.withLock { stored } }
        func add(_ record: EgressRecord) { lock.withLock { stored.append(record) } }
    }

    private func collect(_ stream: AsyncThrowingStream<CloudGateway.Part, any Error>) async throws -> (parts: [CloudGateway.Part], body: String) {
        var parts: [CloudGateway.Part] = [], body = Data()
        for try await part in stream {
            if case .data(let data) = part { body.append(data) } else { parts.append(part) }
        }
        return (parts, String(decoding: body, as: UTF8.self))
    }

    private func problem(_ gateway: CloudGateway) async -> EgressError? {
        do {
            _ = try await collect(gateway.send(Data("{}".utf8), key: secret, mayLeave: { true }))
            return nil
        } catch { return error as? EgressError }
    }

    private let secret = "not-a-key-" + String(repeating: "z", count: 12)

    @Test("80: one host and one path, for sending only, and nothing else shares them")
    func policy() {
        let cloud = EgressPolicy.anthropic
        #expect(CloudGateway.messages.map { cloud.allowsPost($0) } == true)
        #expect(cloud.hosts == ["api.anthropic.com"] && cloud.postPaths == ["/v1/messages"])
        for bad in [
            "https://api.anthropic.com/v1/files", "https://api.anthropic.com/v1/messages/batches", "https://api.anthropic.com/v1/messages/",
            "https://api.anthropic.com/", "https://api.anthropic.com/v1/messages?beta=true", "https://api.anthropic.com/v1/messages#a",
            "http://api.anthropic.com/v1/messages", "https://api.anthropic.com:8443/v1/messages", "https://api.anthropic.com.example.org/v1/messages",
            "https://user@api.anthropic.com/v1/messages", "https://anthropic.com/v1/messages", "https://huggingface.co/v1/messages",
            "https://api.anthropic.com/v1/%6dessages/..", "https://api.anthropic.com/V1/messages",
        ] { #expect(!cloud.allowsPost(url(bad)), "\(bad)") }
        // It can't fetch, and the downloads can neither send nor reach this host.
        #expect(!cloud.allows(url("https://api.anthropic.com/v1/messages")) && !cloud.allowsDownloadRedirect(to: url("https://api.anthropic.com/v1/messages")))
        #expect(!EgressPolicy.models.allows(url("https://api.anthropic.com/v1/messages")))
        #expect(!EgressPolicy.models.allowsPost(url("https://huggingface.co/v1/messages")))
    }

    @Test("80: the downloader and the small gateway refuse the cloud's address")
    func others() async {
        await #expect(throws: EgressError.hostNotAllowed) { try await Gateway(policy: .models).fetch(url("https://api.anthropic.com/v1/messages")) }
        await #expect(throws: EgressError.hostNotAllowed) { try await Gateway(policy: .anthropic).fetch(url("https://api.anthropic.com/v1/messages")) }
    }

    @Test("81: a POST with these headers and no others that say something")
    func headers() async throws {
        let server = try LocalServer { _ in LocalServer.ok(Data("{}".utf8), headers: ["Set-Cookie: a=1; Path=/"]) }
        let records = Records(), gateway = gateway(server, records: records)
        for _ in 0..<2 { _ = try await collect(gateway.send(Data("{\"a\":1}".utf8), key: secret, mayLeave: { true })) }
        let request = try #require(server.requests.last)
        #expect(request.method == "POST" && request.path == "/v1/messages" && String(decoding: request.body, as: UTF8.self) == "{\"a\":1}")
        #expect(request.headers["x-api-key"] == secret && request.headers["authorization"] == nil)
        #expect(request.headers["anthropic-version"] == "2026-10-21" && request.headers["content-type"] == "application/json")
        #expect(request.headers["user-agent"] == "Overgloss" && request.headers["accept-language"] == "en")
        // The first answer set a cookie.
        #expect(request.headers["cookie"] == nil && request.headers["referer"] == nil && request.headers["anthropic-beta"] == nil)
        // One line for each: a host and numbers.
        #expect(records.all.count == 2 && records.all.allSatisfy { $0.host == "127.0.0.1" && $0.status == 200 && $0.bytes == 2 })
        #expect(!"\(records.all)".contains(secret))
    }

    @Test("81: no cookies, no cache, no stored logins and no proxies")
    func configuration() {
        let configuration = Transfer.configuration(usesProxies: false)
        #expect(configuration.connectionProxyDictionary?.isEmpty == true)
        #expect(configuration.urlCache == nil && configuration.httpCookieStorage == nil && configuration.urlCredentialStorage == nil)
        #expect(!configuration.httpShouldSetCookies)
    }

    @Test("82: a redirect is refused, wherever it goes, and the key isn't sent on")
    func redirects() async throws {
        let other = try LocalServer { _ in LocalServer.ok(Data()) }
        let server = try LocalServer { [other] in $0.path == "/v1/messages" ? LocalServer.redirect(other.url("/v1/messages").absoluteString) : LocalServer.ok(Data()) }
        #expect(await problem(gateway(server)) == .hostNotAllowed)
        let same = try LocalServer { $0.method == "POST" ? LocalServer.redirect("/v1/messages") : LocalServer.ok(Data()) }
        #expect(await problem(gateway(same)) == .hostNotAllowed)
        #expect(other.requests.isEmpty && server.requests.count == 1 && same.requests.count == 1)
    }

    @Test("82: another path is refused before anything is sent")
    func path() async throws {
        let server = try LocalServer { _ in LocalServer.ok(Data()) }
        #expect(await problem(gateway(server, path: "/v1/files")) == .hostNotAllowed)
        #expect(server.requests.isEmpty)
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    @Test("83: the start of an answer arrives while the rest is still being written; a refusal comes with its headers and its body")
    func parts() async throws {
        // Nobody promises where the pieces end, so this doesn't look at them. The server ends its answer only once
        // the start has arrived here, or after 10 seconds. With another type, a Mac may hold back the first bytes.
        let hasStart = Flag(), wasInTime = Flag()
        let server = try LocalServer { request in
            request.body.isEmpty
                ? LocalServer.ok(Data("why".utf8), status: "429 Too Many Requests", headers: ["retry-after: 20", "x-should-retry: false"])
                : [
                    .text("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nConnection: close\r\n\r\nfirst"),
                    .until {
                        if hasStart.isSet { wasInTime.set() }
                        return hasStart.isSet
                    }, .text("second"),
                ]
        }
        var body = ""
        for try await part in gateway(server).send(Data("{}".utf8), key: secret, mayLeave: { true }) {
            switch part {
            case .started(let status, let after, let again): #expect(status == 200 && after == nil && again == nil && body.isEmpty)
            case .data(let data):
                body += String(decoding: data, as: UTF8.self)
                if body.hasPrefix("first") { hasStart.set() }
            }
        }
        #expect(body == "firstsecond" && wasInTime.isSet)
        let refused = try await collect(gateway(server).send(Data(), key: secret, mayLeave: { true }))
        #expect(refused.parts == [.started(status: 429, retryAfter: 20, shouldRetry: false)] && refused.body == "why")
    }

    @Test("83: silence, an endless answer and no server end soon")
    func limits() async throws {
        let silent = try LocalServer { _ in [.wait(.seconds(3))] }
        var gateway = gateway(silent)
        gateway.limits = .init(firstByte: .milliseconds(200), idle: .milliseconds(200), total: .seconds(5))
        #expect(await problem(gateway) == .timedOut)
        let endless = try LocalServer { _ in LocalServer.ok(Data(repeating: 1, count: 100_000)) }
        var small = self.gateway(endless)
        small.maxBytes = 1000
        #expect(await problem(small) == .tooLarge)
        let nobody = CloudGateway(address: url("http://127.0.0.1:1/v1/messages"), policy: gateway.policy)
        #expect(await problem(nobody) == .offline)
    }

    @Test("83: when nobody waits for the answer any more, the request ends")
    func cancelled() async throws {
        let server = try LocalServer { _ in [.text("HTTP/1.1 200 OK\r\n\r\na"), .wait(.seconds(20))] }
        let records = Records(), gateway = gateway(server, records: records), secret = secret
        let work = Task { for try await _ in gateway.send(Data("{}".utf8), key: secret, mayLeave: { true }) {} }
        while server.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        work.cancel()
        let end = ContinuousClock.now + .seconds(5)
        while records.all.isEmpty, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(records.all.count == 1)
    }

    @Test("110: a request that is taken back at the last moment never leaves, and the log has nothing to say")
    func takenBack() async throws {
        let server = try LocalServer { _ in LocalServer.ok(Data("late".utf8)) }
        let records = Records(), gateway = gateway(server, records: records)
        await #expect(throws: EgressError.withdrawn) { for try await _ in gateway.send(Data("{}".utf8), key: secret, mayLeave: { false }) {} }
        #expect(CloudBridge.error(for: EgressError.withdrawn.logCode) as? OverglossError == .cloud(.withdrawn(wasSent: false)))

        // Closed by the user in the very same moment: the work ends, and doesn't wait for an answer that never comes.
        for _ in 0..<20 {
            let closing = Closing()
            let work = Task {
                for try await _ in gateway.send(Data("{}".utf8), key: secret, mayLeave: { closing.now() }) {}
            }
            closing.work(work)
            _ = await work.result
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.requests.isEmpty && records.all.isEmpty)
    }

    /// Cancels the work while the gateway asks whether the request may leave.
    private final class Closing: @unchecked Sendable {
        private let lock = NSLock()
        private var work: Task<Void, any Error>?
        func work(_ new: Task<Void, any Error>) { lock.withLock { work = new } }
        func now() -> Bool {
            var found: Task<Void, any Error>?
            while found == nil { found = lock.withLock { work } }
            // Until the work waits for the first part. Before that nothing can tell it.
            Thread.sleep(forTimeInterval: 0.02)
            found?.cancel()
            return true
        }
    }

    @Test("110: turning the cloud off ends the connection in the middle of an answer")
    func turnedOff() async throws {
        let server = try LocalServer { _ in [.text("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\nevent: ping\n"), .wait(.seconds(20))] }
        let records = Records(), rules = CloudRules(.cloud())
        let key = try CloudKey(pasted: "sk-" + "ant-" + "test-" + String(repeating: "x", count: 24))
        let engine = ClaudeEngine(model: .opus, key: { key }, transport: Bridge(gateway: gateway(server, records: records)), rules: rules)
        let job = TranslationJob(source: .english, target: .korean, segments: [TranslationSegment(id: 9, text: "Save")], seen: .of("com.apple.Notes"))
        let work = Task { for try await _ in engine.translate(job) {} }
        while server.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        rules.use(AppSettings())
        await #expect(throws: OverglossError.cloud(.withdrawn(wasSent: true))) { try await work.value }
        let end = ContinuousClock.now + .seconds(5)
        while records.all.isEmpty, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(records.all.count == 1)
        // And nothing new leaves.
        await #expect(throws: OverglossError.cloud(.withdrawn(wasSent: false))) { for try await _ in engine.translate(job) {} }
        #expect(server.requests.count == 1)
    }

    // MARK: - All of it together

    /// What the app does with the gateway. The app itself can't be built on Linux.
    private struct Bridge: CloudTransport {
        let gateway: CloudGateway
        func send(_ body: Data, key: CloudKey, mayLeave: @escaping @Sendable () -> Bool) -> AsyncThrowingStream<CloudAnswer, any Error> {
            let parts = key.use { gateway.send(body, key: $0, mayLeave: mayLeave) }
            return AsyncThrowingStream { output in
                let work = Task {
                    do {
                        for try await part in parts {
                            switch part {
                            case .started(let status, let after, let again): output.yield(.started(CloudStatus(code: status, retryAfter: after, shouldRetry: again)))
                            case .data(let data): output.yield(.data(data))
                            }
                        }
                        output.finish()
                    } catch { output.finish(throwing: (error as? EgressError).map { CloudBridge.error(for: $0.logCode) } ?? error) }
                }
                output.onTermination = { _ in work.cancel() }
            }
        }
    }

    @Test("84: from a block of text over a real connection to its translation")
    func whole() async throws {
        let answer = #"{"blocks":[{"id":1,"text":"저장"}]}"#
        let quoted = String(decoding: try JSONEncoder().encode(answer), as: UTF8.self)
        let stream = """
            event: message_start
            data: {"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[],"model":"claude-opus-5-6","stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":300,"output_tokens":1}}}

            event: content_block_start
            data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":\(quoted)}}

            event: message_delta
            data: {"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":40}}

            event: message_stop
            data: {"type":"message_stop"}


            """
        let server = try LocalServer { _ in LocalServer.ok(Data(stream.utf8), headers: ["Content-Type: text/event-stream"]) }
        let key = try CloudKey(pasted: "sk-" + "ant-" + "test-" + String(repeating: "x", count: 24))
        let engine = ClaudeEngine(model: .opus, key: { key }, transport: Bridge(gateway: gateway(server)), rules: CloudRules(.cloud()))
        let job = TranslationJob(source: .english, target: .korean, segments: [TranslationSegment(id: 9, text: "Save")], seen: .of("com.apple.Notes"))
        var finals: [TranslatedBlock] = []
        for try await block in engine.translate(job) where block.isFinal { finals.append(block) }
        #expect(finals == [TranslatedBlock(id: 9, text: "저장")])
        let nobody = ClaudeEngine(
            model: .opus, key: { key }, transport: Bridge(gateway: CloudGateway(address: url("http://127.0.0.1:1/v1/messages"), policy: gateway(server).policy)), rules: CloudRules(.cloud()))
        await #expect(throws: OverglossError.cloud(.offline)) { for try await _ in nobody.translate(job) {} }
    }
}
