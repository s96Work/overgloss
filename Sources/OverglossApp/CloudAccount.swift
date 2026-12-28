import EngineCloud
import Foundation
import Observation
import OverglossCore
import OverglossMac

/// The key, held in memory once it was read, so that macOS asks at most once while the app runs.
private actor KeyHolder {
    private let store: any CloudKeyStoring
    private var key: CloudKey?

    init(_ store: any CloudKeyStoring) { self.store = store }

    func read() throws -> CloudKey {
        // Deleted in Keychain Access? Then it isn't used from memory either.
        if let key, store.hasKey() { return key }
        key = nil
        guard let found = try store.read() else { throw OverglossError.cloud(.keyMissing) }
        key = found
        return found
    }

    func save(_ new: CloudKey) throws {
        // Whatever happens, the old one isn't used any more.
        key = nil
        try store.save(new)
        key = new
    }

    func remove() throws {
        key = nil
        try store.remove()
    }

    func hasKey() -> Bool { store.hasKey() }
}

/// The cloud engine as the app sees it: the key, trying it, and the engine that uses it.
@MainActor
@Observable
final class CloudAccount {
    enum Check: Equatable {
        case idle, checking
        case failed(String)
        /// How the test sentence was translated.
        case works(String)
    }

    var check = Check.idle
    /// Something about the key that needs the user, outside the setup.
    private(set) var problem: String?
    /// What a request used. Numbers only.
    @ObservationIgnored var onUse: (CloudModel, CloudUsage.Count) -> Void = { _, _ in }

    /// What may be sent at this moment. Every request looks at it last.
    @ObservationIgnored let rules = CloudRules()
    @ObservationIgnored private let holder: KeyHolder
    @ObservationIgnored private let transport: any CloudTransport
    @ObservationIgnored private let log: any DiagnosticLogging

    init(store: any CloudKeyStoring = KeychainStore(), transport: (any CloudTransport)? = nil, log: any DiagnosticLogging) {
        holder = KeyHolder(store)
        self.transport = transport ?? CloudAccess(log: log)
        self.log = log
    }

    func engine(_ model: CloudModel) -> ClaudeEngine { engine(model) { [holder] in try await holder.read() } }

    private func engine(_ model: CloudModel, key: @escaping @Sendable () async throws -> CloudKey) -> ClaudeEngine {
        ClaudeEngine(
            model: model, key: key, transport: transport, rules: rules, log: log,
            used: { [weak self] model, count in Task { @MainActor in self?.onUse(model, count) } })
    }

    /// After an update macOS may ask whether the new version may read the key. Better right after the start than under
    /// an open overlay. What it says doesn't matter here: a request says it again.
    func readKeyEarly() async { _ = try? await holder.read() }

    /// Tries a pasted key with the fixed test sentence, and keeps it when it works. Without a new one it tries the old one.
    /// Returns whether the engine can be turned on.
    func tryKey(_ pasted: String, model: CloudModel, target: LanguageTag) async -> Bool {
        check = .checking
        do {
            let key: CloudKey
            if pasted.isEmpty, await holder.hasKey() { key = try await holder.read() } else { key = try CloudKey(pasted: pasted) }
            let text = try await engine(model, key: { key }).test(into: target)
            try Task.checkCancellation()
            // Only a key that works is stored.
            if !pasted.isEmpty { try await save(key) }
            problem = nil
            check = .works(text)
            return true
        } catch let error as CloudKey.Problem {
            check = .failed(error.userMessage)
        } catch is CancellationError {
            check = .idle
        } catch {
            check = .failed(OverglossError.wrapping(error, as: .cloud(.unavailable)).userMessage)
        }
        return false
    }

    private func save(_ key: CloudKey) async throws {
        do { try await holder.save(key) } catch { throw OverglossError.cloud(.keyNotSaved) }
    }

    func hasKey() async -> Bool { await holder.hasKey() }

    func remove() async {
        do {
            try await holder.remove()
            problem = nil
        } catch {
            problem = tr("The key couldn’t be removed from your keychain. Open Keychain Access and delete “Overgloss: Claude API key”.")
        }
        check = .idle
    }
}
