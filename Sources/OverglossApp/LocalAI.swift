import Egress
import EngineLlama
import Foundation
import HelperCore
import Observation
import OverglossCore

/// The local AI as the app sees it: which models are here, downloading them, and the engine that uses them.
@MainActor
@Observable
final class LocalAI {
    /// Set from outside only to draw pictures of states that are hard to reach.
    var states: [AIModel.ID: DownloadState] = [:]
    /// The model translations are made with now.
    private(set) var inUse: AIModel?
    private(set) var suggestion: AIModel?
    /// A new model is tried once, to see how fast it is here.
    private(set) var isMeasuring = false
    private(set) var speeds: [AIModel.ID: Double]

    /// Models this Mac has the memory for.
    let suitable: [AIModel]
    @ObservationIgnored let engine: LlamaEngine
    @ObservationIgnored let session: ModelSession
    /// A model was added, removed, or measured.
    @ObservationIgnored var onChange: () -> Void = {}

    @ObservationIgnored private let shelf: ModelShelf
    @ObservationIgnored private let downloader: Downloader
    @ObservationIgnored private let memory: Int
    @ObservationIgnored private let log: any DiagnosticLogging
    @ObservationIgnored private var chosen: AIModel.ID?
    @ObservationIgnored private var running: [AIModel.ID: Task<Void, Never>] = [:]

    /// In the app's container.
    static let folder = URL.applicationSupportDirectory.appending(path: "Overgloss/Models", directoryHint: .isDirectory)

    init(
        helper: any HelperConnection = XPCHelper(), folder: URL = LocalAI.folder,
        memory: Int = Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824), chosen: AIModel.ID? = nil,
        speeds: [AIModel.ID: Double] = [:], log: any DiagnosticLogging
    ) {
        self.memory = memory
        self.log = log
        self.chosen = chosen
        self.speeds = speeds
        let advisor = ModelAdvisor(memory: memory, speeds: speeds)
        suitable = advisor.suitable
        shelf = ModelShelf(advisor: advisor)
        downloader = Downloader(folder: folder) { request in
            log.record(
                .request(
                    host: request.host, status: request.status, milliseconds: request.milliseconds, bytes: request.bytes))
        }
        let measured = Relay()
        session = ModelSession(helper: helper, shelf: shelf, log: log) { id, speed in
            Task { @MainActor in measured.target?.remember(speed, for: id) }
        }
        engine = LlamaEngine(shelf: shelf, session: session, log: log)
        measured.target = self
        for model in ModelCatalog.all { states[model.id] = stateOnDisk(model) }
        update()
    }

    @MainActor private final class Relay { weak var target: LocalAI? }

    var isDownloading: Bool { states.values.contains(where: \.isBusy) }

    func state(of model: AIModel) -> DownloadState { states[model.id] ?? .notDownloaded }

    /// What the settings and the downloads list show: this Mac's models, and any other that takes up space.
    var listed: [AIModel] {
        ModelCatalog.all.filter { suitable.contains($0) || state(of: $0) != .notDownloaded }
    }

    func choose(_ id: AIModel.ID?) {
        guard chosen != id else { return }
        chosen = id
        update()
    }

    // MARK: - Downloading

    private func item(_ model: AIModel) -> DownloadItem {
        DownloadItem(url: model.address, fileName: model.fileName, bytes: model.bytes, sha256: model.sha256)
    }

    private func stateOnDisk(_ model: AIModel) -> DownloadState {
        if downloader.file(for: item(model)) != nil { return .ready }
        let part = downloader.partialBytes(of: item(model))
        return part > 0 ? .paused(received: part, total: model.bytes, problem: nil) : .notDownloaded
    }

    /// Starts, or goes on where it stopped.
    func download(_ model: AIModel) {
        guard running[model.id] == nil, state(of: model) != .ready else { return }
        states[model.id] = .downloading(received: downloader.partialBytes(of: item(model)), total: model.bytes)
        running[model.id] = Task {
            // Otherwise macOS slows the app down as soon as its windows are closed.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Downloading an AI model")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var problem: DownloadProblem?
            do {
                for try await event in downloader.download(item(model)) {
                    switch event {
                    case .progress(let received, let total): show(.downloading(received: received, total: total), model)
                    case .checking: show(.checking, model)
                    case .finished: break
                    }
                }
            } catch {
                problem = DownloadProblem(error)
                if let error = error as? EgressError { log.record(.problem(code: error.logCode)) }
            }
            running[model.id] = nil
            await finish(model, problem)
        }
    }

    /// Progress comes many times a second, but only a changed line is worth drawing.
    private func show(_ state: DownloadState, _ model: AIModel) {
        if states[model.id]?.text != state.text { states[model.id] = state }
    }

    private func finish(_ model: AIModel, _ problem: DownloadProblem?) async {
        var state = stateOnDisk(model)
        if let problem, state != .ready {
            if case .paused(let received, let total, _) = state {
                state = .paused(received: received, total: total, problem: problem)
            } else {
                state = .failed(problem)
            }
        }
        states[model.id] = state
        guard state == .ready else { return }
        update()
        if speeds[model.id] == nil { await measure(model) }
    }

    func pause(_ model: AIModel) { running[model.id]?.cancel() }

    func remove(_ model: AIModel) async {
        if let task = running[model.id] {
            task.cancel()
            await task.value
        }
        // First off the shelf, so that a translation in progress can't load it again.
        states[model.id] = .notDownloaded
        update()
        // Also when it isn't in use any more: the helper may still hold it, and a deleted file in use frees no space.
        await session.release()
        // Meanwhile somebody may have pressed Download again.
        guard running[model.id] == nil else { return }
        try? downloader.remove(item(model))
        states[model.id] = stateOnDisk(model)
        speeds[model.id] = nil
        update()
    }

    // MARK: - Speed

    private func measure(_ model: AIModel) async {
        isMeasuring = true
        defer { isMeasuring = false }
        if let speed = try? await engine.measureSpeed(of: model) { remember(speed, for: model.id) }
    }

    private func remember(_ speed: Double, for id: AIModel.ID) {
        // The advice shouldn't flicker with every small change.
        let old = speeds[id]
        if let old, abs(old - speed) < old * 0.2 { return }
        speeds[id] = speed
        update()
    }

    private func update() {
        let installed = Set(ModelCatalog.all.filter { state(of: $0) == .ready }.map(\.id))
        var files: [String: URL] = [:]
        for model in ModelCatalog.all where installed.contains(model.id) { files[model.id] = downloader.file(for: item(model)) }
        shelf.update(files: files, chosen: chosen, speeds: speeds)
        inUse = shelf.inUse
        suggestion = ModelAdvisor(memory: memory, speeds: speeds).suggestion(installed: installed)
        onChange()
    }
}

extension DownloadProblem {
    /// Nil when the user stopped it.
    init?(_ error: any Error) {
        guard let error = error as? EgressError else {
            if error is CancellationError { return nil }
            self = .interrupted
            return
        }
        switch error {
        // Only a request to the cloud engine can be withdrawn.
        case .cancelled, .withdrawn: return nil
        case .notEnoughSpace(let needed, let free): self = .notEnoughSpace(needed: needed, free: free)
        case .wrongSize, .wrongChecksum: self = .damaged
        case .badStatus, .hostNotAllowed, .tooLarge: self = .serverRefused
        case .timedOut, .offline: self = .interrupted
        case .fileProblem: self = .disk
        case .inUse: self = .inUse
        }
    }
}
