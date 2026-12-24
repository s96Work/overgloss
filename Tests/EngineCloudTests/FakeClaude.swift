import Foundation
import OverglossCore

@testable import EngineCloud

func tag(_ code: String) -> LanguageTag { LanguageTag(bcp47: code) }

/// Not a key of anybody. Put together here, so that no scanner takes it for one.
func fakeKey() -> CloudKey {
    guard let key = try? CloudKey(pasted: "sk-" + "ant-" + "test-" + String(repeating: "x", count: 24)) else { fatalError("the test key is refused") }
    return key
}

/// Answers like the Messages API, without a network. The shapes are those of the official documentation; no
/// answer here was ever recorded from the real service.
final class FakeClaude: CloudTransport, @unchecked Sendable {
    /// What was sent, read back.
    struct Request: Sendable {
        struct Block: Decodable, Sendable { let id: Int, text: String }
        struct Term: Decodable, Sendable { let term: String, translation: String }
        struct Content: Decodable, Sendable { let target: String, source: String?, glossary: [Term], blocks: [Block] }
        let body: Data
        let content: Content
        var text: String { String(decoding: body, as: UTF8.self) }
    }

    enum Step: Sendable {
        case part(CloudAnswer)
        case wait(Duration)
        case fail(OverglossError)
    }

    private let lock = NSLock()
    private var seen: [Request] = []
    private var keys: [CloudKey] = []
    private let script: @Sendable (Request, Int) -> [Step]

    var requests: [Request] { lock.withLock { seen } }
    var usedKeys: [CloudKey] { lock.withLock { keys } }

    /// Runs when everything is ready to go, right before the last look at the rules.
    var beforeLeaving: @Sendable () -> Void = {}

    init(_ script: @escaping @Sendable (Request, Int) -> [Step] = { request, _ in FakeClaude.answer(FakeClaude.translated(request)) }) {
        self.script = script
    }

    func send(_ body: Data, key: CloudKey, mayLeave: @escaping @Sendable () -> Bool) -> AsyncThrowingStream<CloudAnswer, any Error> {
        AsyncThrowingStream { output in
            beforeLeaving()
            guard mayLeave() else { return output.finish(throwing: OverglossError.cloud(.withdrawn(wasSent: false))) }
            let work = Task {
                do {
                    let request = try Self.read(body)
                    let number = lock.withLock {
                        seen.append(request)
                        keys.append(key)
                        return seen.count - 1
                    }
                    for step in script(request, number) {
                        switch step {
                        case .part(let part): output.yield(part)
                        case .wait(let time): try await Task.sleep(for: time)
                        case .fail(let error): throw error
                        }
                    }
                    output.finish()
                } catch {
                    output.finish(throwing: error)
                }
            }
            output.onTermination = { _ in work.cancel() }
        }
    }

    private static func read(_ body: Data) throws -> Request {
        struct Body: Decodable {
            struct Message: Decodable { let role: String, content: String }
            let messages: [Message]
        }
        let content = try JSONDecoder().decode(Body.self, from: body).messages.first?.content ?? ""
        return Request(body: body, content: try JSONDecoder().decode(Request.Content.self, from: Data(content.utf8)))
    }

    // MARK: - Answers

    /// Writes "번역" in front, which is a translation as far as the checks can tell.
    static func translated(_ request: Request) -> [(Int, String)] { request.content.blocks.map { ($0.id, "번역 \($0.text)") } }

    static func json(_ blocks: [(Int, String)]) -> String {
        struct Block: Encodable { let id: Int, text: String }
        let data = try? JSONEncoder().encode(["blocks": blocks.map { Block(id: $0.0, text: $0.1) }])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func answer(_ blocks: [(Int, String)], stop: String = "end_turn", thinks: Bool = true) -> [Step] { answer(text: json(blocks), stop: stop, thinks: thinks) }

    static func answer(text: String, stop: String = "end_turn", thinks: Bool = true) -> [Step] {
        [.part(.started(CloudStatus(code: 200)))] + data(events(text: text, stop: stop, thinks: thinks))
    }

    /// In pieces that end anywhere, also in the middle of a letter.
    static func data(_ text: String, size: Int = 37) -> [Step] {
        let bytes = Data(text.utf8)
        return stride(from: 0, to: bytes.count, by: size).map { .part(.data(bytes[$0..<min($0 + size, bytes.count)])) }
    }

    static func event(_ type: String, _ fields: String) -> String { "event: \(type)\ndata: {\"type\":\"\(type)\"\(fields.isEmpty ? "" : ",")\(fields)}\n\n" }

    static func start(input: Int = 320) -> String {
        event("message_start", #""message":{"id":"msg_1","type":"message","role":"assistant","content":[],"model":"claude-opus-5-6","stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":\#(input),"output_tokens":1}}"#)
    }

    static func delta(_ text: String, index: Int) -> String {
        let quoted = (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return event("content_block_delta", "\"index\":\(index),\"delta\":{\"type\":\"text_delta\",\"text\":\(quoted)}")
    }

    static func end(_ stop: String, output: Int = 180) -> String {
        event("message_delta", #""delta":{"stop_reason":"\#(stop)","stop_sequence":null},"usage":{"output_tokens":\#(output)}"#) + event("message_stop", "")
    }

    static func events(text: String, stop: String, thinks: Bool) -> String {
        var all = start()
        let index = thinks ? 1 : 0
        if thinks {
            all += event("content_block_start", #""index":0,"content_block":{"type":"thinking","thinking":"","signature":""}"#)
            all += event("ping", "")
            all += event("content_block_delta", #""index":0,"delta":{"type":"signature_delta","signature":"EqQB"}"#)
            all += event("content_block_stop", #""index":0"#)
        }
        all += event("content_block_start", #""index":\#(index),"content_block":{"type":"text","text":""}"#)
        let letters = Array(text)
        for from in stride(from: 0, to: letters.count, by: 9) { all += delta(String(letters[from..<min(from + 9, letters.count)]), index: index) }
        all += event("content_block_stop", "\"index\":\(index)")
        // One day there may be events we don't know.
        all += event("something_new", #""index":5"#)
        return all + end(stop)
    }

    static func failure(_ status: Int, _ type: String, code: String? = nil, retryAfter: Double? = nil, shouldRetry: Bool? = nil, message: String = "Something about sk-ant") -> [Step] {
        let details = code.map { #","details":{"error_code":"\#($0)"}"# } ?? ""
        return [.part(.started(CloudStatus(code: status, retryAfter: retryAfter, shouldRetry: shouldRetry)))]
            + data(#"{"type":"error","error":{"type":"\#(type)","message":"\#(message)"\#(details)},"request_id":"req_1"}"#)
    }
}
