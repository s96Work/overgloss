import EngineLlama
import Foundation
import HelperCore
import OCRTesseract
import OverglossCore
import OverglossMac

/// The part of `--self-test-ai` that reads languages Vision lacks: real download, real helper, and windows
/// of another program that scripts/test-local-ai.sh puts on the screen.
@MainActor
struct ReadingSelfTest {
    let ai: LocalAI
    let helper: XPCHelper
    let log: DiagnosticsLog

    /// Languages, words of which the script's dialog has one in each line, and words one of which a right
    /// translation of it has.
    private static let windows = [
        ("bn", ["নথির", "প্রতিবেদন", "বাতিল", "রাখুন"], ["change", "keep", "save"]),
        ("he", ["השינויים", "דוח", "ביטול", "שמירה"], ["change", "keep", "save"]),
    ]

    func run(usesScreen: Bool, check: (Bool, String) -> Void) async {
        let reading = ReadingLibrary(helper: helper, log: log)
        let entries = Self.windows.compactMap { ReadingCatalog.entry(for: LanguageTag(bcp47: $0.0)) }
        for entry in entries { reading.download(entry) }
        while entries.contains(where: { reading.state(of: $0).isBusy }) { try? await Task.sleep(for: .milliseconds(50)) }
        check(entries.count == 2 && entries.allSatisfy { reading.state(of: $0) == .ready }, "the language data for reading was downloaded")

        await together(reading, check)
        guard usesScreen else { return }
        for (code, marks, words) in Self.windows {
            say("WINDOW \(code)")
            try? await Task.sleep(for: .seconds(5))
            await window(LanguageTag(bcp47: code), marks, words, reading, check)
        }
    }

    /// A line is read while the model writes a long text.
    private func together(_ reading: ReadingLibrary, _ check: (Bool, String) -> Void) async {
        guard let image = SampleImage.make(SampleText.best(for: LanguagePreferences(target: .korean, reads: [.english]))),
            let gray = image.source.gray(), let box = LineFinder().lines(in: gray).max(by: { $0.width < $1.width }),
            let line = gray.line(at: box)
        else { return check(false, "a line to read") }
        // The first line also loads the data.
        _ = try? await reading.reader.read(line, as: LanguageTag(bcp47: "bn"))
        let text = String(repeating: "The committee discussed the budget for the coming year. ", count: 18)
        let long = Task {
            let job = TranslationJob(source: .english, target: .korean, segments: [TranslationSegment(id: 1, text: text)])
            do { for try await _ in ai.engine.translate(job) {} } catch {}
        }
        try? await Task.sleep(for: .seconds(1))
        let isWriting = ((try? await helper.health())?.open ?? 0) > 0
        let start = ContinuousClock.now
        let words = try? await reading.reader.read(line, as: LanguageTag(bcp47: "bn"))
        let time = ContinuousClock.now - start
        long.cancel()
        await long.value
        say("  a line took \(time) beside a translation")
        check(isWriting && words != nil && time < .seconds(1.5), "a line is read while the model writes")
    }

    private func window(
        _ language: LanguageTag, _ marks: [String], _ words: [String], _ reading: ReadingLibrary, _ check: (Bool, String) -> Void
    ) async {
        let name = language.displayName()
        guard let id = DisplayList.underPointer, let shot = try? await ScreenCaptureService().snapshot(.display(id)).first else {
            return check(false, "a picture of the \(name) window")
        }
        let overlay = OverlayController(
            actions: OverlayController.Actions(
                retry: {}, download: { _ in }, correctSource: { _ in }, changeTarget: { _ in }, openPermission: {}, dismissed: {}))
        overlay.open([shot], isWholeDisplay: true)
        defer { overlay.close() }
        let coordinator = AppModel.makeCoordinator(
            engine: ai.engine, recognizer: OCRRouter(first: VisionTextRecognizer(), reader: reading.reader), log: log)
        let start = ContinuousClock.now
        var last: JobSnapshot?, firstRead: Duration?
        for await snapshot in await coordinator.start(
            preferences: LanguagePreferences(target: .english, reads: [language]), capture: { [shot] })
        {
            overlay.show(snapshot)
            last = snapshot
            if firstRead == nil, snapshot.blocks.contains(where: { $0.block.source.language == language }) {
                firstRead = ContinuousClock.now - start
            }
        }
        let ours = last?.blocks.filter { $0.block.source.language == language } ?? []
        // Only the script's own dialog, never what else is on the screen.
        for state in ours where marks.contains(where: { state.block.text.contains($0) }) {
            say("  \(language.bcp47): \(state.block.text) => \(state.translation ?? "(none)")")
        }
        say("  read after \(firstRead.map { "\($0)" } ?? "never"), done after \(ContinuousClock.now - start), \(last?.blocks.count ?? 0) blocks")
        let english = ours.compactMap(\.translation).joined(separator: " ").lowercased()
        check(words.contains { english.contains($0) }, "the \(name) window on the screen into English")
        // The test script takes a picture now.
        say("OVERLAY \(language.bcp47)-en")
        try? await Task.sleep(for: .seconds(4))
    }
}
