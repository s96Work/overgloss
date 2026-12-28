import AppKit
import EngineLlama
import OverglossCore
import OverglossMac

/// Live mode from the menu item to the last frame: one area at a time.
@MainActor
final class LiveController {
    /// Why it is paused. It goes on by itself once none of them is left.
    enum Pause: Hashable {
        case user, displayAsleep, screenLocked, otherUser
    }

    /// More would cost power, and nobody reads faster.
    private static let maxFPS = 4

    private let model: AppModel
    private let windows: AppWindows
    private let translation: TranslationController
    private let capture: any FrameStreaming
    private let selector = AreaSelector()
    let badge = LiveModel()
    /// The menu bar icon follows this.
    var changed: () -> Void = {}

    private var choosing: Task<Void, Never>?
    private var session: LiveSession?
    private var region: DisplayRegion?
    private(set) var canvas: LiveCanvas?
    private(set) var badgeView: LiveBadgeHost?
    private var panels: [LivePanel] = []
    private var following: Task<Void, Never>?
    private var running: Task<Void, Never>?
    private var pauses: Set<Pause> = []
    /// What ended the capture. Only a click starts it again.
    private var failure: OverglossError?
    private var latest: LiveSnapshot?
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

    var isRunning: Bool { session != nil }
    /// How much was done since the area was chosen. Counts only.
    var work: LiveWork { get async { await session?.done ?? LiveWork() } }
    var isPaused: Bool { !pauses.isEmpty || failure != nil }

    init(
        model: AppModel, windows: AppWindows, translation: TranslationController, capture: any FrameStreaming = LiveCapture()
    ) {
        self.model = model
        self.windows = windows
        self.translation = translation
        self.capture = capture
        model.languagesChanged = { [weak self] in self?.useSettings() }
        model.cleared = { [weak self] in await self?.stop()?.value }
        translation.willStart = { [weak self] in self?.stopChoosing() }
    }

    // MARK: - Starting and stopping

    /// The shortcut: starts one, then pauses it and goes on.
    func toggle() {
        if isRunning { togglePause() } else { start() }
    }

    /// The shortcut and the menu. Without a live area there is nothing to say, but an open selector goes.
    func stopByUser() {
        let wasRunning = isRunning
        stop()
        if wasRunning { announce(tr("Live area stopped.")) }
    }

    /// Lets the user drag over an area, or choose a window or a display, and follows it from then on.
    func start() {
        stop()
        translation.end()
        choosing = Task {
            do {
                let shots = try await model.capture.snapshot(.allDisplays)
                let displays = shots.map(\.placement.display)
                let open = WindowPicker.choices(ScreenWindowList.windows(), on: displays)
                guard !Task.isCancelled, let outcome = await selector.select(on: shots, windows: open), !Task.isCancelled,
                    let region = Self.region(outcome, on: displays)
                else { return }
                follow(region)
            } catch {
                let problem = OverglossError.wrapping(error, as: .captureFailed)
                guard !Task.isCancelled, problem != .cancelled else { return }
                model.log.record(.problem(code: problem.logCode))
                translation.show(problem) { [weak self] in self?.start() }
            }
        }
    }

    /// A live area is on one display: the one with most of the selection.
    static func region(_ outcome: AreaSelector.Outcome, on displays: [DisplayGeometry]) -> DisplayRegion? {
        let selection: CGRect
        switch outcome {
        case .area(let area): selection = area
        // Where the window is now. The area doesn't follow it.
        case .window(let window): selection = window.frame
        case .display(let id):
            guard let display = displays.first(where: { $0.id == id }) else { return nil }
            selection = display.frame
        }
        return SelectionPlanner.regions(for: selection, on: displays)
            .max { $0.pixels.width * $0.pixels.height < $1.pixels.width * $1.pixels.height }
    }

    func follow(_ region: DisplayRegion) {
        stop()
        guard let screen = DisplayList.screen(region.display.id) else { return }
        let area = ImagePlacement(display: region.display, origin: region.pixels.origin)
            .local(CGRect(origin: .zero, size: region.pixels.size))
        let canvas = LiveCanvas(size: screen.frame.size, area: area)
        let view = LiveBadgeHost(rootView: LiveBadge(model: badge) { [weak self] in self?.perform($0) })
        let session = model.makeLiveSession()
        self.region = region
        self.canvas = canvas
        self.session = session
        view.sizingOptions = .intrinsicContentSize
        view.onResize = { [weak self] in self?.placeBadge() }
        badgeView = view
        badge.reset()
        badge.show(nil, isPaused: false, problem: nil)
        panels = [
            LivePanel(content: canvas, frame: screen.frame, takesClicks: false),
            LivePanel(content: view, frame: CGRect(origin: screen.frame.origin, size: view.fittingSize), takesClicks: true),
        ]
        // On the screen before the capture starts, which looks for them to leave them out.
        placeBadge()
        panels.forEach { $0.orderFrontRegardless() }
        following = Task { [weak self] in
            for await snapshot in session.snapshots {
                guard !Task.isCancelled else { return }
                self?.show(snapshot)
            }
        }
        observe()
        if model.usesAI { Task { await model.ai.engine.prepare() } }
        run()
        announce(tr("Live area on. The menu bar item pauses and stops it."))
        changed()
    }

    /// Forgets the picture and the text at once. The result ends when really nothing is left.
    @discardableResult
    func stop() -> Task<Void, Never>? {
        stopChoosing()
        guard let session else { return nil }
        self.session = nil
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        following?.cancel()
        following = nil
        let ending = running
        running = nil
        ending?.cancel()
        panels.forEach { $0.orderOut(nil) }
        panels = []
        canvas = nil
        badgeView = nil
        region = nil
        latest = nil
        pauses = []
        failure = nil
        changed()
        return Task {
            await ending?.value
            await session.close()
        }
    }

    /// A one-shot translation takes the place of an open selector. A running area goes on.
    private func stopChoosing() {
        choosing?.cancel()
        choosing = nil
        selector.close()
    }

    // MARK: - Pausing

    func togglePause() {
        guard isRunning else { return }
        if failure != nil || pauses.contains(.user) {
            failure = nil
            resume(.user)
        } else {
            pause(.user)
        }
        announce(isPaused ? tr("Live area paused.") : tr("Live area on."))
    }

    func pause(_ reason: Pause) {
        guard isRunning, pauses.insert(reason).inserted else { return }
        // No capture, no text in memory, nothing on the screen but the border and the badge.
        running?.cancel()
        update()
    }

    func resume(_ reason: Pause) {
        guard isRunning else { return }
        pauses.remove(reason)
        if !isPaused { run() }
        update()
    }

    private func run() {
        guard let session, let region else { return }
        let earlier = running
        earlier?.cancel()
        running = Task { [weak self, capture, log = model.log] in
            // Two at a time would forget each other's text.
            await earlier?.value
            guard !Task.isCancelled else { return }
            let before = await session.done, started = ContinuousClock.now
            var problem: OverglossError?
            do {
                try await session.run(capture.frames(of: region, maxFPS: Self.maxFPS))
                if !Task.isCancelled { problem = .captureFailed }
            } catch {
                problem = .wrapping(error, as: .captureFailed)
            }
            let done = await session.done
            log.record(
                .live(
                    changes: done.changedFrames - before.changedFrames, readings: done.readings - before.readings,
                    translations: done.translations - before.translations,
                    milliseconds: Int((ContinuousClock.now - started) / .milliseconds(1))))
            if !Task.isCancelled, let problem { self?.ended(with: problem) }
        }
    }

    /// The capture ended by itself.
    private func ended(with problem: OverglossError) {
        // The user stopped it in the menu bar.
        guard problem != .cancelled else {
            stop()
            return
        }
        model.log.record(.problem(code: problem.logCode))
        // A display that goes to sleep can end the capture before macOS tells us why.
        if pauses.isEmpty { failure = problem }
        update()
    }

    /// The Mac sleeps, locks or changes its displays.
    private func observe() {
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ work: @escaping @MainActor (LiveController) -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { work(self) } }
            }
            observers.append((center, token))
        }
        let workspace = NSWorkspace.shared.notificationCenter, system = DistributedNotificationCenter.default()
        on(workspace, NSWorkspace.screensDidSleepNotification) { $0.pause(.displayAsleep) }
        on(workspace, NSWorkspace.screensDidWakeNotification) { $0.wake(.displayAsleep) }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.pause(.otherUser) }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.wake(.otherUser) }
        on(system, Notification.Name("com.apple.screenIsLocked")) { $0.pause(.screenLocked) }
        on(system, Notification.Name("com.apple.screenIsUnlocked")) { $0.wake(.screenLocked) }
        on(.default, NSApplication.didChangeScreenParametersNotification) { $0.checkDisplay() }
    }

    private func wake(_ reason: Pause) {
        // What failed while the Mac went to sleep gets another chance.
        if pauses.contains(reason) { failure = nil }
        resume(reason)
    }

    /// The area is a place on one display. When that display goes or changes, nobody knows what is there now.
    private func checkDisplay() {
        guard let region else { return }
        let screen = DisplayList.screen(region.display.id)
        guard screen?.frame != region.display.frame || screen?.backingScaleFactor != region.display.scale else {
            return placeBadge()
        }
        stop()
        announce(tr("Live area stopped, because the display changed."))
    }

    // MARK: - Showing

    private func show(_ snapshot: LiveSnapshot) {
        // A translation can arrive between the pause and the moment everything is forgotten.
        guard !isPaused || snapshot.blocks.isEmpty else { return }
        latest = snapshot
        canvas?.show(snapshot)
        update()
    }

    private func update() {
        let wasPaused = badge.isPaused
        badge.show(latest, isPaused: isPaused, problem: failure)
        if badge.isPaused != wasPaused { changed() }
    }

    private func placeBadge() {
        guard let view = badgeView, let panel = panels.last, let region, let screen = DisplayList.screen(region.display.id)
        else { return }
        view.layoutSubtreeIfNeeded()
        let full = screen.frame, visible = screen.visibleFrame
        // From the top left here, as `ToolbarPlacement` counts, and back for the window.
        let usable = CGRect(
            x: visible.minX - full.minX, y: full.maxY - visible.maxY, width: visible.width, height: visible.height)
        let area = ImagePlacement(display: region.display, origin: region.pixels.origin)
            .local(CGRect(origin: .zero, size: region.pixels.size))
        let place = ToolbarPlacement.frame(size: view.fittingSize, beside: area, in: usable)
        let frame = CGRect(
            x: full.minX + place.minX, y: full.maxY - place.maxY, width: place.width, height: place.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    // MARK: - Settings and the badge

    private func useSettings() {
        guard let session else { return }
        let preferences = model.settings.preferences, router = model.router
        Task {
            await session.use(router)
            await session.use(preferences)
        }
        if model.usesAI { Task { await model.ai.engine.prepare() } }
    }

    private func perform(_ action: LiveBadge.Action) {
        switch action {
        case .pause: togglePause()
        case .stop: stop()
        case .fix(let action): fix(action)
        }
    }

    private func fix(_ action: OverglossError.Action) {
        switch action {
        case .openPermissionSettings:
            stop()
            windows.showSetup(at: .permission)
        case .tryAgain:
            if failure != nil { togglePause() } else { retry() }
        case .download(let source, let target):
            windows.showDownload(LanguagePair(source: source, target: target)) { [weak self] in self?.downloadEnded($0) }
        case .downloadModel:
            windows.showModelDownload { [weak self] in self?.downloadEnded($0) }
        case .downloadReadingData(let language):
            guard let entry = model.readingEntry(for: language) else { return }
            windows.showReadingDownload(entry) { [weak self] isDone in
                guard let self, isDone, let session else { return }
                Task { await session.readAgain() }
            }
        case .addLanguage:
            windows.showSettings(.languages)
        case .openAppRules:
            windows.showSettings(.overlay)
        case .useSmallerModel:
            model.settings.aiModel = ModelCatalog.small.id
            retry()
        case .changeTarget, .chooseSource, .translateOnThisMac, .openCloudSettings, .useCheaperCloudModel: break
        }
    }

    private func downloadEnded(_ isDone: Bool) {
        if isDone { retry() }
        Task { await model.refresh() }
    }

    private func retry() {
        guard let session else { return }
        Task { await session.retry() }
    }
}
