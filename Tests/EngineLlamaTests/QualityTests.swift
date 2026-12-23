#if canImport(LlamaRuntime)
import Foundation
import HelperCore
import Testing

@testable import EngineLlama
@testable import OverglossCore

/// Compares ways of asking the real 1.8B on 40 of our own strings, by what a program can check: weekdays,
/// months and numbers against the system's own names. It can't tell whether a translation is good.
///
/// OVERGLOSS_MODEL=... OVERGLOSS_QUALITY=current swift test --no-parallel --filter Quality
private let modelFile = ProcessInfo.processInfo.environment["OVERGLOSS_MODEL"].map { URL(fileURLWithPath: $0) }
private let way = ProcessInfo.processInfo.environment["OVERGLOSS_QUALITY"] ?? ""

@Suite("Quality", .enabled(if: modelFile != nil && !way.isEmpty), .serialized)
struct QualityTests {
    /// The number is the one written as a word.
    static let strings: [(text: String, number: Int?)] = [
        ("Wednesday", nil), ("Wed 23 Dec 12:28 AM", nil), ("The report is due on Thursday.", nil), ("Closed on Sundays", nil),
        ("Every Tuesday at 9:00", nil), ("The backup runs on Friday night.", nil), ("Next meeting: Monday, 4 May", nil),
        ("Open on Saturday until 18:00", nil),
        ("March", nil), ("Expires in August 2027", nil), ("Paid on 2 June", nil), ("Invoice for September", nil),
        ("Your plan renews on 1 October.", nil), ("Last sync: 14 Feb", nil), ("July report", nil), ("Available from November", nil),
        ("Three files were moved.", 3), ("Two people are editing", 2), ("Try again in five minutes.", 5), ("Seven new messages", 7),
        ("Nine of ten steps done", 9), ("Four items selected", 4), ("Delete all six photos?", 6), ("Eight updates available", 8),
        ("Copied 3 of 12 files", nil), ("Room 204 is free until 16:30.", nil), ("27.3 GB of 1,540 GB available", nil),
        ("Version 26.4.1 is ready", nil), ("Delete %@?", nil), ("Hello {name}, welcome back", nil), ("Battery at 85%", nil),
        ("Price: $1,299.00", nil),
        ("Open", nil), ("Save", nil), ("Files", nil), ("Post", nil), ("View", nil), ("Run", nil), ("Back", nil), ("Close", nil),
    ]
    /// For "dates" and "spelled": as menu bars, lists and calendars write them.
    static let dates = [
        "Wed 23 Dec 12:28 AM", "Mon 4 May", "Tue 9:00", "Thu 1 Oct 17:45", "Fri, 13 Nov 2026", "Sat 20 Jun", "Sun 7 Mar 08:15",
        "Due Wed 14:00", "Last sync: 14 Feb", "Mon–Fri 8:00–18:00", "Updated 3 Aug 2026", "Thu, Apr 9", "Tue Sep 8 11:30 PM", "Sat, Jan 2",
    ]
    static let nearby = ["All documents", "Unsaved changes in Report.txt"]

    @Test("ways of asking", .enabled(if: way != "blocks"), arguments: ["ko", "bn", "hi", "ta", "fa", "he"])
    func compare(target: String) async throws {
        let helper = InProcessHelper(), shelf = ModelShelf(advisor: ModelAdvisor(memory: 8)), model = ModelCatalog.small
        shelf.update(files: [model.id: try #require(modelFile)], chosen: nil, speeds: [:])
        let session = ModelSession(helper: helper, shelf: shelf)
        let language = tag(target), entry = try #require(HyLanguages.entry(for: language))
        let prompts = PromptBuilder(model: model, target: entry)

        func ask(_ text: String, _ seed: UInt32) async throws -> (String, Bool) {
            var request = prompts.plain(text, seed: seed)
            if way == "chinese" {
                request = copy(request, text: "将以下文本翻译为\(entry.chinese)，注意只需要输出翻译后的结果，不要额外解释：\n\n\(text)")
            } else if way != "plain", PromptBuilder.isShort(text) {
                request = prompts.withBackground(text, Self.nearby)
                request = copy(request, seed: request.sampling.seed + seed)
            }
            if way == "greedy" { request = copy(request, temperature: 0) }
            let result = try await session.generate(request, with: model) { _ in }
            return (AnswerCheck.tidy(result.text, for: text), result.isComplete)
        }

        var problems: [String: Int] = [:], dates = (right: 0, wrong: 0, unknown: 0), words = (right: 0, wrong: 0, unknown: 0)
        let seeds: [UInt32] = way == "greedy" ? [0] : [0, 1]
        for seed in seeds {
            for (text, number) in ["dates", "spelled"].contains(way) ? Self.dates.map({ ($0, nil) }) : Self.strings {
                let (answer, isComplete) = try await ask(way == "spelled" ? DateNames.spelledOut(text, .english) : text, seed)
                let check = AnswerCheck(source: text, target: language, background: PromptBuilder.isShort(text) ? Self.nearby : [], language: .english)
                let problem = check.problem(with: answer, isComplete: isComplete)?.rawValue ?? "-"
                problems[problem, default: 0] += 1
                var verdict = "-"
                let english = DateNames.Names.of(.english), names = DateNames.Names.of(language)
                for (read, written) in [(english.weekdays, names.weekdays), (english.months, names.months)] {
                    let before = DateNames.find(read.source, in: text, isExact: true)
                    guard !before.isEmpty else { continue }
                    let after = DateNames.find(written.answer, in: answer, isExact: false)
                    if after == before { dates.right += 1 } else if after.isEmpty { dates.unknown += 1; verdict = "no name" } else { dates.wrong += 1; verdict = "WRONG DATE" }
                }
                if let number {
                    switch Self.number(number, in: answer, language) {
                    case true?: words.right += 1
                    case false?: words.wrong += 1; verdict = "WRONG NUMBER"
                    case nil: words.unknown += 1; verdict = "no number"
                    }
                }
                print("QUALITY \(way) \(target) \(seed) | \(text) | \(answer.replacingOccurrences(of: "\n", with: "⏎")) | \(problem) | \(verdict)")
            }
        }
        print("SCORE \(way) \(target): runs \(seeds.count), dates \(dates), number words \(words), checks \(problems.sorted { $0.key < $1.key })")
    }

    /// Five blocks in one request, split by a mark. Counts requests in which a block or the mark was lost.
    @Test("several blocks in one request", .enabled(if: way == "blocks"), arguments: ["ko", "bn", "hi", "ta", "fa", "he"])
    func blocks(target: String) async throws {
        let helper = InProcessHelper(), shelf = ModelShelf(advisor: ModelAdvisor(memory: 8)), model = ModelCatalog.small
        shelf.update(files: [model.id: try #require(modelFile)], chosen: nil, speeds: [:])
        let session = ModelSession(helper: helper, shelf: shelf), prompts = PromptBuilder(model: model, target: try #require(HyLanguages.entry(for: tag(target))))
        var broken = 0, problems = 0
        for start in stride(from: 0, to: Self.strings.count, by: 5) {
            let texts = Self.strings[start..<start + 5].map(\.text)
            let answer = try await session.generate(prompts.plain(texts.joined(separator: "\n⟦#⟧\n")), with: model) { _ in }.text
            let parts = answer.components(separatedBy: "⟦#⟧")
            if parts.count == 5 {
                for (text, part) in zip(texts, parts) {
                    if AnswerCheck(source: text, target: tag(target), language: .english).problem(with: part.trimmingCharacters(in: .whitespacesAndNewlines), isComplete: true) != nil { problems += 1 }
                }
            } else {
                broken += 1
            }
            print("BLOCKS \(target) | \(answer.replacingOccurrences(of: "\n", with: "⏎"))")
        }
        print("SCORE blocks \(target): requests 8, marks lost in \(broken), bad answers in the others \(problems)")
    }

    private func copy(_ old: GenerateRequest, text: String? = nil, temperature: Float? = nil, seed: UInt32? = nil) -> GenerateRequest {
        var sampling = old.sampling
        sampling.temperature = temperature ?? sampling.temperature
        sampling.seed = seed ?? sampling.seed
        return GenerateRequest(
            modelID: old.modelID, before: old.before, text: text ?? old.text, after: old.after, measured: old.measured,
            lengthFactor: old.lengthFactor, extraTokens: old.extraTokens, sampling: sampling)
    }

    /// True when the number is there as digits or as the system spells it, false when another one is, nil when none is.
    static func number(_ number: Int, in answer: String, _ language: LanguageTag) -> Bool? {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: language.bcp47)
        // "৩টি" and "3개" are 3.
        let digits = String(String.UnicodeScalarView(answer.unicodeScalars.map { scalar in
            guard scalar.properties.numericType == .decimal, let value = scalar.properties.numericValue else { return " " }
            return Unicode.Scalar(UInt8(48 + Int(value)))
        })).split(separator: " ").compactMap { Int($0) }
        func isWritten(_ value: Int) -> Bool {
            if digits.contains(value) { return true }
            guard let word = formatter.string(from: NSNumber(value: value)) else { return false }
            return answer.contains(word)
        }
        if isWritten(number) { return true }
        return (2...10).contains { $0 != number && isWritten($0) } ? false : nil
    }
}
#endif
