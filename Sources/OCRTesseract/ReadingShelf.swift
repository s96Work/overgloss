import Foundation

/// The downloaded language data. Readers look here at the start of every line.
public final class ReadingShelf: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [ReadingData: URL] = [:]

    public init() {}

    public func update(_ files: [ReadingData: URL]) { lock.withLock { self.files = files } }
    public func file(of data: ReadingData) -> URL? { lock.withLock { files[data] } }

    /// What still has to be downloaded for a language: its own data, and once the English one.
    public func missing(for entry: ReadingLanguage) -> [ReadingData] {
        [entry.data, ReadingCatalog.english].filter { file(of: $0) == nil }
    }
}
