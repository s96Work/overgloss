import Foundation
import Testing

@testable import OverglossCore

@Suite("The app's own language")
struct InterfaceTests {
    @Test("161: the app speaks the first of the Mac's languages it knows, and English otherwise", arguments: [
        (["ko"], "ko"), (["ko-KR", "en-US"], "ko"), (["en-GB", "ko-KR"], "en"), (["ja-JP", "ko-KR"], "ko"), (["fr"], "en"), ([], "en"),
    ])
    func choice(preferred: [String], expected: String) {
        #expect(InterfaceLanguage(preferred: preferred).rawValue == expected)
    }

    @Test("162: values go where the text wants them, and never change it")
    func values() {
        let (name, count) = ("Hy-MT3", 3)
        let phrase: Phrase = "Remove \(name) and \(count)?"
        #expect(phrase.key == "Remove {1} and {2}?")
        #expect(phrase.text(in: .english) == "Remove Hy-MT3 and 3?")
        #expect(Phrase.fill("{2}, {1}, {2}", ["a", "b"]) == "b, a, b")
        // What a value says is never read as a pattern.
        #expect(Phrase.fill("{1}(을/를) {2}", ["{2}", "x"]).hasPrefix("{2}"))
        #expect(Phrase.fill("{3} {a} { {1}", ["x"]) == "{3} {a} { x")
        // A text nobody translated stays English.
        let unknown: Phrase = "Nobody translated \(name)"
        #expect(unknown.text(in: .korean) == "Nobody translated Hy-MT3")
    }

    @Test("163: Korean particles follow the word before them", arguments: [
        ("한국어", "를", "로", "가", "는", "와"), ("영어(영국)", "를", "로", "가", "는", "와"), ("말", "을", "로", "이", "은", "과"),
        ("일본", "을", "으로", "이", "은", "과"), ("3", "을", "으로", "이", "은", "과"), ("5", "를", "로", "가", "는", "와"),
        ("1", "을", "로", "이", "은", "과"), ("1.8B", "를", "로", "가", "는", "와"), ("Slack", "을(를)", "(으)로", "이(가)", "은(는)", "과(와)"),
        ("“파일”", "을", "로", "이", "은", "과"), ("(일본)", "을", "으로", "이", "은", "과"), ("R", "을", "로", "이", "은", "과"),
        ("메모".decomposedStringWithCanonicalMapping, "를", "로", "가", "는", "와"), ("ノート", "을(를)", "(으)로", "이(가)", "은(는)", "과(와)"),
        ("", "을(를)", "(으)로", "이(가)", "은(는)", "과(와)"),
    ])
    func particles(word: String, object: String, toward: String, subject: String, topic: String, with: String) {
        #expect(Phrase.fill("{1}(을/를)", [word]) == word + object)
        #expect(Phrase.fill("{1}(으로/로)", [word]) == word + toward)
        #expect(Phrase.fill("{1}(이/가)", [word]) == word + subject)
        #expect(Phrase.fill("{1}(은/는)", [word]) == word + topic)
        #expect(Phrase.fill("{1}(과/와)", [word]) == word + with)
    }

    // MARK: - Every text

    @Test("164: every text in the source code has a Korean one, with the same values, and none is left over")
    func complete() throws {
        let used = try SourceTexts.all(), table = Korean.texts
        #expect(used.count > 300, "the reader of the source code found only \(used.count)")
        for (key, place) in used.sorted(by: { $0.key < $1.key }) {
            guard let korean = table[key] else {
                Issue.record("no Korean for “\(key)”, \(place)")
                continue
            }
            #expect(Self.numbers(korean) == Self.numbers(key), "other values in “\(korean)”, \(place)")
            #expect(!korean.isEmpty && korean.trimmingCharacters(in: .whitespaces) == korean, "\(place)")
            let filled = Phrase.fill(korean, Array(repeating: "한국어", count: 9))
            #expect(!filled.contains("/를") && !filled.contains("/가)") && !filled.contains("/는)") && !filled.contains("/로)"), "a particle in “\(korean)” stands apart from its value")
        }
        // Swapped values look right in the table and are wrong in the app, so each text that needs it is named here.
        let reordered = table.filter { Self.order($0.value) != Self.order($0.key) }.keys.sorted()
        #expect(reordered == [
            "Anthropic charges your own account: {1} for 2,000 characters with {2}. This is an estimate.", "Step {1} of {2}",
            "{1} left out, because the glossary holds {2}", "{1}%, {2} of {3}", "{1}, {2} of {3}",
        ].sorted())
        for key in table.keys.sorted() where used[key] == nil { Issue.record("nobody uses “\(key)”") }
    }

    private static func order(_ text: String) -> [Substring] { text.matches(of: #/\{\d+\}/#).map(\.output) }

    private static func numbers(_ text: String) -> Set<Substring> {
        Set(text.matches(of: #/\{\d+\}/#).map(\.output))
    }

    @Test("165: no text of the interface is written without tr()")
    func untranslated() throws {
        for place in try SourceTexts.bare() { Issue.record("\(place)") }
    }

    @Test("166: names of languages, sizes and errors in Korean")
    func inKorean() {
        InterfaceLanguage.$scoped.withValue(.korean) {
            #expect(LanguageTag.english.displayName() == "영어")
            #expect(LanguageTag(bcp47: "bn").displayName() == "벵골어")
            #expect(LanguageTag(bcp47: "zh-Hant").displayName() == "중국어(번체)")
            #expect(OverglossError.alreadyInTarget(.korean).userMessage.contains("한국어"))
            #expect(OverglossError.pairNotDownloaded(from: .english, to: .korean).userMessage.contains("영어를 한국어로"))
            #expect(DownloadState.paused(received: 1, total: 2, problem: nil).text.contains("50%"))
        }
        #expect(LanguageTag.english.displayName() == "English")
    }

    @Test("168: prices, and what VoiceOver reads of a block, are in the language of the app too")
    func inKoreanToo() {
        InterfaceLanguage.$scoped.withValue(.korean) {
            #expect(CloudUsage.text(dollars: 0) == "$0.00")
            #expect(CloudUsage.text(dollars: 0.0006) == "$0.01 미만")
            #expect(CloudUsage.text(dollars: 12.345) == "약 $12.35")
            #expect(BlockSpeech.text(translation: "저장", original: "Save") == "저장. 원문: Save")
        }
    }

    @Test("166: what goes to an engine or into a problem report doesn't depend on the app's language")
    func fixed() {
        InterfaceLanguage.$scoped.withValue(.korean) {
            let report = ProblemReport(version: "1", system: "2", chip: "3", memory: 4, events: [])
            #expect(report.text.contains("No events since Overgloss was opened."))
        }
    }
}

/// Reads our own source code.
enum SourceTexts {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources")

    private static func files(_ folders: [String]) throws -> [(name: String, text: String)] {
        try folders.flatMap { folder in
            try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "swift" }
                .map { ("\(folder)/\($0.lastPathComponent)", try String(contentsOf: $0, encoding: .utf8)) }
        }
    }

    /// The key of every `tr("…")`, and where it is.
    static func all() throws -> [String: String] {
        var found: [String: String] = [:]
        for file in try files(["OverglossCore", "OverglossMac", "OverglossApp", "EngineLlama", "EngineCloud", "EngineApple", "OCRTesseract"]) {
            let code = Array(file.text)
            for (line, start) in calls(of: "tr(", in: code) {
                guard code.indices.contains(start), code[start] == "\"" else {
                    if !file.name.hasSuffix("Interface.swift") { found["\(file.name):\(line) has tr() without a text in it"] = file.name }
                    continue
                }
                found[literal(code, from: start).key] = "\(file.name):\(line)"
            }
        }
        return found
    }

    /// Places where a view or a menu gets an English text directly.
    static func bare() throws -> [String] {
        let takesText = [
            "Text(", "Button(", "Label(", "Toggle(", "Picker(", "Menu(", "Section(", "TextField(", "SecureField(", "LabeledContent(", "Tab(",
            "Link(", "ProgressView(", ".help(", ".accessibilityLabel(", ".confirmationDialog(", "announce(", "title: ", "toolTip = ", "entry(",
            "text: ", "name: ", "checked(", "item(", "noteRow(", "add(", "TextSheet(title: ", "return ", ".append(", "? ", ": ", "say(", "make(",
        ]
        // Names, which are the same in every language, and what only macOS or the code reads.
        let names: Set<String> = [
            "Overgloss", "MIT", "Claude", "Overgloss/Models", "Overgloss/Reading", "Overgloss/{1}", "Claude Opus 5.6", "Claude Haiku 5.5",
            "Hy-MT3", "Hy-MT3 1.8B", "Hy-MT3 7B", "Hy-MT3 30B", "Apache 2.0", "{1} GB", "{1} MB", "{1} KB", "Chinese (Traditional)", "Chinese (Simplified)", "Bengali", "Hant", "Hans",
        ]
        // The self-tests, our sample, logs and problem reports, and what a model reads.
        let notForPeople = [
            "SelfTest", "SampleImage", "Diagnostics", "ProblemReport.swift", "MacInfo", "HyLanguages", "PromptBuilder", "ClaudeRequest", "AnswerCheck", "Korean.swift",
        ]
        var found: Set<String> = []
        for file in try files(["OverglossApp", "OverglossCore", "OverglossMac", "EngineLlama", "EngineCloud", "EngineApple", "OCRTesseract"])
        where !notForPeople.contains(where: file.name.contains) {
            let code = Array(file.text)
            for start in takesText {
                for (line, index) in calls(of: start, in: code) where code.indices.contains(index) && code[index] == "\"" {
                    let key = literal(code, from: index).key
                    // Two words, or one with a capital letter: something for people.
                    let letters = key.replacing(#/\{\d+\}/#, with: "")
                    guard !names.contains(key), letters.contains(where: \.isLetter), letters.first?.isUppercase == true || letters.contains(" ")
                    else { continue }
                    found.insert("\(file.name):\(line) \(key)")
                }
            }
        }
        return found.sorted()
    }

    /// Line and place after every `name`, outside comments, where no other word runs into it.
    private static func calls(of name: String, in code: [Character]) -> [(line: Int, index: Int)] {
        var found: [(Int, Int)] = [], line = 1, index = 0
        let name = Array(name)
        while index < code.count {
            if code[index] == "\n" { line += 1 }
            if code[index] == "/", index + 1 < code.count, code[index + 1] == "/", index == 0 || code[index - 1].isWhitespace {
                while index < code.count, code[index] != "\n" { index += 1 }
                continue
            }
            let isStart = index == 0 || !(code[index - 1].isLetter || code[index - 1].isNumber || code[index - 1] == "_") || name[0] == "."
            if isStart, index + name.count <= code.count, code[index..<index + name.count].elementsEqual(name) {
                var next = index + name.count, extra = 0
                while next < code.count, code[next].isWhitespace {
                    if code[next] == "\n" { extra += 1 }
                    next += 1
                }
                found.append((line + extra, next))
            }
            index += 1
        }
        return found
    }

    /// The text of a literal, as `Phrase` makes it.
    private static func literal(_ code: [Character], from start: Int) -> (key: String, end: Int) {
        var key = "", index = start + 1, values = 0
        while index < code.count, code[index] != "\"" {
            guard code[index] == "\\" else {
                key.append(code[index])
                index += 1
                continue
            }
            let next = code[index + 1]
            index += 2
            guard next == "(" else {
                key.append(next == "n" ? "\n" : next)
                continue
            }
            values += 1
            key += "{\(values)}"
            var depth = 1
            while depth > 0 {
                if code[index] == "\"" { index = literal(code, from: index).end }
                if code[index] == "(" { depth += 1 } else if code[index] == ")" { depth -= 1 }
                index += 1
            }
        }
        return (key, index)
    }
}
