import AppKit
@testable import OverglossCore
import OverglossTestSupport
import Testing

@testable import OverglossApp
@testable import OverglossMac

/// Another program's window with subtitles, which we tell what to show.
@MainActor
final class Subtitles {
    let area: CGRect
    private let program = Process()
    private let input = Pipe(), output = Pipe()
    private var received = ""

    /// `area` is in points from the top left of the main display.
    init(_ area: CGRect) throws {
        self.area = area
        // Next to the test bundle.
        program.executableURL = Bundle(for: Subtitles.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("SubtitlePlayer")
        program.arguments = [area.minX, area.minY, area.width, area.height].map { "\($0)" }
        program.standardInput = input
        program.standardOutput = output
        try program.run()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let text = String(decoding: handle.availableData, as: UTF8.self)
            Task { @MainActor in self?.received += text }
        }
    }

    var isReady: Bool { received.contains("READY") }
    var clicks: Int { received.components(separatedBy: "CLICK").count - 1 }

    func send(_ command: String) { try? input.fileHandleForWriting.write(contentsOf: Data("\(command)\n".utf8)) }
    func show(_ lines: String...) { send("SHOW \(lines.joined(separator: "|"))") }

    func close() {
        output.fileHandleForReading.readabilityHandler = nil
        try? input.fileHandleForWriting.close()
        if program.isRunning { program.terminate() }
    }
}

/// The processor time this process used, in seconds.
private func processorTime() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
}

/// What ScreenCaptureKit sent.
private final class FrameCount: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [LiveCapture.Report] = []
    func add(_ report: LiveCapture.Report) { lock.withLock { reports.append(report) } }
    /// Since the last time somebody asked.
    func take() -> String {
        let taken = lock.withLock { () -> [LiveCapture.Report] in
            defer { reports = [] }
            return reports
        }
        let real = taken.filter(\.hasPicture), looked = real.filter { !$0.isSame }.count
        let dirty = real.isEmpty ? 0 : real.map(\.dirty).reduce(0, +) / Double(real.count)
        return "\(taken.count) frames, \(real.count) with a picture, \(real.count { $0.dirty > 0 }) redrawn "
            + "(\(Int((dirty * 100).rounded()))% on average), \(looked) passed on, last \((real.last?.redrawn.prefix(4)).map { "\($0)" } ?? "none")"
    }
}

/// Frames we draw ourselves, four a second, in the window of an app called `app`. Counts who is listening.
private final class MadeUpFrames: FrameStreaming, @unchecked Sendable {
    static let app = "com.example.film"
    private let scale: CGFloat
    private let lock = NSLock()
    private var words = ""
    private var outputs: [UUID: AsyncThrowingStream<LiveFrame, any Error>.Continuation] = [:]

    init(scale: CGFloat) { self.scale = scale }

    var text: String {
        get { lock.withLock { words } }
        set { lock.withLock { words = newValue } }
    }
    var open: Int { lock.withLock { outputs.count } }

    func fail(_ error: any Error) {
        for output in lock.withLock({ Array(outputs.values) }) { output.finish(throwing: error) }
    }

    func frames(of region: DisplayRegion, maxFPS: Int) -> AsyncThrowingStream<LiveFrame, any Error> {
        let (stream, output) = AsyncThrowingStream.makeStream(of: LiveFrame.self), id = UUID()
        lock.withLock { outputs[id] = output }
        let drawing = Task { [self] in
            while !Task.isCancelled {
                if let frame = frame(region) { output.yield(frame) }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        output.onTermination = { [self] _ in
            drawing.cancel()
            lock.withLock { outputs[id] = nil }
        }
        return stream
    }

    private func frame(_ region: DisplayRegion) -> LiveFrame? {
        let width = Int(region.pixels.width), height = Int(region.pixels.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 0.08, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: text,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 24 * scale),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
                ]))
        context.textPosition = CGPoint(x: (CGFloat(width) - CTLineGetTypographicBounds(line, nil, nil, nil)) / 2, y: CGFloat(height) * 0.4)
        CTLineDraw(line, context)
        guard let image = context.makeImage(), let start = context.data,
            let luma = LumaPlane(
                bgra: UnsafeRawBufferPointer(start: start, count: width * 4 * height), width: width, height: height, bytesPerRow: width * 4)
        else { return nil }
        let placement = ImagePlacement(display: region.display, origin: region.pixels.origin)
        let window = AppArea(frame: CGRect(x: 0, y: 0, width: width, height: height), app: Self.app)
        return LiveFrame(luma: luma) { CapturedImage(source: CGImagePixels(image), placement: placement, windows: [window]) }
    }
}

@MainActor
extension WindowTests.ScreenTests {
    private nonisolated static let subtitles = [
        "오늘은 어디로 갈까요": "Where shall we go today?", "저는 바다를 보고 싶어요": "I want to see the ocean.",
        "기차는 벌써 떠났어요": "The train has already left.", "그럼 버스를 타고 갑시다": "Then let us take the bus.",
        "창문을 조금 열어 주세요": "Please open the window a little.", "밖에 비가 오고 있어요": "It is raining outside.",
        "우산을 가져왔어야 했는데": "I should have brought an umbrella.", "걱정하지 마세요 곧 그칠 거예요": "Do not worry, it will stop soon.",
        "저기 작은 식당이 보여요": "I can see a small restaurant.", "따뜻한 국수를 먹고 싶네요": "I would like some warm noodles.",
        "3번 자리에 앉으세요": "Please sit at table number three.", "4번 자리에 앉으세요": "Please sit at table number four.",
    ]
    private static let order = [
        "오늘은 어디로 갈까요", "저는 바다를 보고 싶어요", "기차는 벌써 떠났어요", "그럼 버스를 타고 갑시다", "창문을 조금 열어 주세요", "밖에 비가 오고 있어요",
        "우산을 가져왔어야 했는데", "걱정하지 마세요 곧 그칠 거예요", "저기 작은 식당이 보여요", "따뜻한 국수를 먹고 싶네요", "3번 자리에 앉으세요", "4번 자리에 앉으세요",
    ]

    @Test("live mode over another program's subtitles: each one is drawn once, clicks go through, and it can pause and stop")
    func liveArea() async throws {
        TestApp.run()
        let backdrop = try makeBackdrop()
        defer { backdrop.close() }
        let screen = try #require(NSScreen.screens.first), id = try #require(screen.displayNumber)
        let film = try Subtitles(CGRect(x: 160, y: 140, width: 680, height: 260))
        defer { film.close() }
        #expect(await wait(20) { film.isReady })

        let answers = Self.subtitles, engine = FakeEngine { job, output in
            for segment in job.segments {
                // Two lines of a subtitle are one block.
                let found = answers.filter { segment.text.contains($0.key) }.map(\.value).sorted()
                output.yield(TranslatedBlock(id: segment.id, text: found.isEmpty ? "?? \(segment.text)" : found.joined(separator: " ")))
            }
        }
        let model = try await makeModel(engine), windows = AppWindows(model: model), frames = FrameCount()
        let translation = TranslationController(model: model, windows: windows)
        let live = LiveController(
            model: model, windows: windows, translation: translation, capture: LiveCapture { frames.add($0) })
        let menu = StatusMenu(
            model: model, live: live,
            actions: StatusMenu.Actions(
                perform: { _ in }, hasLastArea: { false }, pickContent: {}, openSettings: {}, openSetup: {}, reportProblem: {}))
        func titles() -> [String] {
            let items = NSMenu()
            menu.menuNeedsUpdate(items)
            return items.items.map(\.title).filter { $0.contains("Live") }
        }
        defer {
            live.stop()
            overlayPanels.forEach { $0.onCancel() }
        }
        #expect(titles() == ["Live Area…"])
        // Every entry that has a shortcut shows it, and there is no last area yet.
        let shown = NSMenu()
        menu.menuNeedsUpdate(shown)
        #expect(shown.items.filter { !$0.keyEquivalent.isEmpty }.map(\.title) == [
            "Translate Area", "Translate Last Area Again", "Translate Display", "Translate Window", "Live Area…", "Settings…", "Quit Overgloss",
        ])
        shown.update()
        #expect(shown.items.first { $0.title == "Translate Last Area Again" }?.isEnabled == false)
        // Its shortcut without a live area does nothing.
        live.stopByUser()
        #expect(!live.isRunning)

        // From the menu, with a real drag. The upper part of the picture stays out.
        let area = CGRect(x: 170, y: 290, width: 660, height: 100), around = film.area.insetBy(dx: -40, dy: -70)
        film.show(Self.order[0])
        if CGPreflightPostEventAccess() {
            live.toggle()
            let isSelecting = await wait(20) { self.overlayPanels.contains { $0.contentView is AreaSelectionView } }
            try #require(isSelecting)
            #expect(await wait { self.ownWindows().contains { $0.level == 100 } })
            await pump(0.7)
            mouse(.mouseMoved, area.origin)
            mouse(.leftMouseDown, area.origin)
            await pump(0.2)
            mouse(.leftMouseDragged, CGPoint(x: area.midX, y: area.midY))
            await pump(0.2)
            mouse(.leftMouseDragged, CGPoint(x: area.maxX, y: area.maxY))
            await pump(0.2)
            mouse(.leftMouseUp, CGPoint(x: area.maxX, y: area.maxY))
        } else {
            let geometry = DisplayGeometry(id: id, frame: screen.frame, scale: screen.backingScaleFactor), scale = geometry.scale
            live.follow(
                DisplayRegion(
                    display: geometry,
                    pixels: CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)))
        }
        #expect(await wait(10) { live.isRunning })
        let canvas = try #require(live.canvas)
        var drawn: [String] = []
        canvas.onChange = { if case .draw(let block) = $0 { drawn.append(block.fullText) } }
        #expect(await wait(20) { canvas.plan.count == 1 })
        #expect(titles() == ["Pause Live Area", "Stop Live Area"])
        #expect(live.badge.problem == nil)
        await pump(0.5)
        #expect(live.badge.title == "Live: Korean to English")
        try photograph(around, "live-area-first")
        #expect(NSApp.keyWindow == nil, "live mode took the keyboard")

        // Changing subtitles, first over a picture that stands still, then over one that moves.
        var waits: [Double] = [], problems: [String] = [], leftovers = 0
        for isMoving in [false, true] {
            film.send("MOVE \(isMoving ? 1 : 0)")
            _ = frames.take()
            let cpu = processorTime(), start = Date(), before = await live.work
            for round in 0..<(isMoving ? 2 : 1) {
                for index in Self.order.indices {
                    let line = Self.order[index], second = Self.order[(index + 5) % Self.order.count]
                    // Every fifth has two lines, and every third comes after a gap.
                    let lines = index % 5 == 4 ? [line, second] : [line]
                    if index % 3 == 2 {
                        film.send("HIDE")
                        await pump(1)
                    }
                    drawn = []
                    let shown = Date()
                    film.send("SHOW \(lines.joined(separator: "|"))")
                    let expected = lines.compactMap { answers[$0] }
                    let isThere = await wait(8) { expected.allSatisfy { text in canvas.plan.contains { $0.fullText.contains(text) } } }
                    if isThere { waits.append(Date().timeIntervalSince(shown)) }
                    let name = "\(isMoving ? "moving" : "still") \(round).\(index)"
                    if !isThere { problems.append("\(name): not shown, \(canvas.plan.map(\.fullText))") }
                    if isMoving, round == 0, index == 4 || index == 10 { try photograph(around, "live-area-moving-\(index)") }
                    await pump(1.5)
                    print("LIVEMODE \(name): \(drawn), after \(isThere ? waits.last ?? 0 : -1) s")
                    if Set(drawn).count < drawn.count { problems.append("\(name): drawn again, \(drawn)") }
                    // Parts of the subtitle before, misread while it faded out. One with two lines can come back as two blocks.
                    if drawn.contains(where: { text in !expected.contains { text.contains($0) } }) { leftovers += 1 }
                    let middle = area.midX
                    for block in canvas.plan where block.alignment != .center || abs(block.frame.midX - middle) > 8 {
                        problems.append("\(name): not in the middle, \(block.alignment) at \(block.frame)")
                    }
                    if index == 4 && !isMoving { try photograph(around, "live-area-two-lines") }
                }
            }
            let time = Date().timeIntervalSince(start), work = await live.work
            let used = Int((processorTime() - cpu) / time * 100), readings = work.readings - before.readings
            let spent: Double = (work.reading - before.reading) / Duration.milliseconds(1)
            let each = Int(spent / Double(max(1, readings))), translations = work.translations - before.translations
            print("LIVEMODE changing, \(isMoving ? "moving" : "still") picture: \(Int(time)) s, processor \(used)% (debug build)")
            print("LIVEMODE   \(frames.take()), \(readings) readings of \(each) ms, \(translations) translations")
        }
        waits.sort()
        print("LIVEMODE wait: \(waits.map { String(format: "%.2f", $0) })")
        #expect(problems.isEmpty, "\(problems)")
        print("LIVEMODE \(leftovers) of \(waits.count) subtitles began with a leftover of the one before")
        #expect(leftovers <= 1)
        #expect(waits.count > 30)
        let sent = await engine.jobs.flatMap(\.segments).map(\.text)
        #expect(!sent.contains { text in answers.values.contains { text.contains($0.prefix(12)) } }, "our own overlay was translated")
        #expect(await live.work.echoes == 0)

        // A click on a translation reaches the program below it.
        let ocean = try #require(answers[Self.order[1]])
        film.send("MOVE 0")
        film.show(Self.order[1])
        #expect(await wait(8) { canvas.plan.map(\.fullText) == [ocean] })
        await pump(2)
        let shownAt = try #require(canvas.plan.first).frame
        if CGPreflightPostEventAccess() {
            let clicks = film.clicks
            mouse(.mouseMoved, CGPoint(x: shownAt.midX, y: shownAt.midY))
            mouse(.leftMouseDown, CGPoint(x: shownAt.midX, y: shownAt.midY))
            mouse(.leftMouseUp, CGPoint(x: shownAt.midX, y: shownAt.midY))
            #expect(await wait(3) { film.clicks == clicks + 1 }, "the overlay kept a click")
        }

        // Another program's window comes over the area, in the same place. The old translation has to go, and comes
        // back from memory when the window closes.
        let over = try Subtitles(film.area)
        defer { over.close() }
        #expect(await wait(20) { over.isReady })
        #expect(await wait(8) { canvas.plan.isEmpty }, "still shown over another window: \(canvas.plan.map(\.fullText))")
        for (index, line) in [Self.order[3], Self.order[6]].enumerated() {
            let text = try #require(answers[line])
            over.show(line)
            #expect(await wait(8) { canvas.plan.map(\.fullText) == [text] }, "\(canvas.plan.map(\.fullText))")
            if index == 0 { try photograph(around, "live-area-other-window") }
        }
        // Long enough for a second look to end.
        await pump(2.5)
        let asked = await engine.jobs.count, readingsBefore = await live.work.readings, closed = Date()
        over.close()
        #expect(await wait(8) { !canvas.plan.contains { $0.fullText != ocean } })
        let seconds = Date().timeIntervalSince(closed), readings = await live.work.readings - readingsBefore
        print("LIVEMODE the other window's translation was gone after \(seconds) s and \(readings) readings")
        #expect(readings == 0, "it has to go before anything is read")
        #expect(await wait(8) { canvas.plan.map(\.fullText) == [ocean] })
        #expect(await engine.jobs.count == asked, "it was translated before")
        await pump(2)

        // Nothing changes: this has to cost next to nothing.
        _ = frames.take()
        drawn = []
        let atRest = await live.work
        let idle = await share(of: 20)
        print("LIVEMODE nothing changes: processor \(idle)%, \(frames.take())")
        #expect(await live.work == atRest)
        #expect(drawn.isEmpty)
        #expect(idle < 3, "the target of phase 5")

        // The badge pauses. Another program's window has its place in the capture, so nothing of it stays in memory.
        let badge = try #require(live.badgeView), panel = try #require(badge.window)
        let top = screen.frame.height - panel.frame.maxY, jobs = await engine.jobs.count
        let button = CGPoint(x: panel.frame.maxX - 40, y: top + panel.frame.height / 2)
        if CGPreflightPostEventAccess() {
            mouse(.mouseMoved, button)
            mouse(.leftMouseDown, button)
            mouse(.leftMouseUp, button)
            #expect(await wait(3) { live.isPaused }, "the pause button at \(button) of \(panel.frame)")
        }
        if !live.isPaused { live.toggle() }
        #expect(await wait(5) { canvas.plan.isEmpty })
        #expect(titles() == ["Resume Live Area", "Stop Live Area"])
        await pump(0.5)
        try photograph(around, "live-area-paused")
        _ = frames.take()
        print("LIVEMODE paused: processor \(await share(of: 10))%, \(frames.take())")
        live.toggle()
        #expect(await wait(10) { canvas.plan.map(\.fullText) == [ocean] })
        #expect(await engine.jobs.count == jobs, "it was translated before")

        // The screen locks while the display sleeps: only when both are over does it go on. The user's own pause stays.
        live.pause(.displayAsleep)
        live.pause(.screenLocked)
        live.resume(.displayAsleep)
        #expect(live.isPaused)
        live.resume(.screenLocked)
        #expect(!live.isPaused)
        #expect(await wait(10) { canvas.plan.count == 1 })
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(live.isPaused)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        #expect(!live.isPaused)

        // Other languages and rules count at once.
        #expect(await wait(10) { canvas.plan.count == 1 })
        model.settings.target = LanguageTag(bcp47: "fr")
        #expect(await wait(10) { live.badge.title == "Live: Korean to French" })

        live.stopByUser()
        #expect(!live.isRunning && titles() == ["Live Area…"])
        #expect(!NSApp.windows.contains { $0 is LivePanel && $0.isVisible })
        await pump(1)
        _ = frames.take()
        print("LIVEMODE stopped: processor \(await share(of: 10))%")
        #expect(frames.take().hasPrefix("0 frames"))
    }

    /// The processor time this process uses while we wait, in percent of one core.
    private func share(of seconds: Double) async -> Double {
        let cpu = processorTime(), start = Date()
        await pump(seconds)
        return ((processorTime() - cpu) / Date().timeIntervalSince(start) * 10_000).rounded() / 100
    }

    @Test("live mode by its states: nothing stays open or appears late, whatever the order")
    func liveStates() async throws {
        TestApp.run()
        let backdrop = try makeBackdrop()
        defer { backdrop.close() }
        let screen = try #require(NSScreen.screens.first), id = try #require(screen.displayNumber), scale = screen.backingScaleFactor
        // Slow, and it doesn't care when somebody stops waiting.
        let engine = FakeEngine { job, output in
            await Task.detached { try? await Task.sleep(for: .seconds(1)) }.value
            for segment in job.segments { output.yield(TranslatedBlock(id: segment.id, text: "Answer to \(segment.text)")) }
        }
        // 93: with the history on, a live area still leaves no trace in it.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("overgloss-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try await makeModel(engine, historyFolder: folder), windows = AppWindows(model: model), film = MadeUpFrames(scale: scale)
        let translation = TranslationController(model: model, windows: windows)
        let live = LiveController(model: model, windows: windows, translation: translation, capture: film)
        defer {
            live.stop()
            translation.end()
        }
        let region = DisplayRegion(
            display: DisplayGeometry(id: id, frame: screen.frame, scale: scale),
            pixels: CGRect(x: 200 * scale, y: 200 * scale, width: 500 * scale, height: 90 * scale))
        func plan() -> [PlannedBlock] { live.canvas?.plan ?? [] }
        func jobs() async -> Int { await engine.jobs.count }
        func waitForJob(after count: Int) async -> Bool {
            for _ in 0..<200 {
                if await jobs() > count { return true }
                await pump(0.05)
            }
            return false
        }

        // Started three times in a row: one capture, one border, one badge.
        film.text = "오늘은 어디로 갈까요"
        for _ in 0..<3 { live.follow(region) }
        #expect(live.badge.title == "Live: waiting for text")
        #expect(await wait(10) { live.badge.title == "Live: translating…" })
        #expect(await wait(10) { plan().count == 1 })
        #expect(film.open == 1)
        #expect(NSApp.windows.count { $0 is LivePanel && $0.isVisible } == 2)

        // Paused while the engine works: its answer must not appear.
        var before = await jobs()
        film.text = "저는 바다를 보고 싶어요"
        #expect(await waitForJob(after: before))
        live.togglePause()
        #expect(await wait(3) { plan().isEmpty && film.open == 0 })
        await pump(1.5)
        #expect(plan().isEmpty && live.badge.title == "Live area paused")

        // Many clicks end where they should, with one capture.
        for _ in 0..<5 { live.togglePause() }
        #expect(!live.isPaused)
        #expect(await wait(10) { plan().count == 1 && film.open == 1 })

        // The capture fails, and the button starts it again.
        film.fail(OverglossError.captureFailed)
        #expect(await wait(3) { live.isPaused && live.badge.problem == .captureFailed })
        #expect(await wait(3) { plan().isEmpty })
        live.togglePause()
        #expect(await wait(10) { plan().count == 1 && live.badge.problem == nil })
        film.fail(OverglossError.permissionMissing)
        #expect(await wait(3) { live.badge.problem == .permissionMissing })
        live.togglePause()
        #expect(await wait(10) { plan().count == 1 })

        // A one-shot translation meanwhile: the area goes on.
        translation.translateArea()
        await pump(1)
        #expect(live.isRunning && film.open == 1 && plan().count == 1)
        translation.end()

        // From now on the app in the area is never to be translated.
        before = await jobs()
        model.settings.appRules = [AppRule(app: MadeUpFrames.app, isNeverTranslated: true)]
        #expect(await wait(5) { plan().isEmpty && live.badge.problem == .appExcluded })
        film.text = "기차는 벌써 떠났어요"
        await pump(2.5)
        #expect(await jobs() == before)
        #expect(plan().isEmpty)
        model.settings.appRules = []
        #expect(await wait(10) { plan().count == 1 })

        // 92: an entry of the glossary counts at once, when it is added and when it is gone. The history stays empty.
        model.settings.history.isOn = true
        let translated = try #require(plan().first?.fullText)
        // As it was read, whatever that is.
        let original = translated.replacingOccurrences(of: "Answer to ", with: "")
        model.settings.glossary = Glossary([GlossaryEntry(term: original, translation: "Too late for the train")])
        #expect(await wait(10) { plan().map(\.fullText) == ["Too late for the train"] })
        model.settings.glossary = Glossary()
        #expect(await wait(10) { plan().map(\.fullText) == [translated] })
        await model.history.settle()
        #expect(!model.history.hasEntries && !FileManager.default.fileExists(atPath: folder.path))

        // Stopped while the engine works.
        before = await jobs()
        film.text = "그럼 버스를 타고 갑시다"
        #expect(await waitForJob(after: before))
        live.stop()
        #expect(!live.isRunning && live.canvas == nil)
        #expect(await wait(3) { film.open == 0 })

        // "Forget Now" stops it and empties the memory of translations, so the same text is translated anew.
        live.follow(region)
        #expect(await wait(10) { plan().count == 1 })
        before = await jobs()
        model.clearEverything()
        #expect(await wait(3) { !live.isRunning && film.open == 0 })
        await pump(0.5)
        live.follow(region)
        #expect(await waitForJob(after: before))
        await model.history.settle()
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        // "Stop sharing" in the menu bar ends it.
        live.follow(region)
        #expect(await wait(10) { film.open == 1 })
        film.fail(OverglossError.cancelled)
        #expect(await wait(3) { !live.isRunning })
        #expect(!NSApp.windows.contains { $0 is LivePanel && $0.isVisible })
        #expect(film.open == 0)
    }

    @Test("the badge and a problem on it", arguments: [false, true])
    func liveProblem(isDark: Bool) async throws {
        TestApp.run()
        NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let backdrop = try makeBackdrop(isDark: isDark)
        defer {
            backdrop.close()
            NSApp.appearance = nil
        }
        let screen = try #require(NSScreen.screens.first), id = try #require(screen.displayNumber), scale = screen.backingScaleFactor
        let film = try Subtitles(CGRect(x: 160, y: 140, width: 680, height: 160))
        defer { film.close() }
        #expect(await wait(20) { film.isReady })
        film.show(Self.order[2])
        let model = try await makeModel(Self.engine([:], support: .needsDownload)), windows = AppWindows(model: model)
        let live = LiveController(
            model: model, windows: windows, translation: TranslationController(model: model, windows: windows))
        defer { live.stop() }
        let geometry = DisplayGeometry(id: id, frame: screen.frame, scale: scale)
        live.follow(
            DisplayRegion(
                display: geometry,
                pixels: CGRect(x: 170 * scale, y: 190 * scale, width: 660 * scale, height: 100 * scale)))
        #expect(await wait(20) { live.badge.problem == .pairNotDownloaded(from: .korean, to: .english) })
        #expect(live.canvas?.plan.isEmpty == true)
        #expect(live.badge.title == "Live area")
        await pump(0.5)
        try photograph(film.area.insetBy(dx: -40, dy: -70), "live-area-download-\(isDark ? "dark" : "light")")
    }
}
