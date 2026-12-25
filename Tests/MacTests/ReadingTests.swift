import AppKit
import Foundation
import OverglossTestSupport
import Testing

@testable import OverglossCore
@testable import OverglossMac

/// Apple Vision on text drawn with macOS fonts. Results are printed, so CI logs double as a report.
@Suite("Reading with Vision", .serialized)
struct ReadingTests {
    private let grouper = BlockGrouper(words: SystemWordChecker())

    private func read(_ page: Page, hint: [String]) async throws -> [TextLine] {
        var lines: [TextLine] = []
        for try await batch in VisionTextRecognizer().recognize(page.image(), hint: hint.map { LanguageTag(bcp47: $0) }) {
            lines += batch.added
        }
        return lines
    }

    private func measure(_ name: String, _ page: Page, hint: [String]) async throws -> Double {
        let lines = try await read(page, hint: hint)
        let actual = page.match(lines), expected = page.lines.map(\.text)
        let rate = errorRate(expected, actual)
        print("READ \(name): \((rate * 100).formatted(.number.precision(.fractionLength(2))))% wrong, \(lines.count) lines for \(expected.count)")
        for (one, other) in zip(expected, actual) where errorRate([one], [other]) > 0 { print("  - \(one) | \(other)") }
        return rate
    }

    @Test("147. Vision tries Chinese first, whatever the user ticked before it")
    func chineseLeads() {
        func languages(_ hint: [String]) -> [String?] {
            VisionTextRecognizer.makeRequest(hint: hint.map { LanguageTag(bcp47: $0) }).recognitionLanguages.map { $0.languageCode?.identifier }
        }
        #expect(languages(["bn", "en", "ko", "ja", "zh-Hans"]) == ["zh", "en", "ko", "ja"])
        #expect(languages(["ja", "ko"]) == ["ja", "ko"])
    }

    @Test("Vision reads Korean and English on this Mac")
    func languages() async {
        let languages = await VisionTextRecognizer().supportedLanguages()
        print("READ languages (\(languages.count)): \(languages.map(\.bcp47).sorted().joined(separator: " "))")
        #expect(languages.contains { $0.isSameLanguage(as: .korean) })
        #expect(languages.contains { $0.isSameLanguage(as: .english) })
    }

    @Test("Korean interface text: at most 2% wrong", arguments: [false, true])
    func korean(isDark: Bool) async throws {
        let page = Page.list(FixtureText.koreanUI, isDark: isDark)
        #expect(try await measure("ko ui \(isDark ? "dark" : "light")", page, hint: ["ko"]) <= 0.02)
    }

    @Test("Korean is read whatever the user ticked", arguments: [["en"], [], ["ja", "en"]])
    func koreanWithoutHint(hint: [String]) async throws {
        let page = Page.list(FixtureText.koreanUI)
        #expect(try await measure("ko ui, ticked \(hint)", page, hint: hint) <= 0.02)
    }

    @Test("English interface text: at most 2% wrong", arguments: [["en"], ["ko"]])
    func english(hint: [String]) async throws {
        let page = Page.list(FixtureText.englishUI)
        #expect(try await measure("en ui, ticked \(hint)", page, hint: hint) <= 0.02)
    }

    @Test("Other Apple languages: at most 2% wrong", arguments: FixtureText.others.map(\.language))
    func others(language: String) async throws {
        let texts = FixtureText.others.first { $0.language == language }?.lines ?? []
        #expect(try await measure("\(language) ui", Page.list(texts), hint: [language]) <= 0.02)
    }

    @Test("small text on an ordinary display is tracked, not gated")
    func small() async throws {
        _ = try await measure("ko ui 1x", Page.list(FixtureText.koreanUI, scale: 1), hint: ["ko"])
        _ = try await measure("en ui 1x", Page.list(FixtureText.englishUI, scale: 1), hint: ["en"])
    }

    @Test("a paragraph is read and joined into one block", arguments: ["ko", "en"])
    func paragraph(language: String) async throws {
        let texts = language == "ko" ? FixtureText.koreanParagraph : FixtureText.englishParagraph
        let page = Page.list(texts, spacing: 18)
        let lines = try await read(page, hint: [language])
        for line in lines {
            print("PARAGRAPH \(language) continues=\(String(describing: line.continuesOnNextLine)) hint=\(line.languageHint?.bcp47 ?? "-") box=\(line.box.rounded)")
        }
        let blocks = await grouper.group(lines)
        #expect(blocks.count == 1)
        #expect(errorRate([texts.joined(separator: " ")], [blocks.first?.text ?? ""]) <= 0.02)
    }

    @Test("menu items stay separate", arguments: ["ko", "en"])
    func menu(language: String) async throws {
        let texts =
            language == "ko"
            ? ["새로운 창 열기", "열기", "다른 이름으로 저장", "인쇄", "창 닫기"]
            : ["Open a New Window", "Open", "Save as Another Name", "Print", "Close"]
        let lines = try await read(Page.list(texts, spacing: 22), hint: [language])
        for line in lines { print("MENU \(language) continues=\(String(describing: line.continuesOnNextLine)) box=\(line.box.rounded)") }
        #expect(await grouper.group(lines).count == texts.count)
    }

    @Test("titles of a menu bar and cells of a table come out one by one", arguments: [1, 2] as [CGFloat])
    func wideGaps(scale: CGFloat) async throws {
        func row(_ words: [String], _ xs: [CGFloat], _ y: CGFloat) -> [Page.Line] {
            zip(words, xs).map { Page.Line(text: $0, origin: CGPoint(x: $1, y: y)) }
        }
        let rows = [["File", "Edit", "View", "Window", "Help"], ["Name", "Size", "Kind", "Owner", "Date"]]
        // As far apart as macOS sets them, and a little wider.
        func places(_ words: [String], _ gap: CGFloat) -> [CGFloat] {
            words.reduce(into: [20]) { xs, word in
                xs.append((xs.last ?? 0) + NSAttributedString(string: word, attributes: [.font: NSFont.systemFont(ofSize: 13)]).size().width + gap)
            }
        }
        let page = Page(
            size: CGSize(width: 520, height: 130),
            lines: row(rows[0], places(rows[0], 21), 14) + row(rows[1], places(rows[1], 34), 50)
                + [Page.Line(text: "This sentence has ordinary spaces and stays whole", origin: CGPoint(x: 20, y: 90))], scale: scale)
        let image = page.image()
        let read = try await VisionTextRecognizer.lines(in: try #require(image.source as? CGImagePixels), hint: [.english])
        print("GAPS read: \(read.map(\.text))")
        let parts = read.flatMap { line in
            ColorSampler.colors(of: line.box, in: image.source).map { WideGaps.split(line, colors: $0, in: image.source) } ?? [line]
        }
        print("GAPS split: \(parts.map(\.text))")
        #expect(Set(parts.map(\.text)) == Set(rows.flatMap { $0 } + ["This sentence has ordinary spaces and stays whole"]))
    }

    @Test("a dialog and two columns are grouped like a person would")
    func document() async throws {
        let bold = NSFont.boldSystemFont(ofSize: 17)
        let page = Page(
            size: CGSize(width: 900, height: 260),
            lines: [Page.Line(text: "화면 번역 사용하기", origin: CGPoint(x: 20, y: 16), font: bold)]
                + FixtureText.koreanParagraph.enumerated().map {
                    Page.Line(text: $0.element, origin: CGPoint(x: 20, y: 52 + CGFloat($0.offset) * 18))
                }
                + FixtureText.englishParagraph.enumerated().map {
                    Page.Line(text: $0.element, origin: CGPoint(x: 460, y: 52 + CGFloat($0.offset) * 18))
                }
                + [Page.Line(text: "계속", origin: CGPoint(x: 20, y: 170)), Page.Line(text: "Cancel", origin: CGPoint(x: 120, y: 170))])
        let blocks = await grouper.group(try await read(page, hint: ["ko", "en"]))
        print("DOCUMENT blocks: \(blocks.map { "\($0.lines.count)" })")
        #expect(blocks.count == 5)
        let resolved = LanguageResolver(detector: SystemLanguageDetector())
            .resolve(blocks, preferences: LanguagePreferences(target: .english, reads: [.korean]))
        #expect(resolved.filter { $0.source.language == .korean }.count == 3)
        #expect(resolved.filter { $0.source.language == .english }.count == 2)
    }

    @Test("languages in one picture are told apart")
    func mixed() async throws {
        let texts = [FixtureText.koreanUI[0], FixtureText.englishUI[0], "ファイルを保存できませんでした"]
        let page = Page.list(texts, spacing: 60)
        for hint in [[], ["ko", "en", "ja"]] {
            print("READ mixed, ticked \(hint): \(errorRate(texts, page.match(try await read(page, hint: hint))))")
        }
    }
}

@Suite("Language detection on the Mac")
struct DetectionTests {
    @Test("sentences of 20 or more letters: at least 98% right; shorter ones: at least 90%")
    func detection() {
        let resolver = LanguageResolver(detector: SystemLanguageDetector())
        var results: [Bool: (right: Int, total: Int)] = [:]
        let sets = [("ko", FixtureText.koreanUI), ("en", FixtureText.englishUI)] + FixtureText.others.map { ($0.language, $0.lines) }
        for (language, lines) in sets {
            // One capture per language, as on a real screen.
            let blocks = lines.enumerated().map {
                TextBlock(id: $0.offset, lines: [], text: $0.element, box: .zero)
            }
            for block in resolver.resolve(blocks, preferences: LanguagePreferences(target: LanguageTag(bcp47: "nl"))) {
                let isRight = block.source.language?.isSameLanguage(as: LanguageTag(bcp47: language)) == true
                let isLong = ScriptProfile(block.text).letters >= 20
                results[isLong, default: (0, 0)].total += 1
                if isRight { results[isLong, default: (0, 0)].right += 1 }
                if !isRight { print("DETECT \(language): \(block.text) -> \(block.source.language?.bcp47 ?? "unknown")") }
            }
        }
        for (isLong, count) in results { print("DETECT \(isLong ? "long" : "short"): \(count.right) of \(count.total)") }
        let long = results[true] ?? (0, 1), short = results[false] ?? (0, 1)
        #expect(Double(long.right) / Double(long.total) >= 0.98)
        #expect(Double(short.right) / Double(short.total) >= 0.90)
    }

    @Test("the dictionary knows words and word halves")
    func words() async {
        let checker = SystemWordChecker()
        let dictionaries = await MainActor.run { NSSpellChecker.shared.availableLanguages }
        print("WORDS dictionaries: \(dictionaries.joined(separator: " "))")
        #expect(await checker.isWord("example", language: nil))
        #expect(await !checker.isWord("exam ple".replacingOccurrences(of: " ", with: "x"), language: nil))
        #expect(await !checker.isWord("wellknown", language: nil))
    }
}
