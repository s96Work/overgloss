import AppKit

/// A transparent panel over one display. It takes keys without activating our app,
/// so the app underneath keeps its focus and its look.
final class OverlayPanel: NSPanel {
    var onCancel: () -> Void = {}
    /// Returns true when it used the key.
    var onKeyEquivalent: (NSEvent) -> Bool = { _ in false }

    /// Gets every key before the view with the focus does. Returns true when it used the key.
    var onKeyDown: (NSEvent) -> Bool = { _ in false }

    /// Called when a modifier key goes down or up.
    var onModifiers: (NSEvent.ModifierFlags) -> Void = { _ in }

    init(screen: NSScreen, content: NSView) {
        super.init(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above the menu bar, the Dock and full-screen apps, but below menus. Ours have to open in front of it.
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        // Transient: hidden in Mission Control, where it would lie over the windows to choose from.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // Our app is never the active one here, and without this no tooltip would show: neither the
        // full text of a cut translation nor what a button does.
        allowsToolTipsWhenApplicationIsInactive = true
        // macOS saves pictures of windows it may restore later.
        isRestorable = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        content.frame = NSRect(origin: .zero, size: screen.frame.size)
        content.autoresizingMask = [.width, .height]
        contentView = content
        autorecalculatesKeyViewLoop = true
        setFrame(screen.frame, display: false)
    }

    // Borderless windows refuse keys unless told otherwise.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// AppKit would move the panel below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func cancelOperation(_ sender: Any?) { onCancel() }

    /// Seen here, whichever view has the focus.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { onModifiers(event.modifierFlags) }
        if event.type == .keyDown, onKeyDown(event) { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        onKeyEquivalent(event) || super.performKeyEquivalent(with: event)
    }
}

@MainActor
func announce(_ text: String) {
    NSAccessibility.post(
        element: NSApp as Any, notification: .announcementRequested,
        userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
}
