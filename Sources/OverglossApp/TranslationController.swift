import AppKit
import EngineLlama
import OverglossCore
import OverglossMac

/// From shortcut to overlay. A new shortcut always ends what was going on.
@MainActor
final class TranslationController {
    private let model: AppModel
    private let windows: AppWindows
    private let selector = AreaSelector()
    private var flow: Task<Void, Never>?
    private var generation: Int?
    private var again: () -> Void = {}
    private var startedJobs = 0
    /// What was last chosen with the selector: a place on the screen, whatever is there now. Not kept on disk.
    private(set) var lastArea: LastArea?
    /// Another selector may be open.
    var willStart: () -> Void = {}
    /// What the overlay shows. Gone with it.
    private var images: [CapturedImage] = []
    /// What this capture has in the history, for each target.
    private var kept: [LanguageTag: UUID] = [:]
    /// The user wants this capture translated without the cloud.
    private var staysOnMac = false

    private(set) lazy var overlay: OverlayController = OverlayController(
        actions: OverlayController.Actions(
            retry: { [weak self] in self?.again() },
            download: { [weak self] in self?.download($0) },
            downloadModel: { [weak self] in self?.downloadModel() },
            useSmallerModel: { [weak self] in
                self?.model.settings.aiModel = ModelCatalog.small.id
                self?.translateAgain(correction: nil)
            },
            downloadReadingData: { [weak self] in self?.downloadReadingData($0) },
            addLanguage: { [weak self] in
                self?.overlay.close()
                self?.windows.showSettings(.languages)
            },
            useNow: { [weak self] in self?.translateAgain(correction: nil, insteadOfDownload: $0) },
            correctSource: { [weak self] in self?.translateAgain(correction: $0) },
            changeTarget: { [weak self] in
                self?.model.settings.target = $0
                self?.translateAgain(correction: nil)
            },
            openPermission: { [weak self] in self?.askForPermission() },
            dismissed: { [weak self] in self?.stop() },
            pickContent: { [weak self] in self?.pickContent() },
            translateOnThisMac: { [weak self] in
                self?.staysOnMac = true
                self?.translateAgain(correction: nil)
            },
            openCloudSettings: { [weak self] in
                self?.overlay.close()
                self?.windows.showSettings(.engines)
            },
            useCheaperCloudModel: { [weak self] in
                self?.model.settings.cloud.model = .haiku
                self?.translateAgain(correction: nil)
            },
            openAppRules: { [weak self] in
                self?.overlay.close()
                self?.windows.showSettings(.overlay)
            }))

    init(model: AppModel, windows: AppWindows) {
        self.model = model
        self.windows = windows
        overlay.toolbar.appRule.change = { [weak self] in self?.changeRule($0, $1) }
        overlay.toolbar.appRule.setNeverSent = { [weak self] in self?.setNeverSent($0, $1) }
    }

    func translateArea() {
        restart { [weak self] in self?.translateArea() } work: { [weak self] in
            guard let self else { return }
            // Capture first, so that open menus and tooltips are in the picture.
            let shots = try await model.capture.snapshot(.allDisplays)
            let open = openWindows()
            guard !Task.isCancelled, let outcome = await selector.select(on: shots, windows: open), !Task.isCancelled
            else { return }
            let displays = shots.map(\.placement.display)
            remember(outcome, on: displays)
            switch outcome {
            case .display(let id):
                await run(shots.filter { $0.placement.display.id == id }, isWholeDisplay: true)
            case .area(let area):
                await run(Self.parts(SelectionPlanner.regions(for: area, on: displays), of: shots), isWholeDisplay: false)
            case .window(let window):
                if let part = Self.part(of: window, in: shots, windows: open) {
                    await run([part], isWholeDisplay: false)
                } else {
                    try await run(window)
                }
            }
        }
    }

    /// The same place as last time, without the selector. When there is none yet, or its display changed, the
    /// user chooses one.
    func translateLastArea() {
        guard let last = lastArea else { return translateArea() }
        restart { [weak self] in self?.translateLastArea() } work: { [weak self] in
            guard let self else { return }
            let shots = try await model.capture.snapshot(.allDisplays)
            guard !Task.isCancelled else { return }
            guard let regions = last.regions(on: shots.map(\.placement.display)) else { return translateArea() }
            await run(Self.parts(regions, of: shots), isWholeDisplay: last.isWholeDisplay)
        }
    }

    private func remember(_ outcome: AreaSelector.Outcome, on displays: [DisplayGeometry]) {
        let place: CGRect? =
            switch outcome {
            case .area(let area): area
            // Where it is now. The place doesn't follow it.
            case .window(let window): window.frame
            case .display(let id): displays.first { $0.id == id }?.frame
            }
        lastArea = place.flatMap { LastArea($0, on: displays) } ?? lastArea
    }

    private static func parts(_ regions: [DisplayRegion], of shots: [CapturedImage]) -> [CapturedImage] {
        regions.compactMap { region in
            shots.first { $0.placement.display.id == region.display.id }?.cropped(to: region.pixels)
        }
    }

    /// The window the user is working in.
    func translateWindow() {
        // Before our own overlay or a permission question can change it.
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        restart { [weak self] in self?.translateWindow() } work: { [weak self] in
            guard let self else { return }
            guard let window = WindowPicker.front(of: front, in: openWindows()) else { throw OverglossError.noWindow }
            // Such a window isn't even looked at.
            if model.settings.appRules.rule(for: window.app)?.isNeverTranslated == true { throw OverglossError.appExcluded }
            try await run(window)
        }
    }

    /// Apple's own picker, for when the Screen Recording permission is missing.
    func pickContent() {
        restart { [weak self] in self?.pickContent() } work: { [weak self] in
            guard let self, let image = try await ContentPicker.shared.pick(), !Task.isCancelled else { return }
            await run([image], isWholeDisplay: false)
        }
    }

    private func run(_ window: ScreenWindow) async throws {
        let images = try await model.capture.snapshot(.window(window))
        guard !Task.isCancelled else { return }
        await run(images, isWholeDisplay: false)
    }

    private func openWindows() -> [ScreenWindow] {
        let displays = DisplayList.frames().map { DisplayGeometry(id: $0.key, frame: $0.value, scale: 1) }
        return WindowPicker.choices(ScreenWindowList.windows(), on: displays)
    }

    /// The window cut out of the picture we already have, which still shows its open menus. Nil when
    /// something covers it or when it isn't all on one display.
    static func part(of window: ScreenWindow, in shots: [CapturedImage], windows: [ScreenWindow]) -> CapturedImage? {
        guard !WindowPicker.isCovered(window, in: windows),
            let shot = shots.first(where: { !WindowPicker.isCutOff(window, on: [$0.placement.display]) })
        else { return nil }
        let pixels = shot.placement.display.pixels(fromGlobal: window.frame)
        return shot.cropped(to: pixels.integral.intersection(CGRect(origin: .zero, size: shot.size)))
    }

    func translateDisplay() {
        restart { [weak self] in self?.translateDisplay() } work: { [weak self] in
            guard let self else { return }
            guard let display = DisplayList.underPointer else { throw OverglossError.captureFailed }
            let shots = try await model.capture.snapshot(.display(display))
            guard !Task.isCancelled else { return }
            await run(shots, isWholeDisplay: true)
        }
    }

    private func restart(again: @escaping () -> Void, work: @escaping () async throws -> Void) {
        stop()
        willStart()
        ContentPicker.shared.cancel()
        selector.close()
        overlay.close()
        self.again = again
        let earlier = startedJobs
        flow = Task {
            do {
                try await work()
            } catch {
                let problem = OverglossError.wrapping(error, as: .captureFailed)
                guard !Task.isCancelled, problem != .cancelled else { return }
                model.log.record(.problem(code: problem.logCode))
                overlay.open(message: problem)
            }
            // Nothing was selected, so no new job took the place of an earlier one. `stop` can't always
            // tell which job that was, and its picture must not stay in memory.
            if !Task.isCancelled, startedJobs == earlier { await model.coordinator.cancel() }
        }
    }

    private func run(_ images: [CapturedImage], isWholeDisplay: Bool) async {
        guard !images.isEmpty else { return }
        overlay.toolbar.sourceChoices = model.sourceChoices
        overlay.toolbar.targetChoices = model.translatable
        let app = images.first?.mainApp, rules = model.settings.appRules
        overlay.toolbar.appRule.show(app, rules)
        showCloudRule()
        overlay.toolbar.appRule.isHistoryOn = model.settings.history.isOn
        overlay.open(
            images, isWholeDisplay: isWholeDisplay, style: rules.rule(for: app)?.style ?? model.settings.displayStyle)
        startedJobs += 1
        self.images = images
        kept = [:]
        staysOnMac = false
        // Loading the model takes a moment, so it starts while the text is still being read.
        if model.usesAI, !model.settings.usesCloud { Task { await model.ai.engine.prepare() } }
        // A setting may have changed a moment ago. Its own message to the coordinator can still be on the way.
        await model.coordinator.use(model.captureRouter)
        guard !Task.isCancelled else { return }
        await follow(await model.coordinator.start(preferences: preferences) { images })
    }

    private var preferences: LanguagePreferences {
        var preferences = model.settings.preferences
        if staysOnMac { preferences.staysOnMac = true }
        return preferences
    }

    private func follow(_ snapshots: AsyncStream<JobSnapshot>) async {
        for await snapshot in snapshots {
            guard !Task.isCancelled else { return }
            generation = snapshot.generation
            overlay.show(snapshot)
            if snapshot.phase.isFinished { keep(snapshot) }
        }
    }

    /// Into the history, if the user wants one. The same capture with other settings replaces what was there.
    private func keep(_ snapshot: JobSnapshot) {
        guard model.settings.history.isOn else { return }
        let id = kept[snapshot.target] ?? UUID()
        guard let entry = HistoryEntry(snapshot, id: id, date: Date(), rules: model.settings.appRules) else { return }
        kept[snapshot.target] = id
        model.history.record(entry)
    }

    /// The same text with another target or source, without a new capture.
    private func translateAgain(correction: SourceCorrection?, insteadOfDownload: EngineID? = nil) {
        flow?.cancel()
        generation = nil
        // The rules may have changed in Settings meanwhile.
        overlay.toolbar.appRule.show(overlay.toolbar.appRule.app, model.settings.appRules)
        showCloudRule()
        flow = Task {
            await model.coordinator.use(model.captureRouter)
            guard !Task.isCancelled else { return }
            await follow(
                await model.coordinator.translateAgain(
                    preferences: preferences, correction: correction, insteadOfDownload: insteadOfDownload))
        }
    }

    private func download(_ pair: LanguagePair) {
        overlay.hide()
        windows.showDownload(pair) { [weak self] in self?.downloadEnded($0) }
    }

    private func downloadModel() {
        overlay.hide()
        windows.showModelDownload { [weak self] in self?.downloadEnded($0) }
    }

    private func downloadReadingData(_ language: LanguageTag) {
        guard let entry = model.readingEntry(for: language) else { return }
        overlay.hide()
        windows.showReadingDownload(entry) { [weak self] isDone in
            guard let self, overlay.isVisible else { return }
            overlay.reveal()
            // The picture has to be read again, not only translated.
            guard isDone, !images.isEmpty else { return }
            let images = images
            flow?.cancel()
            startedJobs += 1
            flow = Task { await self.follow(await self.model.coordinator.start(preferences: self.preferences) { images }) }
        }
    }

    private func downloadEnded(_ isDone: Bool) {
        guard overlay.isVisible else { return }
        overlay.reveal()
        if isDone { translateAgain(correction: nil) }
        Task { await model.refresh() }
    }

    /// Closes everything.
    func end() { restart(again: {}, work: {}) }

    /// Live mode couldn't start.
    func show(_ problem: OverglossError, again: @escaping () -> Void) { restart(again: again) { throw problem } }

    /// "Always for this app" takes effect at once.
    private func changeRule(_ app: String, _ edit: (inout AppRule) -> Void) {
        let old = model.settings.appRules.rule(for: app)
        model.settings.appRules.change(app, edit)
        let new = model.settings.appRules.rule(for: app)
        overlay.toolbar.appRule.show(app, model.settings.appRules)
        guard new != old else { return }
        // Said too late for this capture, so it goes out again.
        if new?.isNeverTranslated == true || new?.isKeptOutOfHistory == true, !kept.isEmpty {
            model.history.delete(Set(kept.values))
            kept = [:]
        }
        if new?.isNeverTranslated == true {
            overlay.close()
            stop()
            announce(tr("\(AppNames.name(of: app)) will not be translated. You can change this in Settings."))
        } else if new?.source != old?.source {
            translateAgain(correction: nil)
        } else if new?.style != old?.style {
            overlay.change(style: new?.style ?? model.settings.displayStyle)
        }
    }

    private func showCloudRule() {
        let rule = overlay.toolbar.appRule, settings = model.settings
        rule.isCloudOn = settings.usesCloud
        rule.isNeverSent = rule.app.map { CloudGuard.isListed($0, in: settings.cloud.neverSend) } ?? false
    }

    /// "Never send to the cloud" takes effect at once too. What was sent already can't be called back.
    private func setNeverSent(_ app: String, _ isOn: Bool) {
        model.settings.cloud.neverSend.removeAll { CloudGuard.isListed(app, in: [$0]) }
        if isOn { model.settings.cloud.neverSend.append(app) }
        translateAgain(correction: nil)
    }

    private func askForPermission() {
        overlay.close()
        windows.showSetup(at: .permission)
    }

    /// Forgets the picture and the text as soon as the overlay is gone.
    private func stop() {
        let ending = flow, closing = generation
        ending?.cancel()
        flow = nil
        generation = nil
        images = []
        Task {
            if let closing { await model.coordinator.cancel(generation: closing) }
            // Closed before the job's first news arrived, so its number wasn't known yet.
            await ending?.value
            if flow == nil { await model.coordinator.cancel() }
        }
    }
}
