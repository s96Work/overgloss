import AppKit
@testable import OverglossCore
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp
@testable import OverglossMac

extension WindowTests {
    /// The overlay's parts without a real screen capture.
    @Suite("Overlay", .serialized)
    @MainActor
    struct OverlayTests {
        private let screen = NSScreen.screens.first

        private func open(
            _ fixture: ScreenFixture, style: DisplayStyle = .inPlace, isWholeDisplay: Bool = false
        ) async throws -> (OverlayController, OverlayPanel, JobSnapshot) {
            // As in real life, no window opens before the app runs.
            TestApp.run()
            let screen = try #require(screen), id = try #require(screen.displayNumber)
            let image = fixture.drawn(
                on: DisplayGeometry(id: id, frame: screen.frame, scale: 2), at: CGPoint(x: 60, y: 60))
            let snapshot = try #require(await fixture.run(image, lines: fixture.lines(fixture.drawnBoxes)))
            let overlay = OverlayController(
                actions: OverlayController.Actions(
                    retry: {}, download: { _ in }, correctSource: { _ in }, changeTarget: { _ in }, openPermission: {},
                    dismissed: {}))
            overlay.open([image], isWholeDisplay: isWholeDisplay, style: style)
            overlay.show(snapshot)
            let panel = try #require(NSApp.windows.compactMap { $0 as? OverlayPanel }.first { $0.isVisible })
            return (overlay, panel, snapshot)
        }

        private func press(_ text: String, _ flags: NSEvent.ModifierFlags, in panel: OverlayPanel) -> Bool {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0)
            return event.map(panel.performKeyEquivalent) ?? false
        }

        @Test("VoiceOver finds every translation with its original, in reading order")
        func voiceOver() async throws {
            let (overlay, panel, snapshot) = try await open(.article)
            defer { overlay.close() }
            let canvas = try #require(panel.contentView?.subviews.compactMap { $0 as? TranslationCanvas }.first)
            let spoken = (canvas.accessibilityChildren() ?? []).compactMap { ($0 as? NSView)?.accessibilityValue() as? String }
            let expected = snapshot.blocks.compactMap { state in
                state.translation.map { BlockSpeech.text(translation: $0, original: state.block.text) }
            }
            #expect(spoken == expected && !spoken.isEmpty)
            #expect((canvas.accessibilityChildren() ?? []).allSatisfy { ($0 as? NSView)?.isAccessibilityElement() == true })
        }

        @Test("holding Option shows the original, letting go the translation")
        func peek() async throws {
            let (overlay, panel, _) = try await open(.article)
            defer { overlay.close() }
            let canvas = try #require(panel.contentView?.subviews.compactMap { $0 as? TranslationCanvas }.first)
            func hold(_ flags: NSEvent.ModifierFlags) throws {
                panel.sendEvent(
                    try #require(
                        NSEvent.keyEvent(
                            with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: panel.windowNumber,
                            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 58)))
            }
            try hold([])
            #expect(!canvas.isPeeking)
            try hold(.option)
            #expect(canvas.isPeeking)
            // With another key it is a shortcut.
            try hold([.option, .command])
            #expect(!canvas.isPeeking)
            try hold([])
            #expect(!canvas.isPeeking)
        }

        @Test("⌘F opens the list with the cursor in its search field")
        func searchFocus() async throws {
            let (overlay, panel, _) = try await open(.article)
            defer { overlay.close() }
            #expect(press("f", .command, in: panel))
            for _ in 0..<40 where !(panel.firstResponder is NSTextView) { try await Task.sleep(for: .milliseconds(50)) }
            #expect(panel.firstResponder is NSTextView)
            // The down arrow leaves the field for the first row that was found.
            func down() throws -> NSEvent {
                try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0,
                        windowNumber: panel.windowNumber, context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}",
                        isARepeat: false, keyCode: 125))
            }
            overlay.sidePanel.query = "settings"
            panel.sendEvent(try down())
            #expect(overlay.sidePanel.selection == Set(overlay.sidePanel.visible.prefix(1).map(\.id)))
            for _ in 0..<40 where panel.firstResponder is NSTextView { try await Task.sleep(for: .milliseconds(50)) }
            #expect(!(panel.firstResponder is NSTextView), "\(String(describing: panel.firstResponder))")
            overlay.sidePanel.query = ""
            // Hidden and opened again by its button, it leaves the focus alone.
            overlay.change(style: .inPlace)
            #expect(overlay.sidePanelView == nil && overlay.sidePanel.searchRequests == 0)
        }

        @Test("side panel: opens by style, by key and when there is no room, and marks the chosen block")
        func sidePanel() async throws {
            var (overlay, panel, _) = try await open(.article)
            #expect(overlay.sidePanelView == nil)
            #expect(press("f", .command, in: panel))
            #expect(overlay.sidePanelView != nil)
            var canvas = try #require(panel.contentView?.subviews.compactMap { $0 as? TranslationCanvas }.first)
            #expect(canvas.showsTranslations)
            let row = try #require(overlay.sidePanel.list.rows.dropFirst(2).first)
            overlay.sidePanel.selection = [row.id]
            #expect(canvas.marked == [row.id])
            #expect(press("c", .command, in: panel))
            #expect(NSPasteboard.general.string(forType: .string) == row.translation)
            // A search narrows what is copied, and one without a match leaves the clipboard alone.
            overlay.sidePanel.selection = []
            overlay.sidePanel.query = "budget"
            #expect(press("c", .command, in: panel))
            #expect(NSPasteboard.general.string(forType: .string) == "Budget")
            #expect(press("c", [.command, .shift], in: panel))
            #expect(NSPasteboard.general.string(forType: .string) == "예산")
            overlay.sidePanel.query = "zzz"
            #expect(press("c", .command, in: panel))
            #expect(NSPasteboard.general.string(forType: .string) == "예산")
            #expect(press("\u{1B}", [], in: panel))
            #expect(overlay.sidePanel.query.isEmpty && overlay.isVisible)
            // With the cursor in the search field, Escape takes this way.
            overlay.sidePanel.query = "zzz"
            panel.contentView?.cancelOperation(nil)
            #expect(overlay.sidePanel.query.isEmpty && overlay.isVisible)
            panel.contentView?.cancelOperation(nil)
            #expect(!overlay.isVisible)

            (overlay, panel, _) = try await open(.article, style: .sidePanel)
            canvas = try #require(panel.contentView?.subviews.compactMap { $0 as? TranslationCanvas }.first)
            #expect(overlay.sidePanelView != nil && !canvas.showsTranslations)
            overlay.change(style: .inPlace)
            #expect(overlay.sidePanelView == nil && canvas.showsTranslations)
            overlay.close()

            (overlay, panel, _) = try await open(.crowded)
            canvas = try #require(panel.contentView?.subviews.compactMap { $0 as? TranslationCanvas }.first)
            #expect((overlay.sidePanelView != nil) == !canvas.cutBlocks.isEmpty)
            overlay.close()
            #expect(overlay.sidePanelView == nil && overlay.sidePanel.list.rows.isEmpty)
        }

        @Test("153. a text whose original stays because nothing fits opens the side panel, where its translation can be read")
        func noRoom() async throws {
            let (overlay, panel, opened) = try await open(.article)
            defer { overlay.close() }
            #expect(overlay.sidePanelView == nil)
            // Three points of text between two lines as wide as the picture.
            let wide = opened.images[0].size.width
            let boxes = [CGRect(x: 0, y: 0, width: wide, height: 60), CGRect(x: 40, y: 62, width: 300, height: 6), CGRect(x: 0, y: 70, width: wide, height: 60)]
            var snapshot = opened
            snapshot.blocks = boxes.enumerated().map { id, box in
                BlockState(
                    block: TextBlock(id: id, image: 0, lines: [TextLine(text: "글자", box: box)], text: "글자", box: box),
                    status: .translated("Letters \(id)", .apple))
            }
            overlay.show(snapshot)
            let canvas = try #require(panel.contentView?.subviews.compactMap { $0 as? TranslationCanvas }.first)
            #expect(canvas.plan.map(\.id).sorted() == [0, 2])
            #expect(overlay.sidePanelView != nil)
            #expect(overlay.sidePanel.list.rows.contains { $0.translation == "Letters 1" })
        }

        @Test("clicks and scrolling on the side panel don't close the overlay")
        func panelMouse() async throws {
            let (overlay, panel, _) = try await open(.article, style: .sidePanel, isWholeDisplay: true)
            defer { overlay.close() }
            let list = try #require(overlay.sidePanelView), root = try #require(panel.contentView)
            func click(_ point: CGPoint) throws -> NSEvent {
                try #require(
                    NSEvent.mouseEvent(
                        with: .leftMouseDown, location: root.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            root.mouseDown(with: try click(CGPoint(x: list.frame.midX, y: list.frame.midY)))
            #expect(overlay.isVisible)
            root.mouseDown(with: try click(CGPoint(x: 5, y: root.bounds.maxY - 5)))
            #expect(!overlay.isVisible)
        }

        @Test("choosing a window with the keyboard")
        func windowMode() {
            let selector = AreaSelector()
            let windows = [
                ScreenWindow(id: 1, frame: CGRect(x: 0, y: 0, width: 300, height: 300), app: "one"),
                ScreenWindow(id: 2, frame: CGRect(x: 200, y: 0, width: 300, height: 300), app: "two"),
            ]
            selector.pickWindows(true, among: windows)
            selector.hovered(over: CGPoint(x: 400, y: 100))
            #expect(selector.window?.id == 2)
            selector.stepWindow(forward: true)
            #expect(selector.window?.id == 1)
            // Dragging means nothing here.
            selector.began(at: CGPoint(x: 10, y: 10))
            selector.moved(to: CGPoint(x: 100, y: 100))
            #expect(selector.selection == nil && selector.window?.id == 1)
            selector.pickWindows(false)
            #expect(selector.window == nil)
        }

        @Test("the list of windows leaves out what is no window")
        func windowList() {
            func window(_ id: Int, _ layer: Int, _ frame: CGRect, process: Int = 7, alpha: Double = 1) -> [String: Any] {
                [
                    kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: process),
                    kCGWindowLayer as String: NSNumber(value: layer), kCGWindowAlpha as String: NSNumber(value: alpha),
                    kCGWindowBounds as String: frame.dictionaryRepresentation,
                ]
            }
            let whole = CGRect(x: 0, y: 0, width: 1440, height: 900), small = CGRect(x: 100, y: 50, width: 300, height: 200)
            let found = ScreenWindowList.parse(
                [
                    window(1, 101, small), window(2, 25, small), window(3, 24, whole), window(4, 20, whole), window(5, 3, whole),
                    window(6, 0, whole), window(7, 0, small, process: 1), window(8, 0, small, alpha: 0), window(9, 3, small),
                    window(10, -1, whole),
                ], displays: [whole], mainHeight: 900, ourselves: 1, app: { _ in "app" })
            #expect(found.map(\.id) == [1, 2, 6, 9])
            // The menu bar's icons have text, but nobody picks one as a window.
            #expect(found.map(\.canBePicked) == [true, false, true, true])
            #expect(found.map(\.isNormal) == [false, false, true, false])
            #expect(found.first?.frame == CGRect(x: 100, y: 650, width: 300, height: 200))
        }

        @Test("a window is cut out of the picture unless something covers it")
        func cutting() throws {
            let display = DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 360, height: 200), scale: 2)
            let shot = CapturedImage(source: FakePixels(width: 720, height: 400), placement: ImagePlacement(display: display))
            let one = ScreenWindow(id: 1, frame: CGRect(x: 10, y: 20, width: 100, height: 100), app: "one")
            let two = ScreenWindow(id: 2, frame: CGRect(x: 50, y: 20, width: 100, height: 100), app: "two")
            let out = ScreenWindow(id: 3, frame: CGRect(x: 300, y: 20, width: 100, height: 100), app: "three")
            let part = try #require(TranslationController.part(of: one, in: [shot], windows: [one, two, out]))
            #expect(part.size == CGSize(width: 200, height: 200))
            #expect(part.placement.local(CGRect(x: 0, y: 0, width: 2, height: 2)).origin == CGPoint(x: 10, y: 80))
            #expect(TranslationController.part(of: two, in: [shot], windows: [one, two, out]) == nil)
            #expect(TranslationController.part(of: out, in: [shot], windows: [one, two, out]) == nil)
        }

        @Test("rules for one app read well in settings")
        func rules() {
            #expect(AppRule(app: "a", isNeverTranslated: true).summary == "Never translated")
            #expect(AppRule(app: "a", source: .japanese, style: .sidePanel).summary == "Always Japanese, in a side panel")
            #expect(AppRule(app: "a", style: .inPlace).summary == "On top of the text")
            #expect(AppNames.name(of: "app.overgloss.does.not.exist") == "app.overgloss.does.not.exist")
        }

        @Test("two shortcuts can't be the same, and keys that one action gives up go to another")
        func shortcuts() throws {
            let name = "app.overgloss.tests.shortcuts"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let model = AppModel(store: SettingsStore(defaults: defaults), engine: FakeEngine())
            model.settings.windowShortcut = model.settings.areaShortcut
            model.registerShortcuts()
            defer { model.pauseShortcuts() }
            #expect(Array(model.shortcutProblems.keys) == [.window])
            // The first action comes first in line, and takes what the last one had.
            model.settings.windowShortcut = nil
            let last = model.settings[.stopLive]
            model.settings[.stopLive] = nil
            model.settings[.area] = last
            #expect(model.shortcutProblems.isEmpty)
            var swapped = model.settings
            swapped[.lastArea] = model.settings[.live]
            swapped[.live] = model.settings[.lastArea]
            model.settings = swapped
            #expect(model.shortcutProblems.isEmpty)
        }
    }
}
