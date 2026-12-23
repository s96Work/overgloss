import Egress
import Foundation
import HelperCore
import OverglossCore
import Testing

@testable import OCRTesseract

#if canImport(TesseractRuntime)
import TesseractRuntime
#endif

/// Plays the helper's part.
private actor ScriptedReading: ReadingConnection {
    private var loaded: Set<String> = []
    private(set) var loads: [String] = []
    private(set) var reads = 0
    /// Crashes before these reads, by their number.
    private let crashes: Set<Int>
    private let hangs: Bool
    private let words: @Sendable (String) -> [ReadLineResult.Word]
    private var hanging: CheckedContinuation<Void, Never>?

    init(crashes: Set<Int> = [], hangs: Bool = false, words: @escaping @Sendable (String) -> [ReadLineResult.Word]) {
        self.crashes = crashes
        self.hangs = hangs
        self.words = words
    }

    func loadReadingModel(_ file: FileHandle, id: String) async throws {
        try await Task.sleep(for: .milliseconds(5))
        loads.append(id)
        loaded.insert(id)
    }

    func readLine(_ request: ReadLineRequest, pixels: Data) async throws -> ReadLineResult {
        reads += 1
        if crashes.contains(reads) {
            loaded = []
            throw HelperFailure.stopped
        }
        guard loaded.contains(request.model) else { throw HelperFailure.noModel }
        if hangs {
            await withCheckedContinuation { hanging = $0 }
            throw HelperFailure.stopped
        }
        return ReadLineResult(words: words(request.model))
    }

    nonisolated func quit() { Task { await wake() } }
    private func wake() {
        hanging?.resume()
        hanging = nil
    }
}

@Suite("Reading through the helper")
struct ReadingSessionTests {
    private let line = GrayImage(width: 40, height: 20, pixels: [UInt8](repeating: 255, count: 800))
    private let bengali = LanguageTag(bcp47: "bn")

    private func reader(_ helper: ScriptedReading, limit: Duration = .seconds(5)) throws -> TesseractLineReader {
        let shelf = ReadingShelf(), entry = try #require(ReadingCatalog.entry(for: bengali))
        let file = URL(fileURLWithPath: #filePath)
        shelf.update([entry.data: file, ReadingCatalog.english: file])
        return TesseractLineReader(session: ReadingSession(helper: helper, shelf: shelf, limit: limit), shelf: shelf)
    }

    @Test("sends the data once, however many lines ask for it, and English only when something looks like it")
    func loadsOnce() async throws {
        let helper = ScriptedReading { _ in [.init(text: "ফাইল", confidence: 95, left: 0, right: 30)] }
        let reader = try reader(helper), line = line, bengali = bengali
        await withTaskGroup(of: Int.self) { group in
            for _ in 0..<6 { group.addTask { (try? await reader.read(line, as: bengali))?.count ?? 0 } }
            for await count in group { #expect(count == 1) }
        }
        #expect(await helper.loads.count == 1)
        #expect(await helper.loads.first?.hasPrefix("ben@") == true)
    }

    @Test("English words come from the English data")
    func english() async throws {
        let helper = ScriptedReading { model in
            model.hasPrefix("eng")
                ? [.init(text: "Firefox", confidence: 93, left: 0, right: 70)]
                : [.init(text: "8া", confidence: 20, left: 0, right: 70), .init(text: "খুলুন", confidence: 95, left: 80, right: 120)]
        }
        #expect(try await reader(helper).read(line, as: bengali).map(\.text) == ["Firefox", "খুলুন"])
    }

    @Test("one crash is survived, a second one with the same line isn't")
    func crash() async throws {
        let word: @Sendable (String) -> [ReadLineResult.Word] = { _ in [.init(text: "ফাইল", confidence: 95, left: 0, right: 30)] }
        let once = ScriptedReading(crashes: [2], words: word)
        #expect(try await reader(once).read(line, as: bengali).count == 1)
        let twice = ScriptedReading(crashes: [2, 3, 4], words: word)
        await #expect(throws: HelperFailure.stopped) { try await reader(twice).read(line, as: bengali) }
    }

    @Test("impossible numbers from the helper do no harm")
    func impossibleNumbers() async throws {
        let helper = ScriptedReading { model in
            model.hasPrefix("eng")
                ? [.init(text: "Firefox", confidence: .max, left: .min, right: .max)]
                : [.init(text: "8া", confidence: .min, left: .max, right: .max), .init(text: "খুলুন", confidence: .max, left: .min, right: .max)]
        }
        let words = try await reader(helper).read(line, as: bengali)
        #expect(!words.isEmpty)
        #expect(words.allSatisfy { (0...100).contains($0.confidence) && (0...40).contains($0.left) && (0...40).contains($0.right) })
    }

    @Test("a helper that hangs is ended")
    func hang() async throws {
        let helper = ScriptedReading(hangs: true) { _ in [] }
        await #expect(throws: HelperFailure.stopped) { try await reader(helper, limit: .milliseconds(50)).read(line, as: bengali) }
    }

    @Test("the catalogue is complete, pinned, and on the list of hosts")
    func catalogue() async throws {
        let all = ReadingCatalog.measured.map(\.data) + [ReadingCatalog.english]
        #expect(Set(all.map(\.id)).count == all.count && Set(all.map(\.fileName)).count == all.count)
        for data in all {
            #expect(data.address.scheme == "https" && data.address.host == "raw.githubusercontent.com")
            #expect(data.address.path.contains(data.revision) && data.revision.count == 40)
            #expect(data.sha256.count == 64 && data.bytes > 100_000)
        }
        let shelf = ReadingShelf(), session = ReadingSession(helper: ScriptedReading { _ in [] }, shelf: shelf)
        let reader = TesseractLineReader(session: session, shelf: shelf)
        #expect(await reader.state(of: bengali) == .missing(bytes: 11_045_427 + 4_113_088))
        #expect(await reader.state(of: .korean) == .unsupported)
    }
}

#if canImport(TesseractRuntime)
@Suite("Tesseract with files it can't use")
struct DamagedDataTests {
    @Test("empty and damaged language data is refused, also by several lines at once")
    func damaged() async {
        await withTaskGroup(of: Bool.self) { group in
            for size in [0, 1, 7, 200, 5000, 100_000, 5000, 5000] {
                group.addTask {
                    let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ size) })
                    return (try? TesseractReader(name: "ben", model: data)) == nil
                }
            }
            for await isRefused in group { #expect(isRefused) }
        }
    }
}
#endif
