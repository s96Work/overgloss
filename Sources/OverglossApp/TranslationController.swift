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
    /// What the overlay shows. Gone with it.
    private var images: [CapturedImage] = []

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
            dismissed: { [weak self] in self?.stop() }))

    init(model: AppModel, windows: AppWindows) {
        self.model = model
        self.windows = windows
    }

    func translateArea() {
        restart { [weak self] in self?.translateArea() } work: { [weak self] in
            guard let self else { return }
            // Capture first, so that open menus and tooltips are in the picture.
            let shots = try await model.capture.snapshot(.allDisplays)
            guard !Task.isCancelled, let outcome = await selector.select(on: shots), !Task.isCancelled else { return }
            switch outcome {
            case .display(let id):
                await run(shots.filter { $0.placement.display.id == id }, isWholeDisplay: true)
            case .area(let area):
                let displays = shots.map(\.placement.display)
                let parts = SelectionPlanner.regions(for: area, on: displays).compactMap { region in
                    shots.first { $0.placement.display.id == region.display.id }?.cropped(to: region.pixels)
                }
                await run(parts, isWholeDisplay: false)
            }
        }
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
        overlay.open(images, isWholeDisplay: isWholeDisplay)
        startedJobs += 1
        self.images = images
        // Loading the model takes a moment, so it starts while the text is still being read.
        if model.needsAI { Task { await model.ai.engine.prepare() } }
        await follow(await model.coordinator.start(preferences: model.settings.preferences) { images })
    }

    private func follow(_ snapshots: AsyncStream<JobSnapshot>) async {
        for await snapshot in snapshots {
            guard !Task.isCancelled else { return }
            generation = snapshot.generation
            overlay.show(snapshot)
        }
    }

    /// The same text with another target or source, without a new capture.
    private func translateAgain(correction: SourceCorrection?, insteadOfDownload: EngineID? = nil) {
        flow?.cancel()
        generation = nil
        flow = Task {
            await follow(
                await model.coordinator.translateAgain(
                    preferences: model.settings.preferences, correction: correction, insteadOfDownload: insteadOfDownload))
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
            flow = Task { await self.follow(await self.model.coordinator.start(preferences: self.model.settings.preferences) { images }) }
        }
    }

    private func downloadEnded(_ isDone: Bool) {
        guard overlay.isVisible else { return }
        overlay.reveal()
        if isDone { translateAgain(correction: nil) }
        Task { await model.refresh() }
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
