import AppKit
import EngineLlama
import HelperCore
import OverglossCore
import OverglossMac

/// Written at once, so that the test script can follow along.
func say(_ line: String) { FileHandle.standardOutput.write(Data("\(line)\n".utf8)) }

/// Runs the local AI as the app does: the real download, the real helper process, and our own sample
/// dialog. `--screen` also translates a dialog of another program that scripts/test-local-ai.sh put on
/// the screen. It prints translations, but only of text we wrote ourselves.
@MainActor
struct LocalAISelfTest {
    let usesScreen: Bool
    /// Part of the text in the test script's dialog.
    static let marker = "keep the changes"

    func run() async -> Bool {
        let log = DiagnosticsLog(), helper = XPCHelper()
        let ai = LocalAI(helper: helper, log: log)
        let model = ModelCatalog.small
        var passed = true
        func check(_ isRight: Bool, _ what: String) {
            say("\(isRight ? "ok" : "FAILED"): \(what)")
            passed = passed && isRight
        }
        if ai.state(of: model) == .ready { say("the model is here") } else { await download(model, ai) }
        guard ai.inUse == model else {
            say("FAILED: no model, \(ai.state(of: model).text)")
            return false
        }

        guard let health = try? await helper.health() else {
            say("FAILED: the helper doesn't answer")
            return false
        }
        check(health.isSandboxed, "the helper is sandboxed")
        check(health.processID != ProcessInfo.processInfo.processIdentifier, "the helper is another process")
        say("HELPER \(health.processID)")

        guard let sample = SampleText.all.first(where: { $0.language == .english }), let image = SampleImage.make(sample) else { return false }
        for target in [LanguageTag(bcp47: "bn"), .korean] {
            let last = await translate([image], into: target, ai, log)
            let blocks = last?.blocks ?? []
            for state in blocks { say("  \(target.bcp47): \(state.block.text) => \(state.translation ?? "(none)")") }
            check(last?.phase == .complete && blocks.count >= 4, "the sample dialog into \(target.displayName())")
            check(last?.engines == [.hyMT3], "by the local AI")
        }
        if usesScreen {
            for target in [LanguageTag(bcp47: "bn"), .korean] { check(await screen(into: target, ai, log), "the dialog on the screen into \(target.displayName())") }
        }

        await ReadingSelfTest(ai: ai, helper: helper, log: log).run(usesScreen: usesScreen, check: check)

        // The helper is replaced after it ended, and stops soon when asked.
        helper.quit()
        let again = await one("Do you want to try again?", ai.engine)
        check(again != nil, "a new helper after the old one ended")
        let next = try? await helper.health()
        check(next != nil && next?.processID != health.processID, "it is a new process")
        let long = Task { await one(String(repeating: "The committee discussed the budget for the coming year. ", count: 18), ai.engine) }
        try? await Task.sleep(for: .seconds(1))
        let start = ContinuousClock.now
        long.cancel()
        _ = await long.value
        while let open = try? await helper.health().open, open > 0, ContinuousClock.now - start < .seconds(5) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        check(ContinuousClock.now - start < .seconds(2), "cancelling stops the model within 2 s")
        await ai.session.release()
        check((try? await helper.health())?.modelID == nil, "the model can be released")

        for line in log.lines where line.contains("model-") || line.contains("request") || line.contains("rejected") { say("LOG \(line)") }
        if let speed = ai.speeds[model.id] { say("SPEED \(Int(speed)) tokens a second") }
        say(passed ? "self-test passed" : "self-test FAILED")
        return passed
    }

    private func download(_ model: AIModel, _ ai: LocalAI) async {
        say("downloading \(model.name)")
        let start = ContinuousClock.now
        ai.download(model)
        // Stop once on the way, and go on.
        while case .downloading(let received, _) = ai.state(of: model), received < 50_000_000 { try? await Task.sleep(for: .milliseconds(50)) }
        ai.pause(model)
        while ai.state(of: model).isBusy { try? await Task.sleep(for: .milliseconds(50)) }
        say("paused: \(ai.state(of: model).text)")
        ai.download(model)
        while ai.state(of: model).isBusy { try? await Task.sleep(for: .milliseconds(200)) }
        say("download: \(ai.state(of: model).text) after \(ContinuousClock.now - start)")
        while ai.isMeasuring { try? await Task.sleep(for: .milliseconds(100)) }
    }

    private func one(_ text: String, _ engine: LlamaEngine) async -> String? {
        let job = TranslationJob(source: .english, target: .korean, segments: [TranslationSegment(id: 1, text: text)])
        var last: String?
        do { for try await block in engine.translate(job) where block.isFinal { last = block.text } } catch {}
        return last
    }

    private func translate(
        _ images: [CapturedImage], into target: LanguageTag, _ ai: LocalAI, _ log: DiagnosticsLog,
        show: (JobSnapshot) -> Void = { _ in }
    ) async -> JobSnapshot? {
        let coordinator = AppModel.makeCoordinator(engine: ai.engine, recognizer: VisionTextRecognizer(), log: log)
        var last: JobSnapshot?
        for await snapshot in await coordinator.start(
            preferences: LanguagePreferences(target: target, reads: [.english]), capture: { images })
        {
            show(snapshot)
            last = snapshot
        }
        return last
    }

    private func screen(into target: LanguageTag, _ ai: LocalAI, _ log: DiagnosticsLog) async -> Bool {
        guard let id = DisplayList.underPointer, let shot = try? await ScreenCaptureService().snapshot(.display(id)).first else {
            say("nothing captured")
            return false
        }
        let overlay = OverlayController(
            actions: OverlayController.Actions(
                retry: {}, download: { _ in }, correctSource: { _ in }, changeTarget: { _ in }, openPermission: {}, dismissed: {}))
        overlay.open([shot], isWholeDisplay: true)
        defer { overlay.close() }
        var partial = 0
        let last = await translate([shot], into: target, ai, log) { snapshot in
            overlay.show(snapshot)
            if snapshot.blocks.contains(where: { if case .partial = $0.status { true } else { false } }) { partial += 1 }
        }
        let start = last?.blocks.filter { $0.block.text.contains(Self.marker) } ?? []
        for state in start { say("  \(target.bcp47): \(state.block.text) => \(state.translation ?? "(none)")") }
        say("  \(last?.blocks.count ?? 0) blocks, \(shot.windows.count) windows, \(partial) updates while writing")
        let onDock = last?.blocks.filter { state in shot.dock.map { $0.intersects(state.block.box) } ?? false }.count ?? 0
        say("  the Dock takes \(shot.dock.map { "\($0)" } ?? "nothing"), \(onDock) blocks on it")
        // Sizes only, never text: they show why labels in one row are drawn in different sizes.
        for state in last?.blocks.prefix(12) ?? [] {
            let original = OverlayLayout.original(state.block, shot.placement, measurer: SystemTextMeasurer()), box = original.box
            say(
                "  BLOCK \(state.id): x \(Int(box.minX)) y \(Int(box.minY)) w \(Int(box.width)) h \(Int(box.height)), "
                    + String(format: "font %.1f", original.fontSize) + (original.isBold ? ", bold" : "")
                    + (original.isOnPlate ? ", on a plate" : ""))
        }
        // The test script takes a picture now.
        say("OVERLAY \(target.bcp47)")
        try? await Task.sleep(for: .seconds(4))
        let isInTarget = start.contains { state in
            guard let script = ScriptProfile(state.translation ?? "").dominant else { return false }
            return target.scripts.contains(script)
        }
        return partial > 0 && isInTarget && onDock == 0
    }
}
