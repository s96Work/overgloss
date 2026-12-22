import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A file from the list built into the app. Its checksum decides whether it is accepted.
public struct DownloadItem: Sendable, Hashable {
    public let url: URL
    public let fileName: String
    public let bytes: Int64
    /// Lower-case hexadecimal.
    public let sha256: String

    public init(url: URL, fileName: String, bytes: Int64, sha256: String) {
        self.url = url
        self.fileName = fileName
        self.bytes = bytes
        self.sha256 = sha256
    }
}

public enum DownloadEvent: Sendable, Equatable {
    case progress(received: Int64, total: Int64)
    /// Everything is here and is being compared with the checksum.
    case checking
    case finished(URL)
}

/// Downloads files into one folder. A file gets its real name only after its checksum was right;
/// until then it is "name.part", which a later download continues.
public final class Downloader: Sendable {
    public let folder: URL
    private let policy: EgressPolicy
    private let limits: Transfer.Limits
    private let freeSpace: @Sendable (URL) -> Int64?
    private let log: EgressLog
    /// Kept free on the disk besides the file itself.
    static let reserve: Int64 = 500_000_000

    public convenience init(folder: URL, log: @escaping EgressLog = { _ in }) {
        self.init(
            folder: folder, policy: .models, idleTimeout: .seconds(60), freeSpace: Self.freeSpace, log: log)
    }

    init(
        folder: URL, policy: EgressPolicy, idleTimeout: Duration,
        freeSpace: @escaping @Sendable (URL) -> Int64?, log: @escaping EgressLog = { _ in }
    ) {
        self.folder = folder
        self.policy = policy
        self.freeSpace = freeSpace
        self.log = log
        // No total limit: a large model on a slow line takes hours.
        limits = Transfer.Limits(firstByte: idleTimeout, idle: idleTimeout, total: nil)
    }

    // MARK: - What is on the disk

    private func target(_ item: DownloadItem) -> URL { folder.appendingPathComponent(item.fileName) }
    private func partial(_ item: DownloadItem) -> URL { folder.appendingPathComponent(item.fileName + ".part") }

    /// The finished file, or nil.
    public func file(for item: DownloadItem) -> URL? {
        let url = target(item)
        return Self.size(url) == item.bytes ? url : nil
    }

    /// How much of an unfinished download is there.
    public func partialBytes(of item: DownloadItem) -> Int64 { Self.size(partial(item)) ?? 0 }

    /// Deletes the file and anything unfinished.
    public func remove(_ item: DownloadItem) throws {
        for url in [target(item), partial(item)] where FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.removeItem(at: url) } catch { throw EgressError.fileProblem }
        }
    }

    private static func size(_ url: URL) -> Int64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value
    }

    public static func freeSpace(at folder: URL) -> Int64? {
        #if canImport(Darwin)
        // Counts space macOS would free up by itself.
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, free > 0 { return free }
        #endif
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: folder.path)
        return (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
    }

    // MARK: - Downloading

    /// Continues where an earlier download stopped. Ending the consumer pauses it.
    public func download(_ item: DownloadItem) -> AsyncThrowingStream<DownloadEvent, any Error> {
        AsyncThrowingStream { output in
            let task = Task {
                do {
                    try await self.run(item) { output.yield($0) }
                    output.finish()
                } catch is CancellationError {
                    output.finish(throwing: EgressError.cancelled)
                } catch {
                    output.finish(throwing: error is EgressError ? error : EgressError.fileProblem)
                }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    private func run(_ item: DownloadItem, _ report: @escaping @Sendable (DownloadEvent) -> Void) async throws {
        if let file = file(for: item) { return report(.finished(file)) }
        try prepareFolder()
        let part = partial(item)
        if partialBytes(of: item) > item.bytes { try? FileManager.default.removeItem(at: part) }

        var tries = 0
        while partialBytes(of: item) < item.bytes {
            tries += 1
            let isWhole = try await fetchRest(of: item, into: part, report)
            // The server couldn't continue, so what was there is gone and the file starts over, once.
            if !isWhole, tries > 1 { throw EgressError.wrongSize }
        }

        report(.checking)
        let sum = try Checksum.sha256(of: part)
        guard sum == item.sha256 else {
            // Continuing a wrong file can't make it right.
            try? FileManager.default.removeItem(at: part)
            throw EgressError.wrongChecksum
        }
        try Task.checkCancellation()
        let file = target(item)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: part, to: file)
        report(.finished(file))
    }

    private func prepareFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if canImport(Darwin)
        // Models can be downloaded again, so they don't belong in backups.
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        #endif
    }

    /// False when the server refused to continue and the partial file was dropped.
    private func fetchRest(
        of item: DownloadItem, into part: URL, _ report: @escaping @Sendable (DownloadEvent) -> Void
    ) async throws -> Bool {
        guard policy.allows(item.url) else { throw EgressError.hostNotAllowed }
        let have = partialBytes(of: item)
        let missing = item.bytes - have
        if let free = freeSpace(folder), free < missing + Self.reserve {
            throw EgressError.notEnoughSpace(needed: missing, free: free)
        }
        if !FileManager.default.fileExists(atPath: part.path) {
            guard FileManager.default.createFile(atPath: part.path, contents: nil) else { throw EgressError.fileProblem }
        }
        let sink = try FileSink(part, startingAt: have, total: item.bytes, report)
        defer { sink.close() }

        var request = Transfer.request(item.url)
        if have > 0 { request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        let transfer = Transfer(
            request, limits: limits, mayRedirect: { [policy] in policy.allowsDownloadRedirect(to: $0) },
            handler: Transfer.Handler(
                response: { response in
                    switch response.statusCode {
                    case 200:
                        // The whole file, whatever we asked for.
                        try sink.restart()
                    case 206:
                        let range = response.value(forHTTPHeaderField: "Content-Range") ?? ""
                        guard range.hasPrefix("bytes \(have)-"), range.hasSuffix("/\(item.bytes)") else {
                            throw EgressError.wrongSize
                        }
                    case let status:
                        throw EgressError.badStatus(status)
                    }
                    let length = response.expectedContentLength
                    if length > 0, sink.received + length != item.bytes { throw EgressError.wrongSize }
                },
                data: { try sink.write($0) }))
        do {
            _ = try await transfer.run(log: log)
        } catch EgressError.badStatus(416) {
            try? FileManager.default.removeItem(at: part)
            return false
        } catch EgressError.wrongSize where have > 0 {
            try? FileManager.default.removeItem(at: part)
            return false
        }
        // A connection that closes early looks like a normal end.
        guard sink.received == item.bytes else { throw EgressError.offline }
        return true
    }
}

/// Writes what arrives, and reports progress a few times a second.
private final class FileSink: @unchecked Sendable {
    private let handle: FileHandle
    private let total: Int64
    private let report: @Sendable (DownloadEvent) -> Void
    private let lock = NSLock()
    private var count: Int64
    private var lastReport: ContinuousClock.Instant?

    init(
        _ file: URL, startingAt offset: Int64, total: Int64, _ report: @escaping @Sendable (DownloadEvent) -> Void
    ) throws {
        do {
            handle = try FileHandle(forWritingTo: file)
            try handle.seek(toOffset: UInt64(offset))
        } catch { throw EgressError.fileProblem }
        count = offset
        self.total = total
        self.report = report
        report(.progress(received: offset, total: total))
    }

    var received: Int64 { lock.withLock { count } }

    func restart() throws {
        try lock.withLock {
            guard count > 0 else { return }
            do {
                try handle.truncate(atOffset: 0)
                try handle.seek(toOffset: 0)
            } catch { throw EgressError.fileProblem }
            count = 0
        }
    }

    func write(_ data: Data) throws {
        let news: Int64? = try lock.withLock {
            guard count + Int64(data.count) <= total else { throw EgressError.wrongSize }
            do { try handle.write(contentsOf: data) } catch CocoaError.fileWriteOutOfSpace {
                throw EgressError.notEnoughSpace(needed: total - count, free: 0)
            } catch { throw EgressError.fileProblem }
            count += Int64(data.count)
            let now = ContinuousClock.now
            if let lastReport, now - lastReport < .milliseconds(200), count < total { return nil }
            lastReport = now
            return count
        }
        if let news { report(.progress(received: news, total: total)) }
    }

    func close() { try? handle.close() }
}
