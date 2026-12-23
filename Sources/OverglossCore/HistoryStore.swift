import Foundation

/// The only thing in the app that writes screen text to the disk, and only while the user has the history
/// switched on (docs/04). One JSON text file, readable for this user alone, left out of backups and Spotlight.
///
/// Nothing is kept in memory: every call reads the file again.
public final class HistoryStore: @unchecked Sendable {
    /// Spotlight leaves folders with this ending alone.
    public static let folderName = "History.noindex"

    private let folder: URL
    private let file: URL
    private let unfinished: URL
    private let maxBytes: Int
    private let now: @Sendable () -> Date
    private let policyLock = NSLock()
    private var currentPolicy: HistoryPolicy
    /// One reader or writer at a time.
    private let work = NSLock()

    /// Deletes what is too old before anything else. `maxBytes` is a start value, about 5,000 dialogs.
    public init(folder: URL, policy: HistoryPolicy, maxBytes: Int = 5_000_000, now: @escaping @Sendable () -> Date = { Date() }) {
        self.folder = folder
        self.maxBytes = maxBytes
        self.now = now
        file = folder.appendingPathComponent("history.jsonl")
        unfinished = folder.appendingPathComponent("history.new")
        currentPolicy = policy
        expire()
    }

    /// Counts at once, also for a translation that is just being finished.
    public var policy: HistoryPolicy {
        get { policyLock.withLock { currentPolicy } }
        set {
            let isShorter = policyLock.withLock {
                defer { currentPolicy = newValue }
                return newValue.days < currentPolicy.days
            }
            if isShorter { expire() }
        }
    }

    /// An entry with the ID of an earlier one takes its place. False when it wasn't written.
    @discardableResult
    public func record(_ entry: HistoryEntry) -> Bool {
        locked {
            guard policy.isOn, var line = try? Self.encoder.encode(entry), line.count < maxBytes / 2 else { return false }
            line.append(0x0A)
            guard prepareFolder(), append(line) else { return false }
            if size() > maxBytes {
                // Makes room for a while, so that this doesn't happen with every entry.
                var left = maxBytes * 4 / 5
                replace(with: read().filter { entry in
                    left -= ((try? Self.encoder.encode(entry).count) ?? 0) + 1
                    return left >= 0
                })
            }
            return true
        }
    }

    /// Newest first, without the ones that are too old.
    public func entries() -> [HistoryEntry] { locked { read() } }

    /// Without reading it. An empty history has no file.
    public var hasEntries: Bool { exists(file) }

    /// False when the file couldn't be changed, for example because the disk is full.
    @discardableResult
    public func delete(_ ids: Set<UUID>) -> Bool {
        locked {
            guard exists(file) else { return true }
            return replace(with: read().filter { !ids.contains($0.id) })
        }
    }

    @discardableResult
    public func deleteAll() -> Bool {
        locked {
            guard exists(folder) else { return true }
            return (try? FileManager.default.removeItem(at: folder)) != nil
        }
    }

    /// Takes everything out of the file that is too old. Called at the start and every few minutes.
    public func expire() {
        locked {
            // Left by a crash.
            if exists(unfinished) { try? FileManager.default.removeItem(at: unfinished) }
            guard exists(file) else { return }
            let all = readAll(), today = now(), oldest = cutOff(today)
            guard all.contains(where: { $0.date < oldest || $0.date > today }) || all.isEmpty else { return }
            replace(with: read())
        }
    }

    // MARK: - The file

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    /// Also waits for a second copy of the app.
    private func locked<Result>(_ body: () -> Result) -> Result {
        work.withLock {
            let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            if descriptor >= 0 { flock(descriptor, LOCK_EX) }
            defer { if descriptor >= 0 { close(descriptor) } }
            return body()
        }
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func cutOff(_ today: Date) -> Date { today - Double(max(1, policy.days)) * 86_400 }

    /// A date in the future comes from a clock that was wrong. It becomes today, so that it gets old too.
    private func read() -> [HistoryEntry] {
        let today = now(), oldest = cutOff(today)
        return readAll().compactMap { entry in
            var entry = entry
            if entry.date > today { entry.date = today }
            return entry.date < oldest ? nil : entry
        }.reversed()
    }

    /// In the order they were written. Of two with the same ID the later one counts, and damaged lines are skipped.
    private func readAll() -> [HistoryEntry] {
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return [] }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard let data = try? handle.readToEnd() else { return [] }
        let decoder = JSONDecoder()
        var seen: Set<UUID> = []
        return data.split(separator: 0x0A).reversed().compactMap { line in
            guard let entry = try? decoder.decode(HistoryEntry.self, from: Data(line)), seen.insert(entry.id).inserted else { return nil }
            return entry
        }.reversed()
    }

    private func prepareFolder() -> Bool {
        let isNew = !exists(folder)
        guard (try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return false }
        if isNew { leaveOutOfBackups(folder) }
        return true
    }

    private func leaveOutOfBackups(_ url: URL) {
        #if canImport(Darwin)
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
    }

    private func size() -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.intValue ?? 0
    }

    private static func write(_ data: Data, to descriptor: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let count = Foundation.write(descriptor, bytes.baseAddress.map { $0 + done }, bytes.count - done)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                done += count
            }
            return true
        }
    }

    /// Whole lines only: what couldn't be written completely is taken back.
    private func append(_ line: Data) -> Bool {
        let descriptor = open(file.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard let end = try? handle.seekToEnd() else { return false }
        if end == 0 { leaveOutOfBackups(file) }
        do {
            var text = line
            if end > 0 {
                try handle.seek(toOffset: end - 1)
                // Half a line from an earlier crash must not swallow this one.
                if try handle.read(upToCount: 1) != Data([0x0A]) { text.insert(0x0A, at: 0) }
            }
            guard Self.write(text, to: descriptor) else { throw CocoaError(.fileWriteUnknown) }
            return true
        } catch {
            try? handle.truncate(atOffset: end)
            return false
        }
    }

    /// Writes the entries, newest first, into a new file and puts it in place of the old one.
    @discardableResult
    private func replace(with entries: [HistoryEntry]) -> Bool {
        guard !entries.isEmpty else { return (try? FileManager.default.removeItem(at: folder)) != nil }
        try? FileManager.default.removeItem(at: unfinished)
        let descriptor = open(unfinished.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var text = Data()
        for entry in entries.reversed() {
            guard let line = try? Self.encoder.encode(entry) else { continue }
            text += line + [0x0A]
        }
        guard Self.write(text, to: descriptor), (try? handle.synchronize()) != nil,
            rename(unfinished.path, file.path) == 0
        else {
            try? FileManager.default.removeItem(at: unfinished)
            return false
        }
        leaveOutOfBackups(file)
        return true
    }
}
