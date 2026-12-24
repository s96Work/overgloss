import Foundation
import OverglossCore

/// Reads a streamed answer of the Messages API: server-sent events, with the JSON we asked for in small pieces.
struct ClaudeStream {
    /// Far more than any answer we ask for.
    static let maxBytes = 4 << 20

    private var pending = Data()
    private var bytes = 0
    private var texts: [Int: TextReader] = [:]
    /// The last text block counts: thinking and, one day, other things can come before it.
    private var lastText: Int?
    private var stopReason: String?
    private var problem: CloudProblem?
    private var isEnded = false
    private(set) var inputTokens = 0
    private(set) var outputTokens = 0

    private struct Event: Decodable {
        struct Usage: Decodable {
            let input_tokens: Int?
            let output_tokens: Int?
            let cache_creation_input_tokens: Int?
            let cache_read_input_tokens: Int?
        }
        struct Message: Decodable { let usage: Usage? }
        struct Block: Decodable {
            let type: String
            let text: String?
        }
        struct Delta: Decodable {
            let type: String?
            let text: String?
            let stop_reason: String?
        }
        let type: String
        let index: Int?
        let message: Message?
        let content_block: Block?
        let delta: Delta?
        let usage: Usage?
        let error: ClaudeFailure.Detail?
    }

    /// Takes the next piece and returns the blocks that are complete now.
    mutating func add(_ data: Data) throws -> [ClaudeRequest.Block] {
        bytes += data.count
        guard bytes <= Self.maxBytes else { throw OverglossError.cloud(.badAnswer) }
        pending.append(data)
        var done: [ClaudeRequest.Block] = []
        // Every event is one "data:" line here. The "event:" line before it says the same as its type.
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let line = pending[pending.startIndex..<end]
            if line.starts(with: Data("data:".utf8)) { done += handle(line.dropFirst(5)) }
            pending = Data(pending[pending.index(after: end)...])
        }
        return done
    }

    private mutating func handle(_ json: Data) -> [ClaudeRequest.Block] {
        // What we don't know, we skip: the API may add events.
        guard let event = try? JSONDecoder().decode(Event.self, from: json) else { return [] }
        count(event.message?.usage)
        count(event.usage)
        switch event.type {
        case "content_block_start":
            guard event.content_block?.type == "text", let index = event.index else { return [] }
            var reader = TextReader()
            let done = reader.add(event.content_block?.text ?? "")
            texts[index] = reader
            lastText = index
            return done
        case "content_block_delta":
            guard event.delta?.type == "text_delta", let index = event.index, let text = event.delta?.text else { return [] }
            return texts[index]?.add(text) ?? []
        case "message_delta":
            stopReason = event.delta?.stop_reason ?? stopReason
        case "message_stop":
            isEnded = true
        case "error":
            // The status was 200 already when it happened.
            problem = event.error.map { ClaudeFailure.problem(type: $0.type, code: $0.details?.error_code) } ?? .unavailable
        default: break
        }
        return []
    }

    /// The counts are totals, not steps.
    private mutating func count(_ usage: Event.Usage?) {
        guard let usage else { return }
        if let input = usage.input_tokens {
            inputTokens = max(inputTokens, input + (usage.cache_creation_input_tokens ?? 0) + (usage.cache_read_input_tokens ?? 0))
        }
        if let output = usage.output_tokens { outputTokens = max(outputTokens, output) }
    }

    /// The whole answer, once nothing more comes. Throws when it isn't one to use.
    func finish() throws -> [ClaudeRequest.Block] {
        if let problem { throw OverglossError.cloud(problem) }
        switch stopReason {
        case "end_turn": break
        case "refusal": throw OverglossError.cloud(.declined)
        case "max_tokens", "model_context_window_exceeded": throw OverglossError.cloud(.cutOff)
        case "server_timeout": throw OverglossError.cloud(.timedOut)
        // Cut off on the way.
        case nil: throw OverglossError.cloud(.unavailable)
        // Also "schema_enforcement_failed": the text isn't in the shape we asked for.
        default: throw OverglossError.cloud(.badAnswer)
        }
        struct Answer: Decodable { let blocks: [ClaudeRequest.Block] }
        guard isEnded, let text = lastText.flatMap({ texts[$0]?.text }), let answer = try? JSONDecoder().decode(Answer.self, from: Data(text.utf8)) else {
            throw OverglossError.cloud(.badAnswer)
        }
        return answer.blocks
    }

    /// Finds the complete items of `{"blocks":[{…},{…}` while the rest is still being written.
    private struct TextReader {
        private(set) var text = ""
        private var item: [UInt8] = []
        private var depth = 0
        private var isInString = false
        private var isEscaped = false

        mutating func add(_ more: String) -> [ClaudeRequest.Block] {
            text += more
            var done: [ClaudeRequest.Block] = []
            for byte in more.utf8 {
                if depth >= 3 { item.append(byte) }
                if isInString {
                    if isEscaped {
                        isEscaped = false
                    } else if byte == UInt8(ascii: "\\") {
                        isEscaped = true
                    } else if byte == UInt8(ascii: "\"") {
                        isInString = false
                    }
                    continue
                }
                switch byte {
                case UInt8(ascii: "\""): isInString = true
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                    if depth == 3 { item = [byte] }
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    if depth == 3, let block = try? JSONDecoder().decode(ClaudeRequest.Block.self, from: Data(item)) { done.append(block) }
                    depth -= 1
                default: break
                }
            }
            return done
        }
    }
}
