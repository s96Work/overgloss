import Foundation

/// The user's key for a cloud engine. Whatever prints it, a log, an error, a debugger or a failed test, gets
/// `<redacted>`. It can't be encoded either, so it can't end up in the settings.
public struct CloudKey: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let secret: String

    public enum Problem: Error, Sendable, Equatable {
        case empty
        /// Something else was pasted. It is refused here, because it could be the key of another service.
        case notAClaudeKey
        /// A key for managing an organisation. It can't translate, and nobody should paste it anywhere.
        case adminKey

        public var userMessage: String {
            switch self {
            case .empty: tr("Paste your key here first.")
            case .notAClaudeKey: tr("This isn’t a Claude API key. It starts with sk-ant-.")
            case .adminKey: tr("This is an admin key. Create an ordinary API key instead.")
            }
        }
    }

    public init(pasted text: String) throws(Problem) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw .empty }
        // Anything else could also break out of the header it is sent in.
        let isClean = text.unicodeScalars.allSatisfy { ("!"..."~").contains($0) }
        guard isClean, text.hasPrefix("sk-ant-"), (20...400).contains(text.count) else { throw .notAClaudeKey }
        guard !text.hasPrefix("sk-ant-admin") else { throw .adminKey }
        secret = text
    }

    /// The only way to the text itself: for the request's header and for the Keychain.
    public func use<Result>(_ body: (String) throws -> Result) rethrows -> Result { try body(secret) }

    public var description: String { "<redacted>" }
    public var debugDescription: String { "<redacted>" }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// Where the key is kept. The app uses the Keychain, tests use memory.
public protocol CloudKeyStoring: Sendable {
    /// Nil when there is none. May ask the user, so never call it on the main thread.
    func read() throws -> CloudKey?
    /// Never asks the user.
    func hasKey() -> Bool
    func save(_ key: CloudKey) throws
    func remove() throws
}
