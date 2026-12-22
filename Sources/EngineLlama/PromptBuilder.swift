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

    private func request(_ text: String, measured: String, seed: UInt32) -> GenerateRequest {
        var sampling = model.sampling
        sampling.seed += seed
        return GenerateRequest(
            modelID: model.id, before: model.format.before, text: text, after: model.format.after, measured: measured,
            lengthFactor: Self.lengthFactor(target.tag), extraTokens: 64, sampling: sampling)
    }

    /// Some scripts take several tokens a letter. Start values.
    static func lengthFactor(_ target: LanguageTag) -> Double {
        let costly: Set<TextScript> = [
            .myanmar, .khmer, .lao, .tibetan, .ethiopic, .sinhala, .georgian, .armenian, .odia, .gurmukhi, .gujarati,
            .kannada, .malayalam, .telugu, .tamil,
        ]
        return target.scripts.isDisjoint(with: costly) ? 3 : 8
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
