import Foundation
import OverglossTestSupport
import Testing

@testable import OverglossCore

/// Cuts at the marks a test puts into its own copy of the text: "東京|都|に|行く".
private struct MarkedWords: WordSplitting {
    let marked: [String]
    init(_ marked: String...) { self.marked = marked }
    func boundaries(in text: String) -> Set<Int>? {
        guard let words = marked.map({ $0.split(separator: "|") }).first(where: { $0.joined() == text }) else { return nil }
        return words.reduce(into: [0]) { all, word in all.insert((all.max() ?? 0) + word.count) }
    }
}

private func glossary(_ pairs: (String, String)..., target: String? = nil) -> Glossary {
    Glossary(pairs.map { GlossaryEntry(term: $0.0, translation: $0.1, target: target.map(tag)) })
}

private func found(_ text: String, _ glossary: Glossary, into target: String = "de", _ words: any WordSplitting = NoWordSplitter()) -> [String] {
    GlossaryIndex(glossary, target: tag(target), words: words).terms(in: text).map(\.translation)
}

@Suite("Glossary")
struct GlossaryTests {
    @Test("44: a term is found as a whole word only", arguments: [
        ("Open the report now", true), ("Report", true), ("REPORT:", true), ("(report)", true), ("the report’s author", true),
        ("reports", false), ("a reporter", false), ("pre-report", false), ("report.pdf", false), ("my_report", false),
        ("https://example.com/report", false), ("report2", false), ("The report.", true),
    ])
    func wholeWords(text: String, isFound: Bool) {
        #expect(found(text, glossary(("report", "Akte"))) == (isFound ? ["Akte"] : []))
    }

    @Test("44: small letters stand for any case, a capital only for itself")
    func letterCase() {
        #expect(found("Ask us about the US", glossary(("US", "USA"))) == ["USA"])
        #expect(found("ask us", glossary(("US", "USA"))) == [])
        #expect(found("SAVE", glossary(("save", "sichern"))) == ["sichern"])
        #expect(found("ÉTAT", glossary(("état", "Staat"))) == ["Staat"])
        // The entry with the same letters wins over the one for any case.
        #expect(found("Save", glossary(("save", "klein"), ("Save", "groß"))) == ["groß"])
    }

    @Test("44: the longest term wins, and each is named once")
    func longest() {
        let terms = glossary(("quick", "schnell"), ("quick look", "Übersicht"), ("look", "Blick"))
        #expect(found("Quick Look and quick look, then look", terms) == ["Übersicht", "Blick"])
        // Two lines of a block, or two ways of writing an accent, are the same text.
        #expect(found("Quick\nLook", terms) == ["Übersicht"])
        #expect(found("cafe\u{301}", glossary(("café", "Kaffeehaus"))) == ["Kaffeehaus"])
        #expect(found("ＰＤＦ", glossary(("PDF", "Datei"))) == ["Datei"])
    }

    @Test("44: a language's own entry wins over the one for every language")
    func languages() {
        let terms = Glossary([
            GlossaryEntry(term: "home", translation: "Home"), GlossaryEntry(term: "home", translation: "홈", target: .korean),
            GlossaryEntry(term: "back", translation: "뒤로", target: .korean),
        ])
        #expect(found("home, back", terms, into: "ko") == ["홈", "뒤로"])
        #expect(found("home, back", terms, into: "de") == ["Home"])
    }

    @Test("45: Korean particles may follow a term, other letters may not", arguments: [
        ("보고서를 여세요", true), ("보고서에서는 안 보입니다", true), ("이 보고서", true), ("보고서들이", true), ("보고서입니다.", true),
        ("보고서철을 여세요", false), ("새보고서", false), ("보고 싶어요", false),
    ])
    func particles(text: String, isFound: Bool) {
        #expect(found(text, glossary(("보고서", "report")), into: "en") == (isFound ? ["report"] : []))
    }

    @Test("45: a Korean term of one syllable stands alone, because 회의 isn't 회 with a particle")
    func shortKorean() {
        #expect(found("회의 시간", glossary(("회", "round")), into: "en") == [])
        #expect(found("이 회 끝", glossary(("회", "round")), into: "en") == ["round"])
        #expect(found("PDF를 여세요", glossary(("PDF", "PDF file")), into: "en") == ["PDF file"])
    }

    @Test("44: a word before an apostrophe is another word, except with the 's of a possessor", arguments: [
        ("I won't pay", "won", false), ("I won’t pay", "won", false), ("We're done", "re", false), ("You can’t", "can", false),
        ("The report's author", "report", true), ("the reports’ author", "reports", true), ("l’école est fermée", "école", true),
        ("'report'", "report", true), ("‘report’", "report", true), ("Pay 5 won", "won", true),
    ])
    func apostrophes(text: String, term: String, isFound: Bool) {
        #expect(found(text, glossary((term, "x"))) == (isFound ? ["x"] : []))
    }

    @Test("44: words of other languages", arguments: [
        ("Werkbank öffnen", "Werk", false), ("Das Werk öffnen", "Werk", true), ("Straße", "straße", true), ("চালান খুলুন", "চালান", true),
        ("চালানের তারিখ", "চালান", false), ("C++ and C", "C++", true), ("Open the file", "", false), ("設定(せってい)", "設定", true),
    ])
    func scripts(text: String, term: String, isFound: Bool) {
        #expect(found(text, glossary((term, "x"))) == (isFound ? ["x"] : []))
    }

    @Test("45: a particle has to fit the sound before it, so that 전문가 is not 전문 with a particle", arguments: [
        ("전문가에게 문의", "전문", false), ("한국인 사용자", "한국", false), ("건축가", "건축", false), ("파일로 저장", "파일", true),
        ("폴더로 이동", "폴더", true), ("폴더를 열기", "폴더", true), ("파일이 없습니다", "파일", true), ("파일들은", "파일", true),
        ("설정으로 이동", "설정", true), ("설정로", "설정", false), ("폴더에서는", "폴더", true), ("폴더에서은", "폴더", false), ("앱으로만", "앱", false),
    ])
    func soundOfParticles(text: String, term: String, isFound: Bool) {
        #expect(found(text, glossary((term, "x")), into: "en") == (isFound ? ["x"] : []))
    }

    @Test("44: thousands of entries that begin alike don't hold up a translation")
    func many() {
        let index = GlossaryIndex(Glossary((0..<Glossary.maxEntries).map { GlossaryEntry(term: "term number \($0)", translation: "x") }), target: tag("de"))
        let text = String(repeating: "the time to talk ", count: 700)
        let start = ContinuousClock.now
        #expect(index.terms(in: text).isEmpty)
        // It took 20 seconds in a debug build.
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test("46: without spaces, the word splitter decides")
    func splitter() {
        let kyoto = glossary(("京都", "Kyoto"))
        #expect(found("東京都に行く", kyoto, into: "en", MarkedWords("東京|都|に|行く")) == [])
        #expect(found("京都に行く", kyoto, into: "en", MarkedWords("京都|に|行く")) == ["Kyoto"])
        #expect(found("请打开报告", glossary(("报告", "report")), into: "en", MarkedWords("请|打开|报告")) == ["report"])
        #expect(found("เปิดรายงานแล้ว", glossary(("รายงาน", "report")), into: "en", MarkedWords("เปิด|รายงาน|แล้ว")) == ["report"])
        #expect(found("プロファイル", glossary(("ファイル", "file")), into: "en", MarkedWords("プロファイル")) == [])
    }

    @Test("46: without a splitter, a term beside another letter of its script is left alone")
    func noSplitter() {
        #expect(found("東京都に行く", glossary(("京都", "Kyoto")), into: "en") == [])
        #expect(found("京都に行く", glossary(("京都", "Kyoto")), into: "en") == ["Kyoto"])
        #expect(found("プロファイル", glossary(("ファイル", "file")), into: "en") == [])
        #expect(found("PDFを開く", glossary(("PDF", "PDF file")), into: "en") == ["PDF file"])
    }

    @Test("47: a whole block is answered from the glossary, with its colon or dots")
    func whole() {
        let index = GlossaryIndex(
            Glossary([
                GlossaryEntry(term: "save as", translation: "Sichern unter"), GlossaryEntry(term: "Overgloss", isKept: true),
            ]), target: tag("de"))
        #expect(index.answer(for: "Save as") == .translation("Sichern unter"))
        #expect(index.answer(for: "Save As…") == .translation("Sichern unter…"))
        #expect(index.answer(for: "Save as...") == .translation("Sichern unter..."))
        #expect(index.answer(for: "Save as:") == .translation("Sichern unter:"))
        #expect(index.answer(for: "Overgloss") == .keep)
        #expect(index.answer(for: "Save as PDF") == nil)
        #expect(index.answer(for: "Save as?") == nil)
        #expect(index.terms(in: "Quit Overgloss") == [GlossaryTerm(term: "Overgloss", translation: "Overgloss")])
    }

    @Test("47: an entry may end with dots or a colon itself, as buttons do")
    func ownDots() {
        let index = GlossaryIndex(glossary(("Save As…", "Sichern unter …"), ("Name:", "Bezeichnung:"), ("Inc.", "GmbH")), target: tag("de"))
        #expect(index.answer(for: "Save As…") == .translation("Sichern unter …"))
        #expect(index.answer(for: "Name:") == .translation("Bezeichnung:"))
        #expect(index.answer(for: "Inc.") == .translation("GmbH"))
        #expect(index.answer(for: "Name") == nil)
    }

    @Test("48: the version follows what the entries say, and nothing else")
    func version() {
        let one = glossary(("a b", "c")), two = glossary(("a", "b c"))
        #expect(one.version == glossary(("a b", "c")).version)
        #expect(one.version != two.version)
        #expect(one.version != glossary(("a b", "c"), target: "de").version)
        #expect(Glossary().version == 0)
        var whole = one
        whole.entries[0].isForWholeTextOnly = true
        #expect(whole.version != one.version)
        // A row the user is still filling in changes nothing.
        #expect(Glossary(one.entries + [GlossaryEntry(term: "x", translation: " ")]).version == one.version)
    }

    @Test("50: a word with several meanings can be for whole texts only")
    func wholeOnly() {
        let run = GlossaryEntry(term: "run", translation: "실행", isForWholeTextOnly: true)
        let index = GlossaryIndex(Glossary([run, GlossaryEntry(term: "hallway", translation: "복도")]), target: .korean)
        #expect(index.answer(for: "Run") == .translation("실행"))
        #expect(index.terms(in: "Children must not run in the hallway.").map(\.term) == ["hallway"])
    }

    @Test("settings keep the glossary, and one damaged entry costs only itself")
    func stored() throws {
        var settings = AppSettings()
        settings.glossary = glossary(("report", "Akte"), target: "de")
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data) == settings)
        #expect(settings.preferences.glossary == settings.glossary)
        let damaged = #"{"glossary":{"entries":[{"term":3},{"term":"a","translation":"b"}]}}"#
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(damaged.utf8)).glossary.entries.map(\.term) == ["a"])
    }
}

@Suite("Glossary files")
struct GlossaryFileTests {
    private func read(_ text: String) throws -> [GlossaryEntry] { try GlossaryFile.read(Data(text.utf8)).entries }

    @Test("49: what is exported comes back the same, as CSV and as TSV", arguments: [GlossaryFile.Kind.csv, .tsv])
    func roundTrip(kind: GlossaryFile.Kind) throws {
        let entries = [
            GlossaryEntry(term: "Save, \"now\"", translation: "저장\t지금", target: .korean),
            GlossaryEntry(term: "Overgloss", isKept: true), GlossaryEntry(term: "réglages", translation: "Einstellungen; alle", target: tag("de"), isForWholeTextOnly: true),
            GlossaryEntry(term: "term", translation: "Begriff"),
        ]
        let data = GlossaryFile.write(Glossary(entries), as: kind)
        let back = try GlossaryFile.read(data).entries
        #expect(back.map(\.term) == entries.map { $0.tidy.term })
        #expect(back.map(\.translation) == entries.map { $0.tidy.translation })
        #expect(back.map(\.target) == entries.map(\.target))
        #expect(back.map(\.isKept) == entries.map(\.isKept))
        #expect(back.map(\.isForWholeTextOnly) == entries.map(\.isForWholeTextOnly))
    }

    @Test("49: files from spreadsheets: a mark at the start, semicolons, tabs, UTF-16, Windows lines, quotes")
    func spreadsheets() throws {
        #expect(try read("\u{FEFF}term;translation;language\r\nSave;Sichern;de\r\n").map(\.translation) == ["Sichern"])
        #expect(try read("Save\tSichern\nOpen\tÖffnen").map(\.term) == ["Save", "Open"])
        #expect(try read("\"a, \"\"b\"\"\",c\r\n\r\n\"two\nlines\",d").map(\.term) == ["a, \"b\"", "two lines"])
        let wide = try #require("Save\tSichern\tde\r\n".data(using: .utf16))
        #expect(try GlossaryFile.read(wide).entries.map(\.target) == [tag("de")])
        let bare = try #require("Save\tSichern\tde\r\n".data(using: .utf16LittleEndian))
        #expect(try GlossaryFile.read(bare).entries.map(\.target) == [tag("de")])
    }

    @Test("49: rows that say nothing are counted, not guessed")
    func skipped() throws {
        let result = try GlossaryFile.read(Data("Save,Sichern\nOpen,\n,Zu\nClose,Schließen,Klingon!\nOverglossX,OverglossX\n".utf8))
        #expect(result.entries.map(\.term) == ["Save", "OverglossX"])
        #expect(result.entries.map(\.isKept) == [false, true])
        #expect(result.skipped == 3)
    }

    @Test("49: a spreadsheet must not run an entry as a formula, and it comes back as it was", arguments: [GlossaryFile.Kind.csv, .tsv])
    func formulas(kind: GlossaryFile.Kind) throws {
        let texts = ["=HYPERLINK(\"x\",\"y\")", "+1 day", "-v", "@name", "'quoted'", "'=x", "''-y", "a=b"]
        let data = GlossaryFile.write(Glossary(texts.map { GlossaryEntry(term: $0, translation: "\($0) 2") }), as: kind)
        for row in String(decoding: data, as: UTF8.self).split(separator: "\r\n") {
            for cell in row.split(separator: kind == .csv ? "," : "\t") {
                #expect(!"=+-@".contains(cell.drop { $0 == "\"" || $0 == "\u{FEFF}" }.first ?? "x"), "\(row)")
            }
        }
        let back = try GlossaryFile.read(data).entries
        #expect(back.map(\.term) == texts)
        #expect(back.map(\.translation) == texts.map { "\($0) 2" })
    }

    @Test("49: a code that is no language is counted, not kept for a language that never comes")
    func codes() throws {
        let result = try GlossaryFile.read(Data("a,1x,jp\nb,1x,cn\nc,1x,xx\nd,1x,ko\ne,1x,kor\nf,1x,zh-Hant\ng,1x,pt_br\nh,1x,fil\ni,1x,KO\n".utf8))
        #expect(result.entries.map { $0.target?.bcp47 } == ["ko", "ko", "zh-Hant", "pt-BR", "fil", "ko"])
        #expect(result.skipped == 3)
    }

    @Test("49: characters nobody sees don't come in with a file")
    func invisible() throws {
        let entries = try read("sa\u{202E}ve,\u{1B}[31mSich\u{0007}ern\u{2066}\n\u{FEFF}Zero,می\u{200C}خواهم")
        #expect(entries.map(\.term) == ["save", "Zero"])
        // A joiner belongs to the spelling of Persian and Hindi.
        #expect(entries.map(\.translation) == ["[31mSichern", "می\u{200C}خواهم"])
    }

    @Test("49: something that isn't a list is refused")
    func refused() {
        #expect(throws: GlossaryFile.Problem.notText) { try GlossaryFile.read(Data([0xFF, 0xD8, 0xFF, 0x00, 0x9C, 0x81])) }
        #expect(throws: GlossaryFile.Problem.noEntries) { try GlossaryFile.read(Data("just some words\nand more".utf8)) }
        #expect(throws: GlossaryFile.Problem.tooLarge) { try GlossaryFile.read(Data(count: GlossaryFile.maxBytes + 1)) }
    }

    @Test("49: importing replaces the same term for the same language and adds the rest")
    func merging() {
        var mine = glossary(("save", "alt"), ("open", "auf"), target: "de")
        let change = mine.merge([
            GlossaryEntry(term: "save", translation: "neu", target: tag("de")), GlossaryEntry(term: "save", translation: "저장", target: .korean),
            GlossaryEntry(term: "open", translation: "auf", target: tag("de")),
        ])
        #expect(mine.entries.map(\.translation) == ["neu", "auf", "저장"])
        #expect(change == Glossary.Change(added: 1, replaced: 1))
    }

    @Test("49: there is a limit to how many entries fit")
    func limit() {
        var glossary = Glossary()
        let many = (0..<Glossary.maxEntries + 5).map { GlossaryEntry(term: "t\($0)", translation: "x") }
        #expect(glossary.merge(many) == Glossary.Change(added: Glossary.maxEntries, replaced: 0, refused: 5))
        #expect(glossary.entries.count == Glossary.maxEntries)
    }
}

@Suite("Glossary while translating")
struct GlossaryJobTests {
    private func run(
        _ texts: [String], _ glossary: Glossary, _ engine: FakeEngine, target: LanguageTag = tag("de"), coordinator given: TranslationCoordinator? = nil
    ) async -> JobSnapshot? {
        let lines = texts.enumerated().map { TextLine(text: $0.element, box: CGRect(x: 10, y: 10 + Double($0.offset) * 100, width: 300, height: 20)) }
        let coordinator = given ?? self.coordinator(lines, engine)
        let picture = CapturedImage(
            source: FakePixels(width: 800, height: 900),
            placement: ImagePlacement(display: DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 800, height: 900), scale: 1)))
        var last: JobSnapshot?
        for await next in await coordinator.start(preferences: LanguagePreferences(target: target, reads: [.korean], glossary: glossary), capture: { [picture] }) { last = next }
        return last
    }

    private func coordinator(_ lines: [TextLine], _ engine: FakeEngine) -> TranslationCoordinator {
        TranslationCoordinator(
            recognizer: FakeRecognizer(lines: lines), grouper: BlockGrouper(), resolver: LanguageResolver(detector: FakeDetector()),
            router: EngineRouter(order: [engine]))
    }

    @Test("47: a block that is one term needs no engine, not even one that is there")
    func whole() async throws {
        let engine = FakeEngine(support: .unsupported)
        let last = try #require(await run(["설정", "저장"], glossary(("설정", "Optionen"), ("저장", "Sichern")), engine))
        #expect(last.phase == .complete)
        #expect(last.blocks.map(\.translation) == ["Optionen", "Sichern"])
        #expect(last.engines == [.glossary])
        #expect(await engine.jobs.isEmpty)
    }

    @Test("47: a block to keep stays as it is on the screen")
    func kept() async throws {
        let engine = FakeEngine()
        let last = try #require(await run(["삼성", "저장"], Glossary([GlossaryEntry(term: "삼성", isKept: true)]), engine))
        #expect(last.blocks.map(\.status) == [.original, .translated("[de] 저장", .apple)])
    }

    @Test("50: terms inside a sentence reach only an engine that can use them")
    func terms() async throws {
        let words = glossary(("보고서", "Akte"))
        let apple = FakeEngine()
        _ = await run(["보고서를 여세요"], words, apple)
        #expect(await apple.jobs.flatMap(\.segments).flatMap(\.terms) == [])
        let ai = FakeEngine(id: .hyMT3, usesTerms: true, support: { _, _ in .ready })
        _ = await run(["보고서를 여세요"], words, ai)
        #expect(await ai.jobs.flatMap(\.segments).flatMap(\.terms) == [GlossaryTerm(term: "보고서", translation: "Akte")])
    }

    @Test("48: a changed glossary asks the engine again, the same one doesn't")
    func cache() async throws {
        let engine = FakeEngine(id: .hyMT3, usesTerms: true, support: { _, _ in .ready })
        let line = TextLine(text: "보고서를 여세요", box: CGRect(x: 10, y: 10, width: 300, height: 20))
        let coordinator = coordinator([line], engine)
        for words in [Glossary(), glossary(("보고서", "Akte")), glossary(("보고서", "Akte")), glossary(("보고서", "Bericht"))] {
            _ = await run([], words, engine, coordinator: coordinator)
        }
        #expect(await engine.jobs.count == 3)
    }
}
