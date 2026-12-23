import AppKit
import EngineLlama
import OverglossCore
import OverglossMac

/// Follows an area with the real local AI, and measures what that costs in the app as it is released. The test
/// script shows English subtitles there, which we wrote ourselves:
///
///     Overgloss --self-test-live <x> <y> <width> <height> <seconds of subtitles>
///
/// in points from the top left of the main display. It says "FOLLOWING" when the subtitles can start, and
/// "AT REST" when nothing changes any more. "PAUSED" and "SLOW" tell what the system spends on our windows alone,
/// on a capture with one frame a second, and on one without our windows ("BARE").
///
/// It never prints what it reads or translates. Any program can start us like this and read what we print, so it
/// could see the screen with our permission.
@MainActor
struct LiveSelfTest {
    func run() async -> Bool {
        let numbers = CommandLine.arguments.compactMap(Double.init)
        guard numbers.count == 5, let screen = NSScreen.screens.first, let id = screen.displayNumber,
            let defaults = UserDefaults(suiteName: "live-self-test")
        else { return false }
        // Not the user's history: with these settings, everything older than a week would be deleted from it.
        let model = AppModel(
            store: SettingsStore(defaults: defaults), historyFolder: FileManager.default.temporaryDirectory.appending(path: "live-self-test"))
        model.settings.target = .korean
        model.settings.reads = [.english]
        model.settings.engine = .preferAI
        guard model.ai.inUse != nil else {
            say("FAILED: no model")
            return false
        }
        let windows = AppWindows(model: model)
        let live = LiveController(
            model: model, windows: windows, translation: TranslationController(model: model, windows: windows))
        let scale = screen.backingScaleFactor
        let region = DisplayRegion(
            display: DisplayGeometry(id: id, frame: screen.frame, scale: scale),
            pixels: CGRect(x: numbers[0] * scale, y: numbers[1] * scale, width: numbers[2] * scale, height: numbers[3] * scale))
        live.follow(region)
        guard let canvas = live.canvas else { return false }
        var drawn: [Int: Int] = [:]
        let start = ContinuousClock.now
        canvas.onChange = { change in
            guard case .draw(let block) = change else { return }
            drawn[block.id, default: 0] += 1
            say("DRAW \(String(format: "%.1f", (ContinuousClock.now - start) / .seconds(1))) \(block.id) \(block.fullText.count) letters")
        }
        try? await Task.sleep(for: .seconds(1))
        say("FOLLOWING")
        let changing = await share(of: numbers[4]), work = await live.work
        say("subtitles: processor \(changing)% of one core")
        say("work: \(work)")
        // Whatever is still being translated or laid out.
        try? await Task.sleep(for: .seconds(6))
        let count = drawn.count, isShown = !canvas.plan.isEmpty
        say("AT REST")
        let idle = await share(of: 30)
        say("nothing changes: processor \(idle)% of one core")
        live.togglePause()
        try? await Task.sleep(for: .seconds(2))
        say("PAUSED")
        say("paused: processor \(await share(of: 15))% of one core")
        await capture(region, maxFPS: 1, as: "SLOW")
        live.stop()
        await capture(region, maxFPS: 4, as: "BARE")
        let twice = drawn.values.filter { $0 > 1 }.count
        say("\(drawn.count) translations drawn, \(twice) of them twice, \(work.echoes) of our own read, problem \(live.badge.problem?.logCode ?? "none")")
        let passed = count > 0 && isShown && twice == 0 && work.echoes == 0 && idle < 3
        say(passed ? "live self-test passed" : "live self-test FAILED")
        return passed
    }

    /// Only captures, for the script to measure what the system spends on that.
    private func capture(_ region: DisplayRegion, maxFPS: Int, as name: String) async {
        let capturing = Task {
            var frames = 0
            for try await _ in LiveCapture().frames(of: region, maxFPS: maxFPS) { frames += 1 }
            return frames
        }
        try? await Task.sleep(for: .seconds(3))
        say(name)
        try? await Task.sleep(for: .seconds(15))
        capturing.cancel()
        say("\(name): \((try? await capturing.value) ?? 0) frames passed on")
    }

    /// The processor time this process uses while we wait, in percent of one core.
    private func share(of seconds: Double) async -> Double {
        func used() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1_000_000 }
        }
        let before = used(), start = ContinuousClock.now
        try? await Task.sleep(for: .seconds(seconds))
        return ((used() - before) / ((ContinuousClock.now - start) / .seconds(1)) * 10_000).rounded() / 100
    }
}
