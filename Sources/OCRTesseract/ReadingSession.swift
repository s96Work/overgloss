import Foundation
import HelperCore
import OverglossCore

/// Reads lines through the helper: gives it the language data it asks for, tries again after a crash,
/// and ends a helper that hangs.
public actor ReadingSession {
    private let helper: any ReadingConnection
    private let shelf: ReadingShelf
    private let log: any DiagnosticLogging
    /// A line takes some 30 ms. After this long the helper hangs. Start value.
    private let limit: Duration
    private var loading: [String: Task<Void, any Error>] = [:]
    /// Held while a line is read again after a crash, so that a line that crashes the helper
    /// takes no other one with it twice.
    private var isRepeating = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init(
        helper: any ReadingConnection, shelf: ReadingShelf, limit: Duration = .seconds(10), log: any DiagnosticLogging = NoLog()
    ) {
        self.helper = helper
        self.shelf = shelf
        self.limit = limit
        self.log = log
    }

    func read(_ line: GrayImage, with data: ReadingData) async throws -> [ReadWord] {
        let request = ReadLineRequest(width: line.width, height: line.height, model: data.id), pixels = Data(line.pixels)
        do {
            return try await ask(request, pixels, data)
        } catch HelperFailure.stopped {
            try Task.checkCancellation()
            await takeTurn()
            defer { endTurn() }
            log.record(.helperStopped)
            return try await ask(request, pixels, data)
        }
    }

    private func ask(_ request: ReadLineRequest, _ pixels: Data, _ data: ReadingData) async throws -> [ReadWord] {
        var loads = 0
        while true {
            do {
                let helper = helper
                let result = try await withLimit { try await helper.readLine(request, pixels: pixels) }
                // The helper reads what is on the screen, so the app doesn't trust its numbers either.
                func inside(_ number: Int, _ end: Int) -> Int { min(max(number, 0), end) }
                return result.words.map {
                    ReadWord(
                        ReadTextRepair.repaired($0.text), confidence: inside($0.confidence, 100),
                        left: inside($0.left, request.width), right: inside($0.right, request.width))
                }
            } catch HelperFailure.noModel where loads < 2 {
                loads += 1
                try await load(data)
            }
        }
    }

    /// Several lines ask for the same data at once. It is sent once.
    private func load(_ data: ReadingData) async throws {
        if let running = loading[data.id] { return try await running.value }
        let helper = helper, file = shelf.file(of: data)
        let task = Task {
            guard let file, let handle = try? FileHandle(forReadingFrom: file) else { throw HelperFailure.noModel }
            defer { try? handle.close() }
            try await helper.loadReadingModel(handle, id: data.id)
        }
        loading[data.id] = task
        defer { loading[data.id] = nil }
        try await task.value
    }

    private func withLimit<Value: Sendable>(_ work: @Sendable () async throws -> Value) async throws -> Value {
        let watchdog = Task { [helper, limit] in
            try await Task.sleep(for: limit)
            helper.quit()
        }
        defer { watchdog.cancel() }
        return try await work()
    }

    private func takeTurn() async {
        if isRepeating { await withCheckedContinuation { waiting.append($0) } } else { isRepeating = true }
    }

    private func endTurn() { if waiting.isEmpty { isRepeating = false } else { waiting.removeFirst().resume() } }
}

/// Tesseract, as the router sees it.
public struct TesseractLineReader: LineReading {
    private let session: ReadingSession
    private let shelf: ReadingShelf

    public init(session: ReadingSession, shelf: ReadingShelf) {
        self.session = session
        self.shelf = shelf
    }

    public func state(of language: LanguageTag) async -> LineReaderState {
        guard let entry = ReadingCatalog.entry(for: language) else { return .unsupported }
        let missing = shelf.missing(for: entry)
        return missing.isEmpty ? .ready : .missing(bytes: missing.reduce(0) { $0 + $1.bytes })
    }

    public func bestHeight(for language: LanguageTag) -> Double { ReadingCatalog.entry(for: language)?.height ?? 48 }

    public func confirms(_ latin: String, on line: GrayImage) async -> Bool {
        guard let words = try? await session.read(line, with: ReadingCatalog.english) else { return false }
        return LineMerger.confirms(words, latin)
    }

    public func read(_ line: GrayImage, as language: LanguageTag) async throws -> [ReadWord] {
        guard let entry = ReadingCatalog.entry(for: language) else { return [] }
        let isRightToLeft = language.scripts.contains(where: \.isRightToLeft)
        var words = try await session.read(line, with: entry.data)
        if LineMerger.needsEnglish(words) {
            let english = try await session.read(line, with: ReadingCatalog.english)
            words = LineMerger.merge(own: words, english: english, isRightToLeft: isRightToLeft)
        }
        return LineMerger.finished(words, as: language)
    }
}
