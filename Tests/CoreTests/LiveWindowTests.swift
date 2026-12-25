import Foundation
import Testing

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport

/// Windows that open, close, move and change under a live area, in every order a seed comes up with.
@Suite("Live mode, any order of windows")
struct LiveWindowTests {
    private struct Window {
        let id: UInt32
        let app: String
        var frame: CGRect
        let shade: UInt8
        /// macOS lists it, but nothing of it can be seen.
        let isGhost: Bool
        /// Each at its place in the window.
        var texts: [ClipText]

        var area: AppArea { AppArea(frame: frame, app: app, id: id) }
    }

    /// The front one first.
    private struct Desktop {
        var windows: [Window] = []

        func top(at box: CGRect) -> Window? { windows.first { !$0.isGhost && $0.frame.overlaps(box) } }

        /// Text that nothing covers, with its window.
        func seen(in size: CGSize) -> [(window: Window, text: ClipText)] {
            windows.filter { !$0.isGhost }.flatMap { window in
                window.texts.compactMap { text -> (Window, ClipText)? in
                    let box = text.box.offsetBy(dx: window.frame.minX, dy: window.frame.minY)
                    guard CGRect(origin: .zero, size: size).contains(box), window.frame.contains(box), top(at: box)?.id == window.id else { return nil }
                    return (window, ClipText(id: text.id, text: text.text, box: box))
                }
            }
        }

        func shade(_ x: Int, _ y: Int) -> UInt8 {
            windows.first { !$0.isGhost && $0.frame.contains(CGPoint(x: x * 8 + 4, y: y * 8 + 4)) }?.shade ?? 10
        }
    }

    /// Text as it was in one window at one place. As long as that window is there, it may still be shown.
    private struct Known: Hashable {
        let window: UInt32
        let text: String
        let x: Int
        let y: Int

        init(_ window: UInt32, _ text: String, _ box: CGRect) { (self.window, self.text, x, y) = (window, text, Int(box.minX), Int(box.minY)) }
    }

    /// Lets each reading go on when the test says so.
    private actor Gate: TextRecognizing {
        private var isFree = false
        func open() { isFree = true }
        func close() { isFree = false }
        private func pass() async { while !isFree { try? await Task.sleep(for: .microseconds(200)) } }

        nonisolated func supportedLanguages() async -> [LanguageTag] { await ClipReader().supportedLanguages() }
        nonisolated func recognize(_ image: CapturedImage, hint: [LanguageTag]) -> AsyncThrowingStream<RecognitionBatch, any Error> {
            AsyncThrowingStream { output in
                Task {
                    await pass()
                    for try await batch in ClipReader().recognize(image, hint: hint) { output.yield(batch) }
                    output.finish()
                }
            }
        }
    }

    private struct SlowWords: WordChecking {
        func isWord(_ word: String, language: LanguageTag?) async -> Bool {
            try? await Task.sleep(for: .microseconds(500))
            return false
        }
    }

    private final class Working: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isOn: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    /// `LIVE_SEEDS=100 LIVE_FIRST=500` plays others.
    private static let seeds: Range<UInt64> = {
        let count = ProcessInfo.processInfo.environment["LIVE_SEEDS"].flatMap(UInt64.init) ?? 12
        let first = ProcessInfo.processInfo.environment["LIVE_FIRST"].flatMap(UInt64.init) ?? 0
        return first..<(first + count)
    }()

    @Test("129. whatever windows do, no translation lies over another window, and in the end all that is there is translated")
    func anyOrder() async throws {
        for seed in Self.seeds {
            let problems = await Self.play(seed)
            #expect(problems.isEmpty, "seed \(seed): \(problems.prefix(3))")
        }
    }

    private static func play(_ seed: UInt64) async -> [String] {
        var numbers = SeededNumbers(seed: seed), problems: [String] = []
        let size = CGSize(width: 480, height: 240), hasBank = seed % 3 == 0, hasGhosts = seed % 3 == 1, isSlow = seed % 2 == 0
        let gate = Gate(), engine = FakeEngine { job, output in
            for segment in job.segments {
                // It doesn't care whether anybody still waits.
                await Task.detached { try? await Task.sleep(for: .microseconds(300)) }.value
                output.yield(TranslatedBlock(id: segment.id, text: "[ko] \(segment.text)"))
            }
        }
        let session = LiveSession(
            recognizer: gate, grouper: BlockGrouper(words: SlowWords()),
            resolver: LanguageResolver(detector: FakeDetector(answers: [("e", "en", 0.95), ("a", "en", 0.95)])),
            router: EngineRouter(order: [engine]), cache: TranslationCache(),
            preferences: LanguagePreferences(target: tag("ko"), appRules: [AppRule(app: "bank", isNeverTranslated: true)]))
        var layout = LiveLayout(measurer: FakeMeasurer()), desktop = Desktop(), known: Set<Known> = [], nextID = 1, now = Duration.zero
        let isWorking = Working()
        if !isSlow { await gate.open() }

        func number(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &numbers) }
        func words(_ app: String) -> [ClipText] {
            let nouns = ["bread", "letter", "garden", "bridge", "ticket", "teacher", "window", "river"], verbs = ["carried", "painted", "forgot", "wanted", "repaired"]
            return (0..<number(1...3)).flatMap { row -> [ClipText] in
                nextID += 1
                let name = app == "bank" ? "Secret" : "Some"
                func line(_ words: String, _ y: Int) -> ClipText {
                    ClipText(id: nextID, text: words, box: CGRect(x: 16, y: y, width: words.count * 8, height: 16))
                }
                let first = "\(name) \(nouns[number(0...7)]) \(verbs[number(0...4)]) a \(nouns[number(0...7)])", top = 12 + row * 72
                // Now and then a sentence of two lines, with a word cut in two.
                return number(0...3) == 0 ? [line(first + " and re-", top), line("membered the \(nouns[number(0...7)])", top + 20)] : [line(first, top)]
            }
        }
        func newWindow() -> Window {
            nextID += 1
            let isGhost = hasGhosts && number(0...2) == 0
            let app = isGhost ? "ghost" : hasBank && number(0...2) == 0 ? "bank" : ["film", "notes"][number(0...1)]
            let isWhole = number(0...2) == 0
            let frame = isWhole ? CGRect(x: 0, y: 0, width: 480, height: 240)
                : CGRect(x: number(-5...25) * 8, y: number(-5...20) * 8, width: number(20...60) * 8, height: number(6...30) * 8)
            return Window(id: UInt32(nextID), app: app, frame: frame, shade: UInt8(number(2...12) * 8), isGhost: isGhost, texts: isGhost ? [] : words(app))
        }
        func change() {
            let count = desktop.windows.count
            guard count > 0, number(0...4) > 0 || count > 5 else { return desktop.windows.insert(newWindow(), at: 0) }
            let index = number(0...(count - 1))
            switch number(0...5) {
            case 0: desktop.windows.remove(at: index)
            case 1: desktop.windows.insert(desktop.windows.remove(at: index), at: 0)
            case 2: desktop.windows[index].frame = desktop.windows[index].frame.offsetBy(dx: CGFloat(number(-4...4) * 8), dy: CGFloat(number(-4...4) * 8))
            case 3: desktop.windows[index].frame.size.width += CGFloat(number(-3...3) * 8)
            case 4: if !desktop.windows[index].isGhost { desktop.windows[index].texts = words(desktop.windows[index].app) }
            default: desktop.windows.append(desktop.windows.remove(at: 0))
            }
        }
        func work() async {
            guard !isWorking.isOn, let due = await session.due, due <= now else { return }
            isWorking.isOn = true
            let time = now
            let task = Task {
                await session.work(at: time)
                isWorking.isOn = false
            }
            if !isSlow { await task.value }
        }
        /// `picture` can be a moment older than the list of windows.
        func show(_ picture: Desktop, _ list: Desktop, _ name: String) async {
            let seen = picture.seen(in: size), before = await session.snapshot.blocks
            for (window, text) in seen { known.insert(Known(window.id, text.text, text.box)) }
            func isSeen(_ block: TextBlock) -> Bool { block.lines.allSatisfy { line in seen.contains { $0.text.box == line.box && $0.text.text == line.text } } }
            let wasWorking = isWorking.isOn
            await session.receive(LiveStage.frame(seen.map(\.text), size, windows: list.windows.map(\.area), shade: picture.shade), at: now)
            let snapshot = await session.snapshot
            for block in snapshot.blocks {
                for line in block.block.lines {
                    let window = picture.top(at: line.box)
                    // The next window can say the same in the same place, and more after it.
                    let isThere = seen.contains { $0.text.box.origin == line.box.origin && $0.text.text.hasPrefix(line.text) }
                    if !isThere, window.map({ known.contains(Known($0.id, line.text, line.box)) }) != true {
                        problems.append("\(name): \(line.text) at \(line.box) is over \(window?.app ?? "nothing")")
                    }
                }
            }
            // Nor does anything blink that can still be seen.
            if !hasBank, !wasWorking {
                for block in before where block.translation != nil && isSeen(block.block) && !snapshot.blocks.contains(where: { $0.id == block.id && $0.translation != nil }) {
                    problems.append("\(name): \(block.block.text) blinks")
                }
            }
            _ = layout.update(snapshot, canvas: CGRect(x: 0, y: 0, width: 1000, height: 800))
        }

        for round in 0..<6 {
            for step in 0..<number(4...16) {
                now += .milliseconds(250)
                let before = desktop
                if number(0...2) > 0 { for _ in 0..<number(1...2) { change() } }
                await show(number(0...3) == 0 ? before : desktop, desktop, "round \(round), frame \(step)")
                await work()
                if isSlow {
                    if number(0...2) == 0 { await gate.open() } else if number(0...1) == 0 { await gate.close() }
                    if number(0...2) == 0 { try? await Task.sleep(for: .microseconds(number(100...2000))) }
                }
            }
            // Nothing moves any more.
            await gate.open()
            for step in 0..<14 {
                now += .milliseconds(250)
                await show(desktop, desktop, "round \(round), quiet \(step)")
                await work()
                while isWorking.isOn { try? await Task.sleep(for: .microseconds(100)) }
                await session.settleTranslations()
            }
            let blocks = await session.snapshot.blocks
            func names(_ lines: [(String, CGRect)]) -> [String] { lines.map { "\($0.0) at \(Int($0.1.minX)), \(Int($0.1.minY))" }.sorted() }
            // A line that ends where a window in front begins looks cut off, so its text stays as it is (test 137).
            let areas = desktop.windows.map(\.area)
            let cut = Set(blocks.filter { AppArea.cuts($0.block, in: areas) }.flatMap(\.block.lines).map(\.text))
            let there = names(desktop.seen(in: size).filter { $0.window.app != "bank" && !cut.contains($0.text.text) }.map { ($0.text.text, $0.text.box) })
            let shown = names(blocks.filter { $0.translation != nil }.flatMap(\.block.lines).map { ($0.text, $0.box) })
            if there != shown { problems.append("round \(round): there is \(there), shown is \(shown), blocks \(blocks.map { ($0.block.text, $0.status) }), windows \(desktop.windows.map { ($0.id, $0.app, $0.frame) })") }
            if let due = await session.due { problems.append("round \(round): still due at \(due), now \(now)") }
            _ = layout.update(await session.snapshot, canvas: CGRect(x: 0, y: 0, width: 1000, height: 800))
            if Set(layout.plan.map(\.id)) != Set(blocks.filter { $0.translation != nil }.map(\.id)) { problems.append("round \(round): \(blocks.count) blocks, \(layout.plan.count) drawn") }
            if isSlow { await gate.close() }
        }
        let sent = await engine.jobs.flatMap(\.segments).map(\.text)
        problems += sent.filter { $0.contains("Secret") }.map { "sent: \($0)" }
        return problems
    }

    @Test("146. a frame waits for its turn, but not when another window came into the area")
    func pace() {
        let area = CGRect(x: 0, y: 0, width: 400, height: 300)
        func window(_ id: UInt32, x: CGFloat = 0, isSystem: Bool = false) -> AppArea {
            AppArea(frame: CGRect(x: x, y: 0, width: 400, height: 300), app: "app.\(id)", isSystem: isSystem, id: id)
        }
        var pace = FramePace(maxFPS: 4, area: area)
        #expect(pace.wait(at: .zero, windows: [window(1)]) == .zero)
        #expect(pace.wait(at: .milliseconds(70), windows: [window(1)]) == .milliseconds(180))
        // Beside the area, and what macOS draws itself.
        #expect(pace.wait(at: .milliseconds(100), windows: [window(9, isSystem: true), window(2, x: 500), window(1)]) == .milliseconds(150))
        #expect(pace.wait(at: .milliseconds(140), windows: [window(2), window(1)]) == .zero)
        #expect(pace.wait(at: .milliseconds(200), windows: [window(2, x: 30), window(1)]) == .zero, "dragged")
        // The picture can be behind the list, and windows fade.
        #expect(pace.wait(at: .milliseconds(270), windows: [window(2, x: 30), window(1)]) == .zero)
        #expect(pace.wait(at: .milliseconds(1190), windows: [window(2, x: 30), window(1)]) == .zero)
        #expect(pace.wait(at: .milliseconds(1240), windows: [window(2, x: 30), window(1)]) == .milliseconds(200))
        #expect(pace.wait(at: .milliseconds(1440), windows: [window(2, x: 30), window(1)]) == .zero)
    }
}
