import Foundation
import Observation
import OverglossCore

/// The history as its window and the settings see it. The text is in memory only while the window is open.
@MainActor
@Observable
final class HistoryModel {
    private(set) var entries: [HistoryEntry] = [] { didSet { search() } }
    /// The entries that the search finds. Kept, because a full history takes a while to search.
    private(set) var visible: [HistoryEntry] = []
    /// There is something to show or to delete.
    private(set) var hasEntries: Bool
    /// The file couldn't be changed.
    private(set) var hasProblem = false
    var query = "" { didSet { if query != oldValue { search() } } }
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
        store = HistoryStore(folder: folder, policy: policy, expiresNow: false)
        self.log = log
        hasEntries = store.hasEntries
        expire()
        cleaning = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15 * 60))
                self?.expire()
            }
        }
    }

    deinit { cleaning?.cancel() }

    var chosen: [HistoryEntry] { visible.filter { selection.contains($0.id) } }

    /// Off counts at once. A shorter time takes a moment.
    func use(_ policy: HistoryPolicy) {
        store.policy = policy
        expire()
    }

    func record(_ entry: HistoryEntry) {
        guard store.policy.isOn else { return }
        change { [log] store in
            // Not worth a message in the middle of a translation.
            if !store.record(entry), store.policy.isOn { log.record(.problem(code: "history-not-written")) }
            return nil
        }
    }

    func delete(_ ids: Set<UUID>) { change { $0.delete(ids) } }
    func deleteAll() { change { $0.deleteAll() } }
    func expire() { change { $0.expire() } }

    func open() {
        isOpen = true
        change { _ in nil }
    }

    func close() {
        isOpen = false
        (entries, query, selection) = ([], "", [])
    }

    /// For tests.
    func settle() async { await work?.value }

    private func search() { visible = entries.matching(query) }

    /// `body` says whether it worked, or nil when that is nothing to tell the user.
    private func change(_ body: @escaping @Sendable (HistoryStore) -> Bool?) {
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
            if let isDone { hasProblem = !isDone }
            selection.formIntersection(self.entries.map(\.id))
        }
    }
}
