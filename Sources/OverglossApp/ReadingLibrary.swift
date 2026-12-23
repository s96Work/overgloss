import Egress
import Foundation
import HelperCore
import OCRTesseract
import Observation
import OverglossCore

/// The language data for reading, as the app sees it: what is here, downloading it, and the reader that uses it.
@MainActor
@Observable
final class ReadingLibrary {
    private(set) var states: [ReadingData: DownloadState] = [:]
    @ObservationIgnored let reader: TesseractLineReader
    @ObservationIgnored private let shelf = ReadingShelf()
    @ObservationIgnored private let downloader: Downloader
    @ObservationIgnored private let log: any DiagnosticLogging
    @ObservationIgnored private var running: [ReadingData: Task<Void, Never>] = [:]

    /// In the app's container.
    static let folder = URL.applicationSupportDirectory.appending(path: "Overgloss/Reading", directoryHint: .isDirectory)

    init(helper: any ReadingConnection, folder: URL = ReadingLibrary.folder, log: any DiagnosticLogging) {
        self.log = log
        downloader = Downloader(folder: folder) { request in
            log.record(
                .request(
                    host: request.host, status: request.status, milliseconds: request.milliseconds, bytes: request.bytes))
        }
        reader = TesseractLineReader(session: ReadingSession(helper: helper, shelf: shelf, log: log), shelf: shelf)
        for data in Self.all { states[data] = stateOnDisk(data) }
        update()
    }

    private static var all: [ReadingData] { Set(ReadingCatalog.measured.map(\.data)).union([ReadingCatalog.english]).map { $0 } }

    /// Its own data, and the English one that every language needs once.
    private func parts(of entry: ReadingLanguage) -> [ReadingData] { [entry.data, ReadingCatalog.english] }

    /// What is left to download, or everything when nothing is.
    func bytes(of entry: ReadingLanguage) -> Int64 {
        let missing = shelf.missing(for: entry)
        return (missing.isEmpty ? parts(of: entry) : missing).reduce(0) { $0 + $1.bytes }
    }

    /// Both files together, as one download.
    func state(of entry: ReadingLanguage) -> DownloadState {
        let all = parts(of: entry).map { ($0, states[$0] ?? .notDownloaded) }
        if all.allSatisfy({ $0.1 == .ready }) { return .ready }
        // English alone doesn't make another language half downloaded.
        guard all.contains(where: { $0.1.isBusy }) || all[0].1 != .notDownloaded else { return .notDownloaded }
        var received: Int64 = 0, total: Int64 = 0, isBusy = false, problem: DownloadProblem?
        for (data, state) in all {
            total += data.bytes
            switch state {
            case .ready: received += data.bytes
            case .checking: (received, isBusy) = (received + data.bytes, true)
            case .downloading(let part, _): (received, isBusy) = (received + part, true)
            case .paused(let part, _, let why): (received, problem) = (received + part, problem ?? why)
            case .failed(let why): problem = problem ?? why
            case .notDownloaded: break
            }
        }
        if isBusy { return .downloading(received: received, total: total) }
        return received == 0 && problem != nil
            ? .failed(problem ?? .interrupted) : .paused(received: received, total: total, problem: problem)
    }

    // MARK: - Downloading

    private func item(_ data: ReadingData) -> DownloadItem {
        DownloadItem(url: data.address, fileName: data.fileName, bytes: data.bytes, sha256: data.sha256)
    }

    private func stateOnDisk(_ data: ReadingData) -> DownloadState {
        if downloader.file(for: item(data)) != nil { return .ready }
        let part = downloader.partialBytes(of: item(data))
        return part > 0 ? .paused(received: part, total: data.bytes, problem: nil) : .notDownloaded
    }

    /// Starts, or goes on where it stopped.
    func download(_ entry: ReadingLanguage) {
        for data in parts(of: entry) where running[data] == nil && states[data] != .ready {
            states[data] = .downloading(received: downloader.partialBytes(of: item(data)), total: data.bytes)
            running[data] = Task { await fetch(data) }
        }
    }

    private func fetch(_ data: ReadingData) async {
        var problem: DownloadProblem?
        do {
            for try await event in downloader.download(item(data)) {
                switch event {
                case .progress(let received, let total): show(.downloading(received: received, total: total), data)
                case .checking: show(.checking, data)
                case .finished: break
                }
            }
        } catch {
            problem = DownloadProblem(error)
            if let error = error as? EgressError { log.record(.problem(code: error.logCode)) }
        }
        running[data] = nil
        var state = stateOnDisk(data)
        if let problem, state != .ready {
            if case .paused(let received, let total, _) = state {
                state = .paused(received: received, total: total, problem: problem)
            } else {
                state = .failed(problem)
            }
        }
        states[data] = state
        update()
    }

    private func show(_ state: DownloadState, _ data: ReadingData) {
        if states[data]?.text != state.text { states[data] = state }
    }

    /// Another language may be waiting for the English data, so only this one's own stops then.
    func pause(_ entry: ReadingLanguage) {
        running[entry.data]?.cancel()
        let isShared = ReadingCatalog.offered.contains { $0 != entry && running[$0.data] != nil }
        if !isShared { running[ReadingCatalog.english]?.cancel() }
    }

    /// The English data goes with the last language.
    func remove(_ entry: ReadingLanguage) async {
        let isLast = !ReadingCatalog.offered.contains { $0 != entry && (states[$0.data] ?? .notDownloaded) != .notDownloaded }
        for data in isLast ? parts(of: entry) : [entry.data] {
            if let task = running[data] {
                task.cancel()
                await task.value
            }
            try? downloader.remove(item(data))
            states[data] = stateOnDisk(data)
        }
        update()
    }

    private func update() {
        var files: [ReadingData: URL] = [:]
        for data in Self.all where states[data] == .ready { files[data] = downloader.file(for: item(data)) }
        shelf.update(files)
    }
}
