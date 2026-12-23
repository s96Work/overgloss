import AppKit
import AVFAudio
import OverglossCore
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp
@testable import OverglossMac

/// Takes notes instead of making a sound.
@MainActor
private final class NoteSpeaker: Speaking {
    private(set) var said: [[String]] = []
    private var finished: (@MainActor () -> Void)?
    private let languages: [String]

    init(_ languages: [String] = ["en-US", "ko-KR"]) { self.languages = languages }

    func voices() -> [SpeechVoice] {
        languages.map { SpeechVoice(id: "com.apple.voice.compact.\($0).Test", name: "Test", language: LanguageTag(bcp47: $0), quality: .basic) }
    }
    func speak(_ utterances: [SpeechPlan.Utterance], finished: @escaping @MainActor () -> Void) {
        said.append(utterances.map(\.text))
        self.finished = finished
    }
    func stop() { end() }
    func end() {
        let finished = finished
        self.finished = nil
        finished?()
    }
}

/// One prepared picture instead of the screen.
private struct FixedCapture: ScreenCapturing {
    let image: CapturedImage
    func snapshot(_ target: CaptureTarget) async throws -> [CapturedImage] { [image] }
}

extension WindowTests {
    /// Glossary, history and reading aloud on a real Mac.
    @Suite("Glossary, history and reading aloud", .serialized, .timeLimit(.minutes(5)))
    @MainActor
    struct KeepAndReadTests {
        private let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("overgloss-\(UUID().uuidString)/\(HistoryStore.folderName)", isDirectory: true)

        private func makeModel(_ engine: FakeEngine = FakeEngine(), capture: any ScreenCapturing = ScreenCaptureService(), _ change: (inout AppSettings) -> Void) async throws -> AppModel {
            let name = "app.overgloss.tests.keep"
            let defaults = try #require(UserDefaults(suiteName: name))
            defaults.removePersistentDomain(forName: name)
            let store = SettingsStore(defaults: defaults)
            var settings = AppSettings()
            settings.target = .english
            settings.reads = [.korean]
            change(&settings)
            store.save(settings)
            let model = AppModel(store: store, engine: engine, capture: capture, historyFolder: folder, checkPermission: { true })
            await model.refresh()
            return model
        }

        private func wait(_ seconds: Double = 10, _ isDone: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(seconds)
            while !isDone(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(50)) }
            return isDone()
        }

        @discardableResult
        private func keep(_ view: some View, _ name: String, _ isDark: Bool, size: CGSize? = nil) throws -> NSBitmapImageRep {
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: size ?? host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
            let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            guard let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"] else { return picture }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try picture.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
            return picture
        }

        // MARK: - Glossary

        @Test("48: the system finds words in scripts without spaces")
        func words() throws {
            let glossary = Glossary([
                GlossaryEntry(term: "東京", translation: "Tokyo"), GlossaryEntry(term: "京都", translation: "Kyoto"),
                GlossaryEntry(term: "รายงาน", translation: "Report"),
            ])
            let index = GlossaryIndex(glossary, target: .english, words: SystemWordSplitter())
            #expect(index.terms(in: "東京都に行きます").map(\.translation).contains("Kyoto") == false)
            #expect(index.terms(in: "京都に行きます").map(\.translation) == ["Kyoto"])
            #expect(index.terms(in: "เปิดรายงานนี้").map(\.translation) == ["Report"])
        }

        private static let glossary = Glossary([
            GlossaryEntry(term: "저장", translation: "Keep", target: .english), GlossaryEntry(term: "Lumora", isKept: true),
            GlossaryEntry(term: "workspace", translation: "작업 공간", target: .korean),
            GlossaryEntry(term: "invoice", translation: "চালান", target: LanguageTag(bcp47: "bn")),
        ])

        @Test("49: a button on the screen gets the user's own word, and the toolbar says so")
        func wholeBlock() async throws {
            let engine = FakeEngine(), image = try #require(SampleImage.make(SampleText.all[0]))
            let coordinator = AppModel.makeCoordinator(engine: engine, recognizer: VisionTextRecognizer(), log: NoLog())
            var preferences = LanguagePreferences(target: .english, reads: [.korean])
            preferences.glossary = Self.glossary
            var last: JobSnapshot?
            for await next in await coordinator.start(preferences: preferences, capture: { [image] }) { last = next }
            #expect(last?.blocks.first { $0.block.text == "저장" }?.status == .translated("Keep", .glossary))
            #expect(await engine.jobs.flatMap(\.segments).contains { $0.text == "저장" } == false)
        }

        @Test("51: a file goes out and comes back in")
        func file() throws {
            for kind in [GlossaryFile.Kind.csv, .tsv] {
                let content = try GlossaryFile.read(GlossaryFile.write(Self.glossary, as: kind))
                #expect(content.entries.map(\.term) == Self.glossary.entries.map(\.term) && content.skipped == 0)
            }
            #expect(GlossarySettings.summary(.init(added: 3, replaced: 1, refused: 0), skipped: 0) == "3 added, 1 replaced.")
        }

        // MARK: - History

        @Test("53: with the history off a translation leaves no trace on the disk; on, only its text; an app left out, nothing", arguments: ["off", "on", "app"])
        func recording(way: String) async throws {
            TestApp.run()
            let parent = folder.deletingLastPathComponent()
            defer { try? FileManager.default.removeItem(at: parent) }
            let screen = try #require(NSScreen.screens.first), id = try #require(screen.displayNumber)
            let sample = try #require(SampleImage.make(SampleText.all[0]))
            let place = ImagePlacement(display: DisplayGeometry(id: id, frame: screen.frame, scale: 2), origin: CGPoint(x: 200, y: 200))
            let area = AppArea(frame: CGRect(origin: .zero, size: sample.size), app: "com.example.bank")
            let image = CapturedImage(source: sample.source, placement: place, windows: [area])
            let model = try await makeModel(capture: FixedCapture(image: image)) {
                $0.history.isOn = way != "off"
                if way == "app" { $0.appRules = [AppRule(app: "com.example.bank", isKeptOutOfHistory: true)] }
            }
            let controller = TranslationController(model: model, windows: AppWindows(model: model))
            defer { controller.overlay.close() }
            controller.translateDisplay()
            #expect(await wait(20) { !controller.overlay.toolbar.isWorking && controller.overlay.toolbar.canCopy })
            try? await Task.sleep(for: .milliseconds(200))
            await model.history.settle()
            #expect(FileManager.default.fileExists(atPath: parent.path) == (way == "on"))
            #expect(model.history.hasEntries == (way == "on"))
            guard way == "on" else { return }

            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["history.jsonl"])
            for url in [folder, folder.appendingPathComponent("history.jsonl")] {
                #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
            }
            // The rule set from the toolbar takes this translation out again.
            controller.overlay.toolbar.appRule.set { $0.isKeptOutOfHistory = true }
            #expect(model.settings.appRules.first?.isKeptOutOfHistory == true)
            await model.history.settle()
            #expect(!model.history.hasEntries && !FileManager.default.fileExists(atPath: folder.path))
        }

        @Test("56: the window shows, searches and deletes")
        func window() async throws {
            defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
            let model = try await makeModel { $0.history.isOn = true }
            Self.entries.forEach(model.history.record)
            await model.history.settle()
            #expect(model.history.entries.isEmpty, "the text is in memory only while the window is open")
            model.history.open()
            await model.history.settle()
            #expect(model.history.visible.count == 3)
            model.history.query = "invoice"
            #expect(model.history.visible.count == 1)
            model.history.selection = [Self.entries[1].id]
            model.history.delete([Self.entries[1].id])
            await model.history.settle()
            #expect(model.history.selection.isEmpty && model.history.entries.count == 2)
            model.settings.history.isOn = false
            await model.history.settle()
            #expect(model.history.hasEntries, "turning it off asks first")
            model.history.deleteAll()
            await model.history.settle()
            #expect(!model.history.hasEntries && !FileManager.default.fileExists(atPath: folder.path))
            model.history.close()
            #expect(model.history.entries.isEmpty)
        }

        @Test("55: what got too old goes when the app starts and when the time gets shorter, without holding up the app")
        func expiring() async throws {
            defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
            let old = HistoryStore(folder: folder, policy: HistoryPolicy(isOn: true, days: 90))
            func add(_ days: Double, _ text: String) {
                old.record(HistoryEntry(
                    date: Date(timeIntervalSinceNow: -days * 86_400), source: .korean, target: .english, items: [HistoryItem(original: text, translation: text)]))
            }
            add(40, "Forty")
            for number in 0..<5000 { add(10, "Ten \(number)") }
            add(2, "Two")
            let clock = ContinuousClock(), start = clock.now
            let model = try await makeModel { $0.history = HistoryPolicy(isOn: true, days: 30) }
            print("HISTORY model with 5,000 entries: \(clock.now - start)")
            await model.history.settle()
            #expect(old.entries().count == 5001)
            let change = clock.measure { model.settings.history.days = 7 }
            #expect(change < .milliseconds(100), "\(change)")
            await model.history.settle()
            #expect(old.entries().map(\.items[0].original) == ["Two"])
            model.settings.history.isOn = false
            model.history.record(Self.entries[0])
            await model.history.settle()
            #expect(old.entries().count == 1)
        }

        @Test("56: everything chosen at once is still shown at once")
        func manyChosen() async throws {
            defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
            let model = try await makeModel { $0.history = HistoryPolicy(isOn: true, days: 90) }
            let store = HistoryStore(folder: folder, policy: HistoryPolicy(isOn: true, days: 90))
            for number in 0..<5000 {
                store.record(HistoryEntry(date: Date(), source: .korean, target: .english, items: [HistoryItem(original: "저장 \(number)", translation: "Save \(number)")]))
            }
            model.history.open()
            await model.history.settle()
            #expect(model.history.visible.count == 5000)
            model.history.selection = Set(model.history.entries.map(\.id))
            var picture: NSBitmapImageRep?
            let shown = try ContinuousClock().measure {
                picture = try keep(HistoryView(model: model, openSettings: {}), "window-history-all-light", false, size: CGSize(width: 720, height: 460))
            }
            print("HISTORY 5,000 chosen entries shown: \(shown)")
            #expect(shown < .seconds(10))
            // Not only the first one: there is text down to the buttons, right of the list.
            let page = try #require(picture), scale = CGFloat(page.pixelsWide) / 720
            func hasText(_ rows: Range<Int>) -> Bool {
                rows.contains { y in
                    (270..<330).contains { x in
                        (page.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.5
                    }
                }
            }
            #expect(hasText(60..<100) && hasText(200..<250) && hasText(340..<390))
        }

        private static let entries = [
            HistoryEntry(
                date: Date(timeIntervalSinceNow: -90_000), source: .japanese, target: .english,
                items: [HistoryItem(original: "設定を開く", translation: "Open the settings")]),
            HistoryEntry(
                date: Date(timeIntervalSinceNow: -4000), source: LanguageTag(bcp47: "ar"), target: .english,
                items: [HistoryItem(original: "لم تُدفع الفاتورة بعد.", translation: "The invoice has not been paid yet.")]),
            HistoryEntry(
                date: Date(timeIntervalSinceNow: -60), source: .korean, target: .english,
                items: [
                    HistoryItem(original: "변경한 내용을 저장할까요?", translation: "Do you want to save the changes?"),
                    HistoryItem(
                        original: "저장하지 않으면 마지막으로 저장한 뒤에 바꾼 내용이 모두 사라집니다.",
                        translation: "If you don’t save, everything you changed since the last save will be lost."),
                    HistoryItem(original: "취소", translation: "Cancel"), HistoryItem(original: "저장", translation: "Save"),
                ]),
        ]

        // MARK: - Pictures

        @Test("pictures: glossary, privacy and history", arguments: [false, true])
        func pictures(isDark: Bool) async throws {
            defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
            let look = isDark ? "dark" : "light"
            let model = try await makeModel { _ in }
            try keep(SettingsView(model: model, page: .glossary, openSetup: {}), "window-glossary-empty-\(look)", isDark)
            try keep(HistoryView(model: model, openSettings: {}), "window-history-off-\(look)", isDark, size: CGSize(width: 640, height: 340))
            model.settings.glossary = Self.glossary
            try keep(SettingsView(model: model, page: .glossary, openSetup: {}), "window-glossary-\(look)", isDark)
            let editor = GlossaryEditor(entry: Self.glossary.entries[2], languages: model.translatable) { _ in }
            try keep(editor, "window-glossary-editor-\(look)", isDark)
            model.settings.history.isOn = true
            Self.entries.forEach(model.history.record)
            model.history.open()
            await model.history.settle()
            model.history.selection = [Self.entries[2].id]
            try keep(HistoryView(model: model, openSettings: {}), "window-history-\(look)", isDark, size: CGSize(width: 720, height: 460))
            try keep(SettingsView(model: model, page: .privacy, openSetup: {}), "window-history-settings-\(look)", isDark)
            // The part below the fold.
            try keep(Form { HistorySettings(model: model) }.formStyle(.grouped), "window-history-section-\(look)", isDark, size: CGSize(width: 640, height: 420))

            let image = try #require(SampleImage.make(SampleText.all[0]))
            let speech = ReadAloudModel(speaker: NoteSpeaker(["ko-KR"])), toolbar = ToolbarModel(speech: speech)
            let coordinator = AppModel.makeCoordinator(engine: FakeEngine(), recognizer: VisionTextRecognizer(), log: NoLog())
            for await next in await coordinator.start(preferences: model.settings.preferences, capture: { [image] }) { toolbar.show(next) }
            func height() -> CGFloat { NSHostingView(rootView: ToolbarView(model: toolbar, perform: { _ in })).fittingSize.height }
            let plain = height()
            speech.read([SpeechPart(text: "Save", language: .english)])
            // It has two lines, 42 points with the space above. Measured as one line it would get 26.
            #expect(height() > plain + 35, "the message has room for all its lines")
            #expect(speech.problem == .noVoice(.english) && !speech.isReading)
            try keep(ToolbarView(model: toolbar, perform: { _ in }), "window-speech-missing-\(look)", isDark)
            speech.read([SpeechPart(text: "저장", language: .korean)])
            #expect(speech.isReading)
            try keep(ToolbarView(model: toolbar, perform: { _ in }), "window-speech-reading-\(look)", isDark)
        }

        // MARK: - Reading aloud

        private func press(_ text: String, _ flags: NSEvent.ModifierFlags, in panel: OverlayPanel) -> Bool {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0)
            return event.map(panel.performKeyEquivalent) ?? false
        }

        @Test("91: a key reads the translation or the original, Escape stops before it closes, and closing stops")
        func readAloud() async throws {
            TestApp.run()
            let screen = try #require(NSScreen.screens.first), id = try #require(screen.displayNumber)
            let fixture = ScreenFixture.article, speaker = NoteSpeaker()
            let image = fixture.drawn(on: DisplayGeometry(id: id, frame: screen.frame, scale: 2), at: CGPoint(x: 60, y: 60))
            let snapshot = try #require(await fixture.run(image, lines: fixture.lines(fixture.drawnBoxes)))
            var isDismissed = false
            let overlay = OverlayController(
                actions: OverlayController.Actions(
                    retry: {}, download: { _ in }, correctSource: { _ in }, changeTarget: { _ in }, openPermission: {},
                    dismissed: { isDismissed = true }), speaker: speaker)
            defer { overlay.close() }
            overlay.open([image], isWholeDisplay: false)
            overlay.show(snapshot)
            let panel = try #require(NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible })
            let rows = overlay.sidePanel.list.rows

            #expect(press("r", .command, in: panel))
            #expect(speaker.said.last == rows.compactMap(\.translation) && overlay.speech.isReading)
            // The same key stops it.
            #expect(press("r", .command, in: panel))
            #expect(speaker.said.count == 1 && !overlay.speech.isReading)

            #expect(press("R", [.command, .shift], in: panel))
            #expect(speaker.said.last?.isEmpty == false && speaker.said.last?.contains(rows[0].original) == true)
            #expect(press("\u{1B}", [], in: panel))
            #expect(!overlay.speech.isReading && overlay.isVisible && !isDismissed)

            // Only the chosen row of the side panel.
            #expect(press("f", .command, in: panel))
            overlay.sidePanel.selection = [rows[1].id]
            #expect(press("r", .command, in: panel))
            #expect(speaker.said.last == [rows[1].translation].compactMap(\.self))
            speaker.end()
            #expect(!overlay.speech.isReading, "the end of the text ends it")

            // From a block's own menu.
            let canvas = try #require(panel.contentView?.subviews.compactMap { $0 as? TranslationCanvas }.first)
            let block = try #require((canvas.accessibilityChildren() ?? []).compactMap { $0 as? BlockView }.first)
            let click = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
            let menu = try #require(block.menu(for: click))
            let titles = menu.items.map(\.title).filter { !$0.isEmpty }
            #expect(titles == ["Copy Translation", "Copy Original", "Read Translation Aloud", "Read Original Aloud"])
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "Read Original Aloud"))
            #expect(speaker.said.last == [rows[0].original] && overlay.speech.isReading)
            #expect(block.menu(for: click)?.items.last?.title == "Stop Reading")
            overlay.close()
            #expect(!overlay.speech.isReading)
        }

        @Test("91: this Mac's own voices: what they are, which one is chosen, and that one speaks and stops")
        func systemVoices() async throws {
            let speaker = SystemSpeaker(), voices = speaker.voices()
            let picker = VoicePicker(voices)
            print("VOICES \(voices.count): " + Set(voices.map { $0.id.split(separator: ".").prefix(4).joined(separator: ".") }).sorted().joined(separator: ", "))
            for code in ["en", "ko", "ja", "zh-Hans", "zh-Hant", "de", "ar", "bn", "ta", "vi"] {
                print("VOICE \(code): \(picker.best(for: LanguageTag(bcp47: code))?.id ?? "none")")
            }
            #expect(voices.allSatisfy { !$0.isPersonal })
            #expect(voices.filter { $0.id.hasSuffix(".Bells") }.allSatisfy { $0.isNovelty })
            guard let voice = picker.best(for: .english) else { return }
            #expect(!voice.isNovelty && voice.quality == voices.filter { $0.language.languageCode == "en" }.map(\.quality).max())

            let plan = SpeechPlan([SpeechPart(text: "Save", language: .english), SpeechPart(text: "Close", language: .english)], picker)
            var ends = 0
            let start = ContinuousClock.now
            speaker.speak(plan.utterances) { ends += 1 }
            let isDone = await wait(20) { ends > 0 }
            print("SPEECH two words ended: \(isDone) after \(ContinuousClock.now - start)")
            // Starting again and stopping end each of them once, also late.
            ends = 0
            var others = 0
            speaker.speak(plan.utterances) { ends += 1 }
            speaker.speak(plan.utterances) { others += 1 }
            #expect(ends == 1 && others == 0)
            speaker.stop()
            #expect(others == 1)
            try await Task.sleep(for: .seconds(1))
            #expect(ends == 1 && others == 1)

            // Stopping and starting quickly: the late news about the old texts must not end the new one.
            for round in 0..<10 {
                var isOver = false
                speaker.speak(plan.utterances) { isOver = true }
                try await Task.sleep(for: .milliseconds(150))
                #expect(!isOver, "round \(round)")
                speaker.stop()
                #expect(isOver)
            }
        }
    }
}
