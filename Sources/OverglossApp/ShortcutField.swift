import AppKit
import OverglossCore
import OverglossMac
import SwiftUI

/// A button that records the next key combination.
struct ShortcutField: NSViewRepresentable {
    let title: String
    let shortcut: Shortcut?
    /// Called when recording starts, so that the global shortcuts can pause.
    let began: () -> Void
    /// Called once per recording. `changed` is false when it was given up.
    let ended: (_ shortcut: Shortcut?, _ changed: Bool) -> Void

    func makeNSView(context: Context) -> RecorderButton { RecorderButton() }

    func updateNSView(_ view: RecorderButton, context: Context) {
        view.began = began
        view.ended = ended
        view.shortcut = shortcut
        view.name = title
        view.refresh()
    }

    @MainActor
    final class RecorderButton: NSButton {
        var began: () -> Void = {}
        var ended: (Shortcut?, Bool) -> Void = { _, _ in }
        var shortcut: Shortcut?
        var name = ""
        private(set) var isRecording = false
        private var windowObserver: NSObjectProtocol?

        init() {
            super.init(frame: .zero)
            bezelStyle = .rounded
            setButtonType(.momentaryPushIn)
            target = self
            action = #selector(start)
            toolTip = tr("Click, then press the new shortcut. Delete removes it, Esc keeps the old one.")
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override var acceptsFirstResponder: Bool { true }

        override var intrinsicContentSize: NSSize {
            NSSize(width: max(130, super.intrinsicContentSize.width), height: super.intrinsicContentSize.height)
        }

        func refresh() {
            title = isRecording ? tr("Press keys…") : shortcut?.displayText ?? tr("None")
            setAccessibilityLabel(name)
            setAccessibilityValue(title)
        }

        @objc func start() {
            guard !isRecording, let window, window.makeFirstResponder(self) else { return }
            isRecording = true
            began()
            refresh()
            // Closing the window or going to another app doesn't take the focus away from the button.
            // The global shortcuts would stay off.
            windowObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.stop(nil, changed: false) } }
        }

        private func stop(_ new: Shortcut?, changed: Bool) {
            guard isRecording else { return }
            isRecording = false
            if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
            windowObserver = nil
            ended(new, changed)
            refresh()
        }

        override func keyDown(with event: NSEvent) {
            if isRecording { record(event) } else { super.keyDown(with: event) }
        }

        // Combinations with Command arrive here first.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard isRecording else { return super.performKeyEquivalent(with: event) }
            record(event)
            return true
        }

        override func resignFirstResponder() -> Bool {
            stop(nil, changed: false)
            return super.resignFirstResponder()
        }

        /// The step or tab with this button went away.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            guard newWindow == nil, isRecording else { return }
            // Not now: SwiftUI is in the middle of an update.
            DispatchQueue.main.async { self.stop(nil, changed: false) }
        }

        private func record(_ event: NSEvent) {
            let new = Shortcut(event: event)
            if new.modifiers.isEmpty, event.specialKey == .delete || event.specialKey == .deleteForward
                || event.keyCode == 51
            {
                stop(nil, changed: true)
            } else if new.modifiers.isEmpty, event.keyCode == 53 {
                stop(nil, changed: false)
            } else if new.isUsable {
                stop(new, changed: true)
            } else {
                NSSound.beep()
            }
        }
    }
}

extension ShortcutAction {
    /// What setup shows. The others are in Settings.
    static let first: [ShortcutAction] = [.area, .display, .window]

    var title: String {
        switch self {
        case .area: tr("Translate an area")
        case .lastArea: tr("Translate the last area again")
        case .display: tr("Translate the display")
        case .window: tr("Translate the front window")
        case .live: tr("Start or pause a live area")
        case .stopLive: tr("Stop the live area")
        }
    }
}

/// The recorder with its name and any problem below it.
struct ShortcutRow: View {
    let model: AppModel
    let action: ShortcutAction

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(action.title) {
                ShortcutField(title: action.title, shortcut: model.settings[action]) {
                    model.pauseShortcuts()
                } ended: { shortcut, changed in
                    if changed { model.settings[action] = shortcut }
                    model.registerShortcuts()
                }
                .fixedSize()
            }
            if let problem = model.shortcutProblems[action] {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            }
        }
    }
}
