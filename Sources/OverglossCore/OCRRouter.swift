import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum LineReaderState: Sendable, Equatable {
    /// This reader has nothing for the language.
    case unsupported
    /// Its language data isn't here yet.
    case missing(bytes: Int64)
    case ready
}

/// Reads pictures of single lines, in the languages the first recogniser lacks. Tesseract, in the app.
public protocol LineReading: Sendable {
    func state(of language: LanguageTag) async -> LineReaderState
    /// `line` is dark on light. The words come in reading order; none when nothing could be read.
    func read(_ line: GrayImage, as language: LanguageTag) async throws -> [ReadWord]
    /// The height in pixels, from the top of the highest letter to the lowest, at which this language reads best.
    func bestHeight(for language: LanguageTag) -> Double
    /// Whether the line really says this, in Latin letters. Vision reads some Georgian as "Rumongos" and is
    /// sure of it, but another reader never makes up the same word.
    func confirms(_ latin: String, on line: GrayImage) async -> Bool
}

extension LineReading {
    public func confirms(_ latin: String, on line: GrayImage) async -> Bool { false }
    public func bestHeight(for language: LanguageTag) -> Double { 48 }
}

/// Reads with Vision first. What Vision missed or can't be trusted with goes line by line to the
/// readers of the languages the user ticked, and comes as a second batch.
public struct OCRRouter: TextRecognizing {
    /// All start values.
    public struct Rules: Sendable {
        /// Confident text over this much of a line's width counts as read.
        public var covered: CGFloat = 0.8
        /// Below this, on average, a reader's words are thrown away. Weak: some wrong lines score higher.
        public var minimum = 65.0
        /// The same when every word is made of the language's own letters. Long words get low marks even
        /// when they are right, and nonsense mixes letters, digits and signs.
        public var minimumForCleanWords = 25.0
        /// So many letters are needed for that. Nonsense comes in short pieces.
        public var lettersOfCleanWords = 5
        /// The same where Vision was sure of what it read, in letters that are neither Latin nor the language's own.
        public var minimumOverVision = 80.0
        /// A weak line needs so many letters to be believed because of the others. Icons give one or two.
        public var lettersOfWeakLines = 4
        /// The same in place of Latin letters, which are often right: German words give an Armenian reader a few
        /// letters too. The surer the reading, the less of the line has to be in the language's letters.
        public var overLatin: [(mark: Double, share: Double)] = [(92, 0.15), (75, 0.25), (60, 0.5)]
        /// The same once the picture has shown that it holds the language.
        public var overLatinAtHome = (mark: 45.0, share: 0.9)
        /// Good enough to try no other script.
        public var sure = 85.0
        /// After this many lines like that, weak lines of the same language are believed too.
        public var strongLines = 3
        public var linesAtOnce = 4
        /// With this many lines or fewer, everything is read again: there is little else to go by.
        public var fewLines = 4
        /// After this long, what has been read so far is shown.
        public var firstResults: Duration = .seconds(2)
        /// After this long, the rest stays unread.
        public var limit: Duration = .seconds(15)
        /// This many unread lines, and more than were read, are worth a message.
        public var worthMentioning = 2

        public init() {}
    }

    private let first: any TextRecognizing
    private let reader: any LineReading
    private let finder = LineFinder()
    private let rules: Rules

    public init(first: any TextRecognizing, reader: any LineReading, rules: Rules = Rules()) {
        self.first = first
        self.reader = reader
        self.rules = rules
    }

    public func supportedLanguages() async -> [LanguageTag] { await first.supportedLanguages() }

    public func recognize(_ image: CapturedImage, hint: [LanguageTag]) -> AsyncThrowingStream<RecognitionBatch, any Error> {
        AsyncThrowingStream { output in
            let task = Task {
                do {
                    try await run(image, hint) { output.yield($0) }
                    output.finish()
                } catch {
                    output.finish(throwing: OverglossError.wrapping(error, as: .readingFailed))
                }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - The process

    private func run(
        _ image: CapturedImage, _ hint: [LanguageTag], send: @escaping @Sendable (RecognitionBatch) -> Void
    ) async throws {
        let known = await first.supportedLanguages()
        var ready: [LanguageTag] = [], missing: (LanguageTag, Int64)?
        for language in hint where !known.contains(where: { $0.isSameLanguage(as: language) }) {
            switch await reader.state(of: language) {
            case .ready: ready.append(language)
            case .missing(let bytes): missing = missing ?? (language, bytes)
            case .unsupported: break
            }
        }

        // Finding lines takes much less time than Vision, so it costs nothing.
        async let search = found(in: image)
        var lines: [TextLine] = []
        for try await batch in first.recognize(image, hint: hint) {
            if ready.isEmpty { send(batch) }
            lines.removeAll { batch.replaces($0) }
            lines += batch.added
        }
        let (gray, boxes) = await search
        try Task.checkCancellation()

        // Labels side by side come as one line now and then. Each is read, and kept or replaced, alone.
        if !ready.isEmpty {
            lines = lines.flatMap { line in
                ColorSampler.colors(of: line.box, in: image.source).map { WideGaps.split(line, colors: $0, in: image.source) } ?? [line]
            }
        }
        let firstReads = Set(hint.filter { language in known.contains { $0.isSameLanguage(as: language) } }.flatMap(\.scripts))
        var plan = ReadingPlan(lines: lines, found: boxes, languages: ready, covered: rules.covered, firstReads: firstReads)
        var unread = plan.pieces.count { $0.isUnread }
        if let gray, !ready.isEmpty {
            let shown = plan.takeSure()
            if !shown.isEmpty { send(RecognitionBatch(added: shown)) }
            let work = LineWork(reader: reader, languages: ready, rules: rules, readsArabic: firstReads.contains(.arabic))
            unread = try await read(plan, in: gray, work, send)
        }
        let read = lines.count { !$0.isBlank && $0.confidence > 0.9 }
        guard unread >= rules.worthMentioning, unread > read else { return }
        if let missing { throw OverglossError.readingDataMissing(missing.0, bytes: missing.1) }
        if ready.isEmpty { throw OverglossError.unreadText }
    }

    private func found(in image: CapturedImage) async -> (GrayImage?, [CGRect]) {
        guard let gray = image.source.gray() else { return (nil, []) }
        return (gray, finder.lines(in: gray))
    }

    /// Returns how many pieces nobody could read.
    private func read(
        _ plan: ReadingPlan, in gray: GrayImage, _ work: LineWork, _ send: (RecognitionBatch) -> Void
    ) async throws -> Int {
        guard !plan.pieces.isEmpty else { return 0 }
        var delivery = Delivery(plan: plan)
        let began = ContinuousClock.now
        var failures = 0, tried = 0, isFirst = true
        func read(_ todo: [Int]) async throws { try await withThrowingTaskGroup(of: (Int, LineWork.Outcome).self) { group in
            var next = 0
            func start(_ position: Int) {
                let index = todo[position], piece = plan.pieces[index]
                tried += 1
                group.addTask { (index, await work.read(piece.box, in: gray, over: piece.claim)) }
            }
            while next < min(rules.linesAtOnce, todo.count) {
                start(next)
                next += 1
            }
            while let (index, outcome) = try await group.next() {
                try Task.checkCancellation()
                if case .failed = outcome { failures += 1 }
                delivery.add(outcome, for: index)
                let elapsed = ContinuousClock.now - began
                if next < todo.count, elapsed < rules.limit {
                    start(next)
                    next += 1
                }
                if isFirst, elapsed > rules.firstResults, let batch = await delivery.batch(work, isLast: false) {
                    isFirst = false
                    send(batch)
                }
            }
        } }
        try await read(plan.pieces.indices.filter { !plan.pieces[$0].isProbablyRead })
        // Vision reads some Georgian or Kannada lines as Latin letters, and is sure of it. Only a picture that
        // has such a language in it is worth the time.
        let rest = plan.pieces.indices.filter { plan.pieces[$0].isProbablyRead }
        if !rest.isEmpty, ContinuousClock.now - began < rules.limit {
            let hasStrongLines = await work.hasStrongLines
            if hasStrongLines || plan.pieces.count <= rules.fewLines { try await read(rest) }
        }
        if let batch = await delivery.batch(work, isLast: true) { send(batch) }
        // The helper is broken, and Vision found nothing either.
        if tried > 0, failures == tried, plan.lines.allSatisfy(\.isBlank) { throw OverglossError.readingFailed }
        return delivery.unread
    }
}

extension TextLine {
    var isBlank: Bool { text.allSatisfy(\.isWhitespace) }

    /// The words that stand about there, as if all letters were equally wide. Nothing of a line nobody was sure of.
    func words(within area: CGRect) -> String {
        guard confidence > 0.9, !text.isEmpty else { return "" }
        let isRightToLeft = WritingDirection(of: text) == .rightToLeft, step = box.width / CGFloat(text.count)
        return text.split(whereSeparator: \.isWhitespace).filter { word in
            let start = CGFloat(text.distance(from: text.startIndex, to: word.startIndex)) + CGFloat(word.count) / 2
            let x = isRightToLeft ? box.maxX - start * step : box.minX + start * step
            return x >= area.minX && x <= area.maxX
        }.joined(separator: " ")
    }
}

/// Which lines are read already, and which have to be read by somebody else.
struct ReadingPlan: Sendable {
    /// What the first reader saw, where it may well be right.
    struct Claim: Sendable, Equatable {
        let text: String
        /// It can still be wrong: Hebrew comes back as junk.
        let isSure: Bool
        var script: TextScript? { ScriptProfile(text).dominant }
    }

    struct Piece: Sendable, Equatable {
        let box: CGRect
        /// The lines of the first reader in the same place.
        let lines: [Int]
        /// What it saw over the whole piece.
        let claim: Claim?
        /// Nobody saw anything here that can be right.
        let isUnread: Bool
        /// Good as it is, unless the picture turns out to hold one of the languages.
        var isProbablyRead = false
    }

    let lines: [TextLine]
    private(set) var pieces: [Piece] = []
    /// Already sent, by index.
    private(set) var sent: Set<Int> = []

    /// `firstReads`: scripts of the languages the user reads and the first reader knows.
    init(lines: [TextLine], found: [CGRect], languages: [LanguageTag], covered: CGFloat, firstReads: Set<TextScript> = []) {
        self.lines = lines
        let scripts = Set(languages.flatMap(\.scripts))
        // Vision makes up text for Hebrew, now and then with full confidence.
        let trustsNothing = scripts.contains(.hebrew)
        let sure = lines.map { !$0.isBlank && $0.confidence > 0.9 }
        func isShared(_ line: TextLine) -> Bool {
            guard let script = ScriptProfile(line.text).dominant else { return false }
            // Vision takes Lao for Thai.
            if script == .thai, scripts.contains(.lao), !firstReads.contains(.thai) { return true }
            return scripts.contains(script) && script != .latin
        }
        /// Vision is right about most Korean lines it isn't sure of, and about some Latin ones. In other scripts,
        /// such as Thai for somebody who reads Bengali, it makes them up.
        func claim(_ indices: [Int]) -> Claim? {
            let isSure = indices.allSatisfy { sure[$0] }
            let text = indices.sorted { lines[$0].box.minX < lines[$1].box.minX }.map { lines[$0].text }.joined(separator: " ")
            let claim = Claim(text: text, isSure: isSure)
            return isSure || claim.script == .latin || claim.script.map(firstReads.contains) == true ? claim : nil
        }
        let isLegible = lines.map { !$0.isBlank && $0.confidence >= 0.5 }
        var used: Set<Int> = []
        for box in found {
            let here = lines.indices.filter { Self.isSameRow(lines[$0].box, box) }
            guard !here.contains(where: { lines[$0].isVertical }) else { continue }
            used.formUnion(here)
            let good = here.filter { sure[$0] }
            let width = Self.width(of: good.map { lines[$0].box }, within: box)
            let isRead = width >= covered * box.width
            if isRead, !languages.isEmpty {
                let isDoubted = trustsNothing || good.contains(where: { isShared(lines[$0]) })
                guard isDoubted || good.contains(where: { Self.canBeMistaken(lines[$0]) }) else { continue }
                pieces.append(Piece(box: box, lines: here, claim: claim(good), isUnread: false, isProbablyRead: !isDoubted))
            } else if !isRead {
                let legible = here.filter { isLegible[$0] }
                let isWhole = !legible.isEmpty && Self.width(of: legible.map { lines[$0].box }, within: box) >= covered * box.width
                let claim = isWhole ? claim(legible) : nil
                // Latin letters are what Vision makes of many scripts.
                pieces.append(Piece(box: box, lines: here, claim: claim, isUnread: good.isEmpty && (claim?.script ?? .latin) == .latin))
            }
        }
        for index in lines.indices where !used.contains(index) && !lines[index].isVertical {
            let isDoubtful = !sure[index] || isShared(lines[index]) || trustsNothing
            guard !languages.isEmpty, isDoubtful else { continue }
            let claim = isLegible[index] ? claim([index]) : nil
            pieces.append(
                Piece(
                    box: lines[index].box, lines: [index], claim: claim,
                    isUnread: !sure[index] && (claim?.script ?? .latin) == .latin))
        }
        pieces.sort { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }
    }

    /// The lines to show right away: everything that isn't going to be read again, and what the first
    /// reader was sure of in a script none of the others has.
    mutating func takeSure() -> [TextLine] {
        let waiting = Set(pieces.filter { piece in
            guard let claim = piece.claim, claim.isSure else { return true }
            return ![.latin, .hangul, .kana, .han, .cyrillic, .thai].contains(claim.script)
        }.flatMap(\.lines))
        sent = Set(lines.indices.filter { !waiting.contains($0) })
        return sent.sorted().map { lines[$0] }.filter { !$0.isBlank }
    }

    /// Letters Vision sees in scripts it doesn't know. It never sees Korean or Chinese there with full confidence.
    private static func canBeMistaken(_ line: TextLine) -> Bool {
        [nil, .latin, .cyrillic, .greek].contains(ScriptProfile(line.text).dominant)
    }

    static func isSameRow(_ one: CGRect, _ other: CGRect) -> Bool { one.isInSameRow(as: other) }

    private static func width(of boxes: [CGRect], within area: CGRect) -> CGFloat {
        var end = area.minX, total: CGFloat = 0
        for box in boxes.sorted(by: { $0.minX < $1.minX }) {
            let left = max(end, box.minX), right = min(area.maxX, box.maxX)
            if right > left { total += right - left }
            end = max(end, right)
        }
        return total
    }
}

/// Reads one line with whichever language fits, and learns from line to line which one that is.
actor LineWork {
    struct Reading: Sendable {
        let text: String
        let language: LanguageTag
        let confidence: Double
    }

    enum Outcome: Sendable {
        case read(text: String, language: LanguageTag, confidence: Double)
        /// The same, read in several languages of one script. Which one it is depends on the whole picture.
        case choice([Reading])
        /// Too weak by itself, but probably right if most of the picture is in this language.
        case doubtful(text: String, language: LanguageTag, confidence: Double)
        /// Read, but it isn't in any of the languages. Holds Latin text and numbers, if there were any.
        case other(String?)
        case failed
    }

    private let reader: any LineReading
    private let rules: OCRRouter.Rules
    private let readsArabic: Bool
    /// Languages with the same script are always compared with each other.
    private var groups: [[LanguageTag]]
    private var wins: [[LanguageTag]: Int] = [:]
    private var totals: [LanguageTag: Double] = [:]
    private var strong: [LanguageTag: Int] = [:]
    /// Letters that only Urdu has, and all letters, in what the Urdu data read.
    private var urduLetters = (own: 0, all: 0)

    init(reader: any LineReading, languages: [LanguageTag], rules: OCRRouter.Rules, readsArabic: Bool) {
        self.reader = reader
        self.rules = rules
        self.readsArabic = readsArabic
        var groups: [[LanguageTag]] = []
        for language in languages {
            if let same = groups.firstIndex(where: { $0[0].scripts.first == language.scripts.first }) {
                groups[same].append(language)
            } else {
                groups.append([language])
            }
        }
        self.groups = groups
    }

    /// Of the languages that share a script with this one, the one that fitted all lines so far best.
    func likeliest(_ language: LanguageTag) -> LanguageTag {
        let group = groups.first { $0.contains(language) } ?? [language]
        // The Urdu data is surer of itself, also with Persian. But only Urdu has these letters.
        if let urdu = group.first(where: { $0.languageCode == "ur" }), let persian = group.first(where: { $0.languageCode == "fa" }) {
            return urduLetters.own * 50 >= urduLetters.all ? urdu : persian
        }
        return group.max { totals[$0, default: 0] < totals[$1, default: 0] } ?? language
    }

    /// Enough lines were clearly in this language to believe a weak one.
    func isAtHome(_ language: LanguageTag) -> Bool { strong[language, default: 0] >= rules.strongLines }

    var hasStrongLines: Bool { strong.values.contains { $0 > 0 } }

    func hasStrongLines(_ language: LanguageTag) -> Bool { strong[language, default: 0] > 0 }

    nonisolated func read(_ box: CGRect, in gray: GrayImage, over claim: ReadingPlan.Claim?) async -> Outcome {
        var pictures: [Double: GrayImage] = [:]
        var best: (text: String, language: LanguageTag, confidence: Double)?
        var readings: [Reading] = []
        var weak = best, latin: String?
        var hasAnswer = false
        if let claim, claim.script == .latin, let picture = gray.line(at: box), await reader.confirms(claim.text, on: picture) {
            return .other(nil)
        }
        for group in await groups {
            for language in group {
                guard !Task.isCancelled else { return .failed }
                let height = reader.bestHeight(for: language)
                guard let picture = pictures[height] ?? gray.line(at: box, height: height) else { return .other(nil) }
                pictures[height] = picture
                guard let words = try? await reader.read(picture, as: language) else { continue }
                hasAnswer = true
                let result = Rating(words, language)
                latin = latin ?? result.latinOnly
                guard result.ownLetters >= 2 else { continue }
                guard await accepts(result, as: language, over: claim) else {
                    // Its letters outweigh the Latin ones and the signs.
                    if claim == nil || claim?.isSure == false && claim?.script == .latin, result.isMostlyOwn, result.ownLetters >= rules.lettersOfWeakLines, result.confidence >= weak?.confidence ?? 0 { weak = (result.text, language, result.confidence) }
                    continue
                }
                await note(result, language)
                readings.append(Reading(text: result.text, language: language, confidence: result.confidence))
                if result.confidence > best?.confidence ?? 0 { best = (result.text, language, result.confidence) }
            }
            if let best, best.confidence >= rules.sure { break }
        }
        guard let best else {
            if let weak { return .doubtful(text: weak.text, language: weak.language, confidence: weak.confidence) }
            return hasAnswer ? .other(latin) : .failed
        }
        await won(best.language)
        let choice = readings.filter { $0.language.scripts.first == best.language.scripts.first }
        if choice.count > 1 { return .choice(choice) }
        return .read(text: best.text, language: best.language, confidence: best.confidence)
    }

    private func accepts(_ result: Rating, as language: LanguageTag, over claim: ReadingPlan.Claim?) -> Bool {
        let script = claim?.script
        // Good Arabic, for somebody who reads it too, and no letter that only Persian or Urdu has.
        if readsArabic, script == .arabic, !result.text.contains(where: { "ٹڈڑںےہھپچژگیک".contains($0) }) { return false }
        let isClean = result.isClean && result.ownLetters >= rules.lettersOfCleanWords
        let isEnough = result.confidence >= (isClean ? rules.minimumForCleanWords : rules.minimum)
        // In the language's own script, what Vision was sure of counts for nothing: it read it as another language.
        guard let script, !result.scripts.contains(script), !(script == .thai && result.scripts.contains(.lao)) else { return isEnough }
        guard script == .latin else {
            return result.confidence >= rules.minimumOverVision && result.ownLetters >= 3 && result.ownShare >= 0.25
        }
        // Latin letters that the English reader didn't confirm: another language, or made up.
        func passes(_ rule: (mark: Double, share: Double)) -> Bool { result.confidence >= rule.mark && result.ownShare >= rule.share }
        return isEnough && (rules.overLatin.contains(where: passes) || isAtHome(language) && passes(rules.overLatinAtHome))
    }

    /// The reading in the language that fits the whole picture, unless it is much worse here.
    func pick(_ readings: [Reading]) -> Reading? {
        guard let best = readings.max(by: { $0.confidence < $1.confidence }) else { return nil }
        let wanted = likeliest(best.language)
        return readings.first { $0.language == wanted && $0.confidence >= best.confidence - 20 } ?? best
    }

    private func note(_ result: Rating, _ language: LanguageTag) {
        totals[language, default: 0] += result.confidence
        if result.confidence >= rules.sure { strong[language, default: 0] += 1 }
        guard language.languageCode == "ur" else { return }
        urduLetters.own += result.text.count { "ٹڈڑںے".contains($0) }
        urduLetters.all += result.ownLetters
    }

    private func won(_ language: LanguageTag) {
        guard let index = groups.firstIndex(where: { $0.contains(language) }) else { return }
        wins[groups[index], default: 0] += 1
        groups.sort { wins[$0, default: 0] > wins[$1, default: 0] }
    }

    /// How well a language's reader did.
    struct Rating {
        let text: String
        let scripts: Set<TextScript>
        /// Letters of the language's own script, in words the reader was fairly sure of.
        let ownLetters: Int
        /// The average over the words in the language's own script, long ones counting more.
        let confidence: Double
        /// Only words of the language, and Latin words and numbers.
        let isClean: Bool
        let isMostlyOwn: Bool
        /// The language's part of all letters.
        let ownShare: Double
        /// The text when there is nothing of the language in it.
        let latinOnly: String?

        init(_ words: [ReadWord], _ language: LanguageTag) {
            text = words.map(\.text).joined(separator: " ")
            scripts = language.scripts
            var letters = 0, all = 0, sum = 0.0, isClean = true
            for word in words {
                let profile = ScriptProfile(word.text), own = language.scripts.reduce(0) { $0 + profile.count($1) }
                letters += own
                all += profile.letters
                let isOwn = own == profile.letters && own >= 2 && !word.text.unicodeScalars.contains { $0.isASCII && !".,:;?!\"'()-/".unicodeScalars.contains($0) || $0.properties.numericType != nil }
                if !isOwn, !(LineMerger.isLatinOrNumber(word.text) && word.confidence >= LineMerger.englishMinimum) { isClean = false }
                sum += Double(own * word.confidence)
            }
            ownLetters = letters
            confidence = letters > 0 ? sum / Double(letters) : 0
            self.isClean = isClean
            ownShare = Double(letters) / Double(max(1, all))
            isMostlyOwn = letters * 2 > text.unicodeScalars.count { !$0.properties.isWhitespace && $0.properties.generalCategory != .nonspacingMark && $0.properties.generalCategory != .spacingMark }
            let isClear = !words.isEmpty && words.allSatisfy { LineMerger.isLatinOrNumber($0.text) && $0.confidence >= 70 }
            latinOnly = isClear ? text : nil
        }
    }
}

/// Turns finished pieces into batches, and keeps the first reader's lines that nobody could better.
private struct Delivery {
    private var plan: ReadingPlan
    private var outcomes: [Int: LineWork.Outcome] = [:]
    private var delivered: Set<Int> = []
    private var settled: Set<Int>

    init(plan: ReadingPlan) {
        self.plan = plan
        settled = plan.sent
    }

    var unread: Int {
        plan.pieces.indices.count { index in
            if delivered.contains(index) { return false }
            return plan.pieces[index].isUnread
        }
    }

    mutating func add(_ outcome: LineWork.Outcome, for index: Int) { outcomes[index] = outcome }

    /// Of the lines that were read well.
    private var usualHeight: CGFloat {
        let heights = outcomes.compactMap { index, outcome -> CGFloat? in
            switch outcome {
            case .read, .choice: plan.pieces[index].box.height
            case .doubtful, .other, .failed: nil
            }
        }.sorted()
        return heights.isEmpty ? 0 : heights[heights.count / 2]
    }

    /// A page in a language nobody can read gives a few lines of nonsense that look right.
    private mutating func dropStrays(_ work: LineWork) async {
        var lines: [LanguageTag: [Int]] = [:], clear: [LanguageTag: Int] = [:]
        for (index, outcome) in outcomes {
            switch outcome {
            case .read(_, let language, let confidence):
                lines[language, default: []].append(index)
                if confidence >= 75 { clear[language, default: 0] += 1 }
            case .choice(let readings):
                guard let reading = await work.pick(readings) else { continue }
                lines[reading.language, default: []].append(index)
                if reading.confidence >= 75 { clear[reading.language, default: 0] += 1 }
            case .doubtful, .other, .failed: break
            }
        }
        for (language, indices) in lines where outcomes.count >= 8 {
            // Punjabi in the eyes of the Hindi reader: many lines, nearly all of them guesses. On the drawn
            // screens it was sure of at least a third of real Hindi, and of a fifth of the rest at most.
            let isGuessing = indices.count >= 8 && clear[language, default: 0] * 4 < indices.count
            let hasStrongLines = await work.hasStrongLines(language)
            guard isGuessing || (indices.count * 4 < outcomes.count && !hasStrongLines) else { continue }
            for index in indices where !delivered.contains(index) { outcomes[index] = .other(nil) }
        }
    }

    /// Nil when nothing changes.
    mutating func batch(_ work: LineWork, isLast: Bool) async -> RecognitionBatch? {
        var added: [TextLine] = [], replaced: [CGRect] = []
        // With a part of the lines nobody can tell a stray from the first of many.
        if isLast { await dropStrays(work) }
        var held: Set<Int> = []
        let usualHeight = usualHeight
        for (index, outcome) in outcomes.sorted(by: { $0.key < $1.key }) where !delivered.contains(index) {
            let text: String, language: LanguageTag, confidence: Double
            switch outcome {
            case .read(let a, let b, let c): (text, language, confidence) = (a, b, c)
            case .choice(let readings):
                guard let reading = await work.pick(readings) else { continue }
                (text, language, confidence) = (reading.text, reading.language, reading.confidence)
            case .doubtful(let a, let b, let c):
                // Dock icons are much taller than the lines around them.
                guard await work.isAtHome(b), usualHeight == 0 || (0.4...1.8).contains(plan.pieces[index].box.height / usualHeight)
                else { continue }
                (text, language, confidence) = (a, b, c)
            case .other, .failed: continue
            }
            // Nothing takes a line back once it is shown, so the early ones need company.
            if !isLast, !(await work.isAtHome(language)) {
                held.insert(index)
                continue
            }
            delivered.insert(index)
            let box = plan.pieces[index].box
            replaced.append(box)
            added.append(
                TextLine(text: text, box: box, confidence: Float(confidence / 100), languageHint: await work.likeliest(language)))
        }
        for line in plan.lines.indices where !settled.contains(line) || !replaced.isEmpty {
            let pieces = plan.pieces.indices.filter { plan.pieces[$0].lines.contains(line) }
            guard !pieces.isEmpty, isLast || pieces.allSatisfy({ outcomes[$0] != nil && !held.contains($0) }) else { continue }
            if pieces.contains(where: { delivered.contains($0) }) {
                // The line goes. What it held beside the new text, such as the next column in Latin letters, stays.
                for piece in pieces where !delivered.contains(piece) {
                    let box = plan.pieces[piece].box, text: String
                    if case .other(let latin?) = outcomes[piece] { text = latin } else { text = plan.lines[line].words(within: box) }
                    guard !text.isEmpty else { continue }
                    delivered.insert(piece)
                    // Also what is shown there already, which would be there twice.
                    replaced.append(box)
                    added.append(TextLine(text: text, box: box, confidence: 0.7))
                }
                settled.insert(line)
            } else if settled.insert(line).inserted, !plan.lines[line].isBlank {
                added.append(plan.lines[line])
            }
        }
        guard !added.isEmpty else { return nil }
        return RecognitionBatch(added: added, replacedBoxes: replaced)
    }
}
