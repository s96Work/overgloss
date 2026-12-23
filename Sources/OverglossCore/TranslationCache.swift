import Foundation

/// Remembers translations until the app quits. Memory only.
public actor TranslationCache {
    public struct Key: Hashable, Sendable {
        let text: String
        let source: LanguageTag?
        let target: LanguageTag
        let engine: EngineID
        let engineVersion: String
        /// The text nearby, when the engine took it into account.
        let context: [String]
        /// Other entries may give another translation.
        let glossaryVersion: Int

        public init(
            text: String, source: LanguageTag?, target: LanguageTag, engine: EngineID,
            engineVersion: String, context: [String] = [], glossaryVersion: Int = 0
        ) {
            self.text = text.precomposedStringWithCanonicalMapping
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            self.source = source
            self.target = target
            self.engine = engine
            self.engineVersion = engineVersion
            self.context = context
            self.glossaryVersion = glossaryVersion
        }
    }

    private struct Entry {
        let value: String
        var lastUse: UInt64
    }

    private let capacity: Int
    private var entries: [Key: Entry] = [:]
    private var clock: UInt64 = 0

    /// 2,000 entries is a start value.
    public init(capacity: Int = 2000) { self.capacity = max(1, capacity) }

    public var count: Int { entries.count }

    public func value(for key: Key) -> String? {
        guard let value = entries[key]?.value else { return nil }
        clock += 1
        entries[key]?.lastUse = clock
        return value
    }

    public func store(_ value: String, for key: Key) {
        clock += 1
        entries[key] = Entry(value: value, lastUse: clock)
        if entries.count > capacity, let oldest = entries.min(by: { $0.value.lastUse < $1.value.lastUse }) {
            entries[oldest.key] = nil
        }
    }

    public func removeAll() { entries.removeAll() }
}
