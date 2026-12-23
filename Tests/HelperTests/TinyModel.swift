import Foundation

/// Writes a complete GGUF model of a few hundred kilobytes with random weights. It writes nonsense,
/// but it goes through the same code as a real one: loading, reading, writing and stopping.
enum TinyModel {
    static let controlToken = "<｜hy_User｜>"

    static func write(to file: URL) throws {
        let width = 32, inner = 64, vocabulary = tokens
        var tensors: [(name: String, shape: [Int])] = [
            ("token_embd.weight", [width, vocabulary.count]), ("output_norm.weight", [width]),
            ("output.weight", [width, vocabulary.count]),
        ]
        for name in ["attn_q", "attn_k", "attn_v", "attn_output"] { tensors.append(("blk.0.\(name).weight", [width, width])) }
        tensors += [
            ("blk.0.attn_norm.weight", [width]), ("blk.0.ffn_norm.weight", [width]),
            ("blk.0.ffn_gate.weight", [width, inner]), ("blk.0.ffn_up.weight", [width, inner]),
            ("blk.0.ffn_down.weight", [inner, width]),
        ]

        var head = Data()
        func number<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { head.append(contentsOf: $0) } }
        func text(_ value: String) {
            number(UInt64(value.utf8.count))
            head.append(contentsOf: value.utf8)
        }
        func key(_ name: String, _ type: UInt32) {
            text(name)
            number(type)
        }
        func list(_ name: String, _ type: UInt32, _ count: Int) {
            key(name, 9)
            number(type)
            number(UInt64(count))
        }
        let numbers: [(String, UInt32)] = [
            ("llama.context_length", 2048), ("llama.embedding_length", UInt32(width)), ("llama.block_count", 1),
            ("llama.feed_forward_length", UInt32(inner)), ("llama.attention.head_count", 4),
            ("tokenizer.ggml.bos_token_id", 1), ("tokenizer.ggml.eos_token_id", 2), ("tokenizer.ggml.unknown_token_id", 0),
        ]
        head.append(contentsOf: "GGUF".utf8)
        number(UInt32(3))
        number(UInt64(tensors.count))
        number(UInt64(numbers.count + 7))
        key("general.architecture", 8)
        text("llama")
        for (name, value) in numbers {
            key(name, 4)
            number(value)
        }
        key("llama.attention.layer_norm_rms_epsilon", 6)
        number(Float(1e-5).bitPattern)
        key("tokenizer.ggml.model", 8)
        text("llama")
        key("tokenizer.ggml.add_space_prefix", 7)
        number(UInt8(0))
        list("tokenizer.ggml.tokens", 8, vocabulary.count)
        vocabulary.forEach { text($0.text) }
        list("tokenizer.ggml.scores", 6, vocabulary.count)
        vocabulary.forEach { _ in number(Float(0).bitPattern) }
        list("tokenizer.ggml.token_type", 5, vocabulary.count)
        vocabulary.forEach { number($0.type) }

        var offset = 0
        for tensor in tensors {
            text(tensor.name)
            number(UInt32(tensor.shape.count))
            tensor.shape.forEach { number(UInt64($0)) }
            number(UInt32(0))  // 32-bit floats
            number(UInt64(offset))
            offset += padded(tensor.shape.reduce(4, *))
        }
        head.append(Data(count: padded(head.count) - head.count))
        var seed: UInt64 = 42
        for tensor in tensors {
            let bytes = tensor.shape.reduce(4, *)
            for _ in 0..<bytes / 4 {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let value = Float(seed >> 40) / Float(1 << 24) - 0.5
                number((tensor.name.contains("norm") ? 1 : value).bitPattern)
            }
            head.append(Data(count: padded(bytes) - bytes))
        }
        try head.write(to: file)
    }

    private static func padded(_ count: Int) -> Int { (count + 31) / 32 * 32 }

    /// Types: 2 unknown, 3 control, 4 added by the user, 6 a single byte, 1 normal.
    private static let tokens: [(text: String, type: Int32)] =
        [("<unk>", 2), ("<s>", 3), ("</s>", 3)] + (0..<256).map { (String(format: "<0x%02X>", $0), 6) }
        + [(controlToken, 3), ("<think>", 4), ("</think>", 4), ("/think", 4), ("a", 1), ("b", 1), ("ab", 1)]
}
