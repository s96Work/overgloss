import Foundation
import HelperCore
import OverglossCore

/// Writes the questions, in the words of the model's makers (docs/06).
struct PromptBuilder: Sendable {
    /// Part of the engine's version: another prompt gives other translations.
    static let version = "1"

    /// A label this short means different things in different places. Start values.
    static let shortWords = 3
    static let shortCharacters = 24
    /// Longer text is translated in pieces, so that question and answer fit. Start value.
    static let longText = 1200

    let model: AIModel
    let target: HyLanguages.Entry

    static func isShort(_ text: String) -> Bool {
        text.count <= shortCharacters && text.split(whereSeparator: \.isWhitespace).count <= shortWords
            && Placeholders.all(in: text).isEmpty
    }

    func plain(_ text: String, seed: UInt32 = 0) -> GenerateRequest {
        request(
            "Translate the following text into \(target.english). Note that you should only output the translated "
                + "result without any additional explanation:\n\n\(text)", measured: text, seed: seed)
    }

    /// In Chinese, because the English version put its own instructions into the answers (S4).
    func withBackground(_ text: String, _ nearby: [String]) -> GenerateRequest {
        request(
            "【背景信息】\n\(nearby.joined(separator: "\n"))\n\n请结合背景信息将以下文本翻译为 \(target.chinese)。\n\n【待翻译文本】\n\(text)",
            measured: text, seed: 0)
    }

    /// The vendor's prompt for fixed terms.
    func withTerms(_ text: String, _ terms: [GlossaryTerm], inChinese: Bool = true) -> GenerateRequest {
        func list(_ verb: String) -> String { terms.map { "\($0.term) \(verb) \($0.translation)" }.joined(separator: "\n") }
        let question =
            inChinese
            ? "参考下面的翻译：\n\(list("翻译成"))\n将以下文本翻译为 \(target.chinese)，注意只需要输出翻译后的结果，不要额外解释：\n\n\(text)"
            : "Reference the following translations:\n\(list("translates to"))\n\nTranslate the following text into \(target.english). "
                + "Note that you must ONLY output the translated result without any additional explanation:\n\n\(text)"
        return request(question, measured: text, seed: 0)
    }

    private func request(_ text: String, measured: String, seed: UInt32) -> GenerateRequest {
        var sampling = model.sampling
        sampling.seed += seed
        return GenerateRequest(
            modelID: model.id, before: model.format.before, text: text, after: model.format.after, measured: measured,
            lengthFactor: Self.lengthFactor(target.tag), extraTokens: 64, sampling: sampling)
    }

    /// How many tokens of an answer one token of the source may become. Measured with the 1.8B from
    /// English: Chinese 1, Korean 2, Urdu 4, Bengali 5, Burmese 8, Khmer 9. This leaves room above that.
    static func lengthFactor(_ target: LanguageTag) -> Double {
        let light: Set<TextScript> = [.latin, .han, .kana, .hangul, .cyrillic, .greek]
        let heavy: Set<TextScript> = [.myanmar, .khmer, .lao, .tibetan]
        if !target.scripts.isDisjoint(with: heavy) { return 14 }
        return target.scripts.isDisjoint(with: light) ? 9 : 4
    }

    /// Cuts long text at line ends, then sentence ends, then spaces. Joined again, the pieces are the text.
    static func pieces(of text: String, upTo limit: Int = longText) -> [String] {
        var pieces: [String] = [], rest = Substring(text)
        while rest.count > limit {
            let head = rest.prefix(limit)
            // Not too close to the start: a tiny piece says little by itself.
            let late = head.dropFirst(limit / 3)
            let cut =
                late.lastIndex(where: \.isNewline) ?? late.lastIndex(where: { ".!?。！？।؟۔".contains($0) })
                ?? late.lastIndex(where: \.isWhitespace)
            let end = cut.map { rest.index(after: $0) } ?? head.endIndex
            pieces.append(String(rest[..<end]))
            rest = rest[end...]
        }
        return pieces + [String(rest)]
    }
}
