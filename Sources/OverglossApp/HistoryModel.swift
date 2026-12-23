import Foundation
import Observation
import OverglossCore

/// The history as its window and the settings see it. The text is in memory only while the window is open.
@MainActor
@Observable
final class HistoryModel {
    private(set) var entries: [HistoryEntry] = []
    /// There is something to show or to delete.
    private(set) var hasEntries: Bool
    /// The file couldn't be changed.
    private(set) var hasProblem = false
    var query = ""
    var selection: Set<UUID> = []

    @ObservationIgnored private let store: HistoryStore
    @ObservationIgnored private let log: any DiagnosticLogging
    @ObservationIgnored private var isOpen = false
    /// One change after the other, away from the main thread.
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var cleaning: Task<Void, Never>?

    /// In the app's container, where no other app looks without asking.
    static let folder = URL.applicationSupportDirectory.appending(
        path: "Overgloss/\(HistoryStore.folderName)", directoryHint: .isDirectory)

    /// Deletes what got too old while the app wasn't running, then looks every 15 minutes.
    init(folder: URL = HistoryModel.folder, policy: HistoryPolicy, log: any DiagnosticLogging = NoLog()) {
        store = HistoryStore(folder: folder, policy: policy)
        self.log = log
        hasEntries = store.hasEntries
        cleaning = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15 * 60))
                self?.expire()
            }
        }
    }

    deinit { cleaning?.cancel() }

    var visible: [HistoryEntry] { entries.matching(query) }
    var chosen: [HistoryEntry] { visible.filter { selection.contains($0.id) } }

    func use(_ policy: HistoryPolicy) {
        store.policy = policy
        change { _ in true }
    }

    func record(_ entry: HistoryEntry) {
        guard store.policy.isOn else { return }
        change { [log] store in
            // Not worth a message in the middle of a translation.
            if !store.record(entry), store.policy.isOn { log.record(.problem(code: "history-not-written")) }
            return true
        }
    }

    func delete(_ ids: Set<UUID>) { change { $0.delete(ids) } }
    func deleteAll() { change { $0.deleteAll() } }
    func expire() {
        change { store in
            store.expire()
            return true
        }
    }

    func open() {
        isOpen = true
        change { _ in true }
    }

    func close() {
        isOpen = false
        (entries, query, selection) = ([], "", [])
    }

    /// For tests.
    func settle() async { await work?.value }

    private func change(_ body: @escaping @Sendable (HistoryStore) -> Bool) {
        let before = work, store = store
        work = Task {
            await before?.value
            let isOpen = isOpen
            let (isDone, entries, hasEntries) = await Task.detached {
                let isDone = body(store)
                return (isDone, isOpen ? store.entries() : [], store.hasEntries)
            }.value
            if self.isOpen { self.entries = entries }
            self.hasEntries = hasEntries
            hasProblem = !isDone
            selection.formIntersection(self.entries.map(\.id))
        }
    }
}
