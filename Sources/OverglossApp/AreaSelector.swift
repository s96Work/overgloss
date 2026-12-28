import AppKit
import OverglossCore
import OverglossMac
import SwiftUI

/// Lets the user pick an area or a window on the frozen picture of every display.
@MainActor
final class AreaSelector {
    enum Outcome: Equatable {
        /// In global points, origin bottom left. Can span displays.
        case area(CGRect)
        case display(UInt32)
        case window(ScreenWindow)
    }

    private var panels: [OverlayPanel] = []
    private var views: [AreaSelectionView] = []
    private var answer: CheckedContinuation<Outcome?, Never>?
    private var anchor: CGPoint?
    private var windows: [ScreenWindow] = []
    /// Space switches between dragging an area and clicking a window.
    private(set) var isPickingWindow = false
    private(set) var selection: CGRect? {
        didSet { views.forEach { $0.show(selection) } }
    }
    private(set) var window: ScreenWindow? {
        didSet { if window != oldValue { views.forEach { $0.show(window?.frame, isWindow: true) } } }
    }

    /// `windows` are the ones on the pictures, front first. Returns nil when the user cancelled.
    func select(on shots: [CapturedImage], windows: [ScreenWindow] = []) async -> Outcome? {
        close()
        self.windows = windows
        for shot in shots {
            guard let screen = DisplayList.screen(shot.placement.display.id),
                let pixels = shot.source as? CGImagePixels
            else { continue }
            let view = AreaSelectionView(image: pixels.image, display: shot.placement.display, selector: self)
            let panel = OverlayPanel(screen: screen, content: view)
            panel.onCancel = { [weak self] in self?.finish(nil) }
            panels.append(panel)
            views.append(view)
        }
        guard !panels.isEmpty else { return nil }
        panels.forEach { $0.orderFrontRegardless() }
        let pointer = DisplayList.underPointer
        let index = views.firstIndex { $0.display.id == pointer } ?? 0
        panels[index].makeKeyAndOrderFront(nil)
        panels[index].makeFirstResponder(views[index])
        NSCursor.crosshair.set()
        announce(AreaSelectionView.instructions)
        return await withCheckedContinuation { answer = $0 }
    }

    func close() { finish(nil) }

    private func finish(_ outcome: Outcome?) {
        let waiting = answer
        answer = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
        views = []
        anchor = nil
        selection = nil
        window = nil
        windows = []
        isPickingWindow = false
        if waiting != nil { NSCursor.arrow.set() }
        waiting?.resume(returning: outcome)
    }

    // MARK: - Mouse, in global points

    func hovered(over point: CGPoint) {
        if isPickingWindow { window = WindowPicker.window(at: point, in: windows) }
    }

    func began(at point: CGPoint) {
        guard !isPickingWindow else { return hovered(over: point) }
        anchor = point
        selection = CGRect(origin: point, size: .zero)
    }

    func moved(to point: CGPoint) {
        guard let anchor else { return }
        selection = CGRect(
            x: min(anchor.x, point.x), y: min(anchor.y, point.y), width: abs(point.x - anchor.x),
            height: abs(point.y - anchor.y))
    }

    func ended() {
        if isPickingWindow {
            if let window { finish(.window(window)) }
            return
        }
        anchor = nil
        guard let area = selection, area.width >= SelectionPlanner.minimumSide, area.height >= SelectionPlanner.minimumSide
        else {
            selection = nil
            return
        }
        finish(.area(area))
    }

    // MARK: - Keys

    /// Returns whether the key means something here.
    func handle(_ event: NSEvent, on display: DisplayGeometry) -> Bool {
        let step: CGFloat = event.modifierFlags.contains(.option) ? 1 : 10
        let resizes = event.modifierFlags.contains(.shift)
        if event.charactersIgnoringModifiers == " " {
            pickWindows(!isPickingWindow)
            return true
        }
        if isPickingWindow { return handleWindowKey(event) }
        switch event.specialKey {
        case .carriageReturn?, .enter?, .newline?:
            if let area = selection { finish(.area(area)) } else { finish(.display(display.id)) }
        case .leftArrow?: change(-step, 0, resizes, display)
        case .rightArrow?: change(step, 0, resizes, display)
        case .upArrow?: change(0, step, resizes, display)
        case .downArrow?: change(0, -step, resizes, display)
        default: return false
        }
        return true
    }

    /// `windows` replaces the list, for tests.
    func pickWindows(_ isOn: Bool, among windows: [ScreenWindow]? = nil) {
        if let windows { self.windows = windows }
        anchor = nil
        selection = nil
        window = nil
        isPickingWindow = isOn
        views.forEach { $0.isPickingWindow = isOn }
        guard isOn else { return announce(AreaSelectionView.instructions) }
        hovered(over: NSEvent.mouseLocation)
        announce(tr("Choose a window. Arrow keys go through them, Return translates."))
    }

    private func handleWindowKey(_ event: NSEvent) -> Bool {
        switch event.specialKey {
        case .carriageReturn?, .enter?, .newline?:
            if let window { finish(.window(window)) } else { NSSound.beep() }
        case .rightArrow?, .downArrow?, .tab?: stepWindow(forward: true)
        case .leftArrow?, .upArrow?, .backTab?: stepWindow(forward: false)
        default: return false
        }
        return true
    }

    func stepWindow(forward: Bool) {
        window = WindowPicker.next(after: window?.id, forward: forward, in: windows)
        guard let window, let index = windows.firstIndex(of: window) else { return }
        announce(tr("\(window.app.map(AppNames.name) ?? tr("Window")), \(index + 1) of \(windows.count)"))
    }

    /// Moves the area, or its bottom right corner with Shift.
    private func change(_ dx: CGFloat, _ dy: CGFloat, _ resizes: Bool, _ display: DisplayGeometry) {
        guard let area = selection else {
            let size = CGSize(width: 480, height: 200), frame = display.frame
            selection = CGRect(
                x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
            announceSelection()
            return
        }
        var next = area
        if resizes {
            next.size.width = max(20, area.width + dx)
            next.size.height = max(20, area.height - dy)
            next.origin.y = area.maxY - next.height
        } else {
            next = area.offsetBy(dx: dx, dy: dy)
        }
        let visible = next.intersection(display.frame)
        guard !visible.isNull, visible.width >= 20, visible.height >= 20 else { return }
        selection = visible
        announceSelection()
    }

    private func announceSelection() {
        guard let selection else { return }
        announce(tr("Area \(Int(selection.width)) by \(Int(selection.height))"))
    }
}

/// The frozen, dimmed picture of one display, with the selected area clear.
@MainActor
final class AreaSelectionView: NSView {
    static let instructions =
        tr("Drag over the text, or press Space to choose a window. Arrow keys place an area, Shift and arrow keys resize it, Return translates it or the whole display, Escape cancels.")

    let display: DisplayGeometry
    private weak var selector: AreaSelector?
    private let dim = CAShapeLayer()
    private let border = CAShapeLayer()
    private var hint: PassiveHostingView<SelectionHint>?
    var isPickingWindow = false {
        didSet {
            hint?.rootView = SelectionHint(isPickingWindow: isPickingWindow)
            hint?.invalidateIntrinsicContentSize()
            window?.invalidateCursorRects(for: self)
            cursor.set()
        }
    }
    private var cursor: NSCursor { isPickingWindow ? .pointingHand : .crosshair }

    init(image: CGImage, display: DisplayGeometry, selector: AreaSelector) {
        self.display = display
        self.selector = selector
        super.init(frame: CGRect(origin: .zero, size: display.frame.size))
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        dim.fillColor = NSColor.black.withAlphaComponent(highContrast ? 0.6 : 0.35).cgColor
        dim.fillRule = .evenOdd
        border.fillColor = nil
        border.strokeColor = NSColor.white.cgColor
        border.lineWidth = highContrast ? 3 : 1.5
        for sublayer in [dim, border] {
            sublayer.frame = bounds
            layer?.addSublayer(sublayer)
        }
        show(nil)
        addHint()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(tr("Choose what to translate"))
        setAccessibilityHelp(Self.instructions)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func addHint() {
        let hint = PassiveHostingView(rootView: SelectionHint(isPickingWindow: false))
        self.hint = hint
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hint)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: centerXAnchor),
            hint.topAnchor.constraint(equalTo: topAnchor, constant: 64),
        ])
    }

    /// `selection` is in global points. A window is tinted: part of it may lie behind others.
    func show(_ selection: CGRect?, isWindow: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        border.fillColor = isWindow ? NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor : nil
        border.strokeColor = isWindow ? NSColor.controlAccentColor.cgColor : NSColor.white.cgColor
        let path = CGMutablePath()
        path.addRect(bounds)
        var hole: CGPath?
        if let selection {
            // The view and the screen both count from the bottom left.
            let local = selection.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            path.addRect(local)
            hole = CGPath(rect: local, transform: nil)
        }
        dim.path = path
        border.path = hole
        CATransaction.commit()
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // Displays without the keyboard focus get no mouse moves otherwise.
        guard trackingAreas.isEmpty else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        cursor.set()
        selector?.hovered(over: NSEvent.mouseLocation)
    }
    override func mouseDown(with event: NSEvent) { selector?.began(at: NSEvent.mouseLocation) }
    override func mouseDragged(with event: NSEvent) { selector?.moved(to: NSEvent.mouseLocation) }
    override func mouseUp(with event: NSEvent) { selector?.ended() }
    override func rightMouseDown(with event: NSEvent) { selector?.close() }
    override func keyDown(with event: NSEvent) {
        if selector?.handle(event, on: display) == true { return }
        interpretKeyEvents([event])  // Escape arrives as cancelOperation.
    }
    override func cancelOperation(_ sender: Any?) { selector?.close() }
}

private struct SelectionHint: View {
    let isPickingWindow: Bool

    var body: some View {
        HStack(spacing: 14) {
            Text(isPickingWindow ? tr("Click a window") : tr("Drag over the text"))
            Label(isPickingWindow ? tr("Drag instead") : tr("Window"), systemImage: "space")
            if !isPickingWindow { Label(tr("Whole display"), systemImage: "return") }
            Label(tr("Cancel"), systemImage: "escape")
        }
        .font(.callout)
        // The view around it may still have the other mode's width.
        .fixedSize()
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .floating(Capsule())
        .accessibilityHidden(true)
    }
}

/// Shows SwiftUI content that never gets in the way of the mouse.
final class PassiveHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
