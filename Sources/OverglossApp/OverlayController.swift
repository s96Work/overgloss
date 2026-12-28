import AppKit
import OverglossCore
import OverglossMac
import SwiftUI

/// Shows a job's result over the screen, and decides when it goes away.
@MainActor
final class OverlayController {
    struct Actions {
        let retry: () -> Void
        let download: (LanguagePair) -> Void
        var downloadModel: () -> Void = {}
        var useSmallerModel: () -> Void = {}
        var downloadReadingData: (LanguageTag) -> Void = { _ in }
        var addLanguage: () -> Void = {}
        var useNow: (EngineID) -> Void = { _ in }
        let correctSource: (SourceCorrection) -> Void
        let changeTarget: (LanguageTag) -> Void
        let openPermission: () -> Void
        let dismissed: () -> Void
        var pickContent: () -> Void = {}
        var translateOnThisMac: () -> Void = {}
        var openCloudSettings: () -> Void = {}
        var useCheaperCloudModel: () -> Void = {}
        var openAppRules: () -> Void = {}
    }

    private struct Screenful {
        let panel: OverlayPanel
        let root: OverlayRootView
        let canvas: TranslationCanvas?
        let display: DisplayGeometry
    }

    let speech: ReadAloudModel
    let toolbar: ToolbarModel
    let sidePanel: SidePanelModel
    private(set) var sidePanelView: SidePanelHost?
    private(set) var style = DisplayStyle.inPlace
    /// What the user wants with the side panel. Nil until they said something.
    private var wantsSidePanel: Bool?
    private var peekKey = PeekKey()
    private var isPeekLocked = false
    private let actions: Actions
    private var screens: [Screenful] = []
    private(set) var toolbarView: ToolbarHost?
    private var snapshot: JobSnapshot?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []

    init(actions: Actions, speaker: any Speaking = SystemSpeaker()) {
        self.actions = actions
        speech = ReadAloudModel(speaker: speaker)
        toolbar = ToolbarModel(speech: speech)
        sidePanel = SidePanelModel(speech: speech)
        sidePanel.onSelect = { [weak self] ids in self?.screens.forEach { $0.canvas?.marked = ids } }
    }

    var isVisible: Bool { !screens.isEmpty }

    /// Opens over the pictures' displays. `isWholeDisplay` lets a click anywhere close it.
    func open(_ images: [CapturedImage], isWholeDisplay: Bool, style: DisplayStyle = .inPlace) {
        close()
        self.style = style
        // A display appears once, even if it had two pictures.
        for (index, image) in images.enumerated() {
            guard let screen = DisplayList.screen(image.placement.display.id) else { continue }
            let canvas = TranslationCanvas(image: image, index: index)
            canvas.onCopy = { [weak self] in self?.copy($0) }
            canvas.isReading = { [weak self] in self?.speech.isReading == true }
            canvas.onRead = { [weak self] in self?.read(block: $0, original: $1) }
            add(screen, canvas: canvas, display: image.placement.display, isWholeDisplay: isWholeDisplay)
        }
        finishOpening()
        updateSidePanel()
    }

    /// Only a message, for example when nothing could be captured.
    func open(message problem: OverglossError) {
        close()
        guard let id = DisplayList.underPointer, let screen = DisplayList.screen(id) else { return }
        let display = DisplayGeometry(id: id, frame: screen.frame, scale: screen.backingScaleFactor)
        add(screen, canvas: nil, display: display, isWholeDisplay: false)
        toolbar.show(problem)
        finishOpening()
        announce(problem.userMessage)
    }

    private func add(_ screen: NSScreen, canvas: TranslationCanvas?, display: DisplayGeometry, isWholeDisplay: Bool) {
        let root = OverlayRootView(canvas: canvas, closesOnClick: isWholeDisplay)
        root.onDismiss = { [weak self] in self?.dismiss() }
        let panel = OverlayPanel(screen: screen, content: root)
        panel.onCancel = { [weak self] in self?.cancel() }
        panel.onKeyEquivalent = { [weak self] in self?.handleKey($0) ?? false }
        panel.onKeyDown = { [weak self] in self?.goToRows($0) ?? false }
        panel.onModifiers = { [weak self] in self?.modifiersChanged($0) }
        screens.append(Screenful(panel: panel, root: root, canvas: canvas, display: display))
    }

    private func finishOpening() {
        guard let host = screens.first else { return }
        let view = ToolbarHost(rootView: ToolbarView(model: toolbar, perform: { [weak self] in self?.perform($0) }))
        view.sizingOptions = .intrinsicContentSize
        view.onResize = { [weak self] in self?.placeToolbar() }
        host.root.addSubview(view)
        toolbarView = view
        placeToolbar()
        reveal()
    }

    /// Hides everything while another window needs the screen. `reveal` brings it back.
    func hide() {
        speech.stop()
        stopWatching()
        screens.forEach { $0.panel.orderOut(nil) }
    }

    func reveal() {
        screens.forEach { $0.panel.orderFrontRegardless() }
        screens.first?.panel.makeKeyAndOrderFront(nil)
        screens.first.map { _ = $0.panel.makeFirstResponder($0.root) }
        peekKey = PeekKey(isOptionDown: NSEvent.modifierFlags.contains(.option))
        updatePeek()
        watch()
    }

    func show(_ snapshot: JobSnapshot) {
        let wasFinished = self.snapshot?.generation == snapshot.generation && self.snapshot?.phase.isFinished == true
        // Another language or a new picture: what is being read is no longer what is shown.
        if self.snapshot?.generation != snapshot.generation { speech.stop() }
        self.snapshot = snapshot
        screens.forEach { $0.canvas?.show(snapshot) }
        toolbar.show(snapshot)
        sidePanel.show(snapshot)
        updateSidePanel()
        if snapshot.phase.isFinished, !wasFinished { announce(toolbar.spokenResult) }
    }

    func close() {
        speech.stop()
        stopWatching()
        screens.forEach { $0.panel.orderOut(nil) }
        screens = []
        toolbarView = nil
        sidePanelView = nil
        snapshot = nil
        wantsSidePanel = nil
        isPeekLocked = false
        peekKey = PeekKey()
        style = .inPlace
        toolbar.reset()
        sidePanel.reset()
    }

    private func dismiss() {
        guard isVisible else { return }
        close()
        actions.dismissed()
    }

    /// Escape. It stops reading aloud, then clears the search, then closes.
    private func cancel() {
        if speech.isReading {
            speech.stop()
        } else if sidePanelView != nil, !sidePanel.query.isEmpty {
            sidePanel.query = ""
        } else {
            dismiss()
        }
    }

    // MARK: - Toolbar

    /// The toolbar changes size with its text, so this runs after every change.
    private func placeToolbar() {
        guard let view = toolbarView, let host = screens.first else { return }
        view.layoutSubtreeIfNeeded()
        let canvas = CGRect(origin: .zero, size: host.display.frame.size)
        let middle = CGRect(x: canvas.midX, y: canvas.midY - 40, width: 0, height: 0)
        let area = host.canvas?.usedArea ?? middle
        // Below the menu bar and above the Dock.
        var usable = canvas
        if let screen = DisplayList.screen(host.display.id) {
            let visible = screen.visibleFrame, full = screen.frame
            usable = CGRect(
                x: visible.minX - full.minX, y: full.maxY - visible.maxY, width: visible.width, height: visible.height)
        }
        let frame = ToolbarPlacement.frame(size: view.fittingSize, beside: area, in: usable)
        if view.frame != frame { view.frame = frame }
        if let list = sidePanelView {
            let place = SidePanelPlacement.frame(beside: area, toolbar: frame, in: usable)
            if list.frame != place { list.frame = place }
        }
    }

    // MARK: - Side panel

    /// Open when the user or the app's rule says so, or when a translation had no room.
    private var needsSidePanel: Bool {
        guard let snapshot, snapshot.blocks.contains(where: { $0.status != .original }) else { return false }
        if let wantsSidePanel { return wantsSidePanel }
        if style == .sidePanel { return true }
        return snapshot.phase.isFinished && screens.contains { $0.canvas?.cutBlocks.isEmpty == false }
    }

    private func updateSidePanel() {
        let isOpen = needsSidePanel
        toolbar.hasSidePanel = isOpen
        // With the list closed, the translations have to be somewhere.
        let isListOnly = style == .sidePanel && (isOpen || wantsSidePanel == nil)
        screens.forEach { $0.canvas?.showsTranslations = !isListOnly }
        if isOpen, sidePanelView == nil, let host = screens.first {
            let view = SidePanelHost(rootView: SidePanelView(model: sidePanel) { [weak self] in self?.perform($0) })
            view.sizingOptions = []
            host.root.addSubview(view)
            sidePanelView = view
        } else if !isOpen, let view = sidePanelView {
            sidePanel.closed()
            view.removeFromSuperview()
            sidePanelView = nil
            screens.first.map { _ = $0.panel.makeFirstResponder($0.root) }
        }
        placeToolbar()
    }

    func change(style: DisplayStyle) {
        self.style = style
        wantsSidePanel = nil
        updateSidePanel()
    }

    private func setSidePanel(_ isOpen: Bool) {
        wantsSidePanel = isOpen
        updateSidePanel()
    }

    private func perform(_ action: SidePanelView.Action) {
        switch action {
        case .close: setSidePanel(false)
        case .copy(let text): copy(text)
        case .read(let original): read(original: original)
        case .readRow(let id, let original): read(block: id, original: original)
        }
    }

    // MARK: - Reading aloud

    /// The chosen or found rows of the side panel, or everything. A second time stops it.
    private func read(original: Bool) {
        speech.toggle(isListNarrowed ? sidePanel.parts(original: original) : sidePanel.list.parts(of: [], original: original))
    }

    private func read(block id: Int, original: Bool) { speech.toggle(sidePanel.list.parts(of: [id], original: original)) }

    // MARK: - Seeing the original

    private func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        let others = !flags.isDisjoint(with: [.command, .control, .shift])
        peekKey.changed(isOptionDown: flags.contains(.option), withOthers: others)
        updatePeek()
    }

    private func updatePeek() {
        // The button locks the view of the original; holding the key then shows the translation again.
        let isPeeking = peekKey.isPeeking != isPeekLocked
        toolbar.isPeeking = isPeekLocked
        screens.forEach { $0.canvas?.isPeeking = isPeeking }
    }

    private func perform(_ action: ToolbarView.Action) {
        switch action {
        case .close: dismiss()
        case .copyTranslation: copyTranslation()
        case .copyOriginal: copyOriginal()
        case .read(let original): read(original: original)
        case .changeTarget(let language): actions.changeTarget(language)
        case .correctSource(let correction): actions.correctSource(correction)
        case .retry: actions.retry()
        case .openPermission: actions.openPermission()
        case .pickContent: actions.pickContent()
        case .openAppRules: actions.openAppRules()
        case .translateOnThisMac: actions.translateOnThisMac()
        case .openCloudSettings: actions.openCloudSettings()
        case .useCheaperCloudModel: actions.useCheaperCloudModel()
        case .toggleSidePanel: setSidePanel(!toolbar.hasSidePanel)
        case .togglePeek:
            isPeekLocked.toggle()
            updatePeek()
            announce(isPeekLocked ? tr("Showing the original") : tr("Showing the translation"))
        case .download(let pair): actions.download(pair)
        case .downloadModel: actions.downloadModel()
        case .useSmallerModel: actions.useSmallerModel()
        case .downloadReadingData(let language): actions.downloadReadingData(language)
        case .addLanguage: actions.addLanguage()
        case .useNow(let engine): actions.useNow(engine)
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        switch (event.charactersIgnoringModifiers?.lowercased(), flags) {
        case ("c", .command): copyTranslation()
        case ("c", [.command, .shift]): copyOriginal()
        case ("r", .command), ("r", [.command, .shift]):
            guard toolbar.canCopy || speech.isReading else { return false }
            read(original: flags.contains(.shift))
        case ("w", .command): dismiss()
        case ("f", .command):
            guard toolbar.canCopy else { return false }
            setSidePanel(true)
            sidePanel.search()
        // While a word is being composed, in Japanese for example, Escape belongs to the input method.
        case ("\u{1B}", []):
            guard searchEditor?.hasMarkedText() != true else { return false }
            cancel()
        default: return false
        }
        return true
    }

    /// The search field's editor, while the cursor is there.
    private var searchEditor: NSTextView? { screens.first?.panel.firstResponder as? NSTextView }

    /// The down arrow leads from the search field into the rows it found.
    private func goToRows(_ event: NSEvent) -> Bool {
        guard event.specialKey == .downArrow, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
            let editor = searchEditor, !editor.hasMarkedText(), !sidePanel.visible.isEmpty
        else { return false }
        sidePanel.goToRows()
        return true
    }

    private func copyTranslation() {
        guard let snapshot, toolbar.canCopy, !copySearchText() else { return }
        copy(isListNarrowed ? sidePanel.text(original: false) : snapshot.translatedText)
    }

    private func copyOriginal() {
        guard let snapshot, !snapshot.blocks.isEmpty else { return }
        copy(isListNarrowed ? sidePanel.text(original: true) : snapshot.originalText)
    }

    /// Rows were chosen or searched for, so copying is about those.
    private var isListNarrowed: Bool { sidePanelView != nil && (!sidePanel.selection.isEmpty || !sidePanel.query.isEmpty) }

    /// While typing in the search field, ⌘C is about the marked part of it.
    private func copySearchText() -> Bool {
        guard let editor = searchEditor, editor.selectedRange().length > 0,
            let part = Range(editor.selectedRange(), in: editor.string)
        else { return false }
        copy(String(editor.string[part]))
        return true
    }

    private func copy(_ text: String) {
        // A search that found nothing must not empty the clipboard.
        guard !text.isEmpty else { return NSSound.beep() }
        LocalPasteboard.copy(text)
        toolbar.confirmCopy()
        announce(tr("Copied"))
    }

    // MARK: - Closing by itself

    /// Clicks and scrolls elsewhere, another app, another Space or another display setup end the overlay.
    /// Mouse monitors need no permission.
    private func watch() {
        stopWatching()
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }) {
            monitors.append(monitor)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(
            workspace.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let isOurs = app?.processIdentifier == ProcessInfo.processInfo.processIdentifier
                if !isOurs { MainActor.assumeIsolated { self?.dismiss() } }
            })
        observers.append(
            workspace.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.dismiss() } })
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.dismiss() } })
    }

    private func stopWatching() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
    }
}

/// SwiftUI may lay the toolbar out a moment after its text changed, so it says when its size did.
@MainActor
final class ToolbarHost: NSHostingView<ToolbarView> {
    var onResize: () -> Void = {}
    private var isWaiting = false

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        guard !isWaiting else { return }
        isWaiting = true
        DispatchQueue.main.async { [weak self] in
            self?.isWaiting = false
            self?.onResize()
        }
    }
}

/// Holds the canvas and the toolbar. Its empty parts are transparent, so clicks there
/// reach the app below and close the overlay through the mouse monitor.
@MainActor
final class OverlayRootView: FlippedView {
    var onDismiss: () -> Void = {}
    private let closesOnClick: Bool

    init(canvas: TranslationCanvas?, closesOnClick: Bool) {
        self.closesOnClick = closesOnClick
        super.init(frame: canvas?.frame ?? .zero)
        if let canvas { addSubview(canvas) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if closesOnClick, !isOnPanel(event) { onDismiss() } }
    override func scrollWheel(with event: NSEvent) { if !isOnPanel(event) { onDismiss() } }
    override func insertTab(_ sender: Any?) { window?.selectNextKeyView(sender) }
    override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(sender) }

    /// The toolbar and the side panel pass on what they have no use for.
    private func isOnPanel(_ event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        return subviews.contains { !($0 is TranslationCanvas) && $0.frame.contains(point) }
    }
    /// Also reached from the search field while someone types there.
    override func cancelOperation(_ sender: Any?) { window?.cancelOperation(sender) }
    override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
}
