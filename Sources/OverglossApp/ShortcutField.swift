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
        private var isRecording = false

        init() {
            super.init(frame: .zero)
            bezelStyle = .rounded
            setButtonType(.momentaryPushIn)
            target = self
            action = #selector(start)
            toolTip = "Click, then press the new shortcut. Delete removes it, Esc keeps the old one."
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override var acceptsFirstResponder: Bool { true }

        override var intrinsicContentSize: NSSize {
            NSSize(width: max(130, super.intrinsicContentSize.width), height: super.intrinsicContentSize.height)
        }

        func refresh() {
            title = isRecording ? "Press keys…" : shortcut?.displayText ?? "None"
            setAccessibilityLabel(name)
            setAccessibilityValue(title)
        }

        @objc private func start() {
            guard !isRecording, window?.makeFirstResponder(self) == true else { return }
            isRecording = true
            began()
            refresh()
        }

        private func stop(_ new: Shortcut?, changed: Bool) {
            guard isRecording else { return }
            isRecording = false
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

/// The recorder with its name and any problem below it.
struct ShortcutRow: View {
    let model: AppModel
    let slot: AppModel.ShortcutSlot

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(slot.title) {
                ShortcutField(title: slot.title, shortcut: model.shortcut(slot)) {
                    model.pauseShortcuts()
                } ended: { shortcut, changed in
                    if changed { model.setShortcut(shortcut, for: slot) }
                    model.registerShortcuts()
                }
                .fixedSize()
            }
            if let problem = model.shortcutProblems[slot] {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            }
        }
    }
}
