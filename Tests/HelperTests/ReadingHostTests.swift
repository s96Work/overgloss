import Foundation
import Testing

@testable import HelperCore

private final class CountingReader: NativeReader, @unchecked Sendable {
    let name: String
    let pause: TimeInterval
    init(_ name: String, pause: TimeInterval = 0) {
        self.name = name
        self.pause = pause
    }
    func read(width: Int, height: Int, pixels: Data, isRaw: Bool) -> ReadLineResult {
        Thread.sleep(forTimeInterval: pause)
        return ReadLineResult(words: [.init(text: name, confidence: 90, left: 0, right: width)])
    }
}

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []
    func add(_ name: String) { lock.withLock { names.append(name) } }
    var all: [String] { lock.withLock { names } }
}

extension ReadingHost {
    fileprivate func read(_ model: String, width: Int = 4, bytes: Int? = nil) async -> Result<ReadLineResult, HelperFailure> {
        await withCheckedContinuation { done in
            read(ReadLineRequest(width: width, height: 2, model: model), pixels: Data(count: bytes ?? width * 2)) { done.resume(returning: $0) }
        }
    }
}

@Suite("Reading in the helper")
struct ReadingHostTests {
    private func file(_ content: String = "data") throws -> FileHandle {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data(content.utf8))
        try pipe.fileHandleForWriting.close()
        return pipe.fileHandleForReading
    }

    @Test("asks for a model it doesn't have, and keeps the one it gets")
    func loading() async throws {
        let opened = Log()
        let host = ReadingHost { name, data in
            opened.add("\(name) \(data.count)")
            return CountingReader(name)
        }
        #expect(await host.read("ben@1") == .failure(.noModel))
        #expect(host.load(try file(), id: "ben@1") == .success(true))
        for _ in 0..<3 { #expect(try await host.read("ben@1").get().text == "ben") }
        #expect(await host.read("ben@2") == .failure(.noModel))
        // One reader is enough for lines that come one after the other.
        #expect(opened.all == ["ben 4"])
        host.release()
        #expect(await host.read("ben@1") == .failure(.noModel))
        #expect(host.load(try file(""), id: "tam@1") == .failure(.loadFailed))
    }

    @Test("30: a blank result is retried once in raw-line mode")
    func raw() async throws {
        let modes = Log()
        let host = ReadingHost { name, _ in BlankReader(isBlank: name == "pan", modes) }
        _ = host.load(try file(), id: "pan@1")
        _ = host.load(try file(), id: "ben@1")
        #expect(try await host.read("pan@1").get().words.isEmpty)
        #expect(modes.all == ["line", "raw"])
        #expect(try await host.read("ben@1").get().text == "raw")
        #expect(modes.all == ["line", "raw", "line", "raw"])
    }

    @Test("pixels that don't fit the size are refused")
    func sizes() async throws {
        let host = ReadingHost { name, _ in CountingReader(name) }
        _ = host.load(try file(), id: "ben@1")
        #expect(await host.read("ben@1", bytes: 7) == .failure(.failed))
        #expect(await host.read("ben@1", width: 0) == .failure(.failed))
        #expect(await host.read("ben@1", width: Int.max / 2, bytes: 8) == .failure(.failed))
    }

    @Test("an idle host gives everything back")
    func idle() async throws {
        let host = ReadingHost(idle: .milliseconds(80)) { name, _ in CountingReader(name) }
        _ = host.load(try file(), id: "ben@1")
        #expect(try await host.read("ben@1").get().words.count == 1)
        try await Task.sleep(for: .milliseconds(400))
        #expect(await host.read("ben@1") == .failure(.noModel))
    }

    @Test("a line is read while the model writes a long translation")
    func besideTranslation() async throws {
        let models = ModelHost { _, _ in EndlessModel() }
        _ = await withCheckedContinuation { done in
            models.load(FileHandle.nullDevice, ModelSpec(id: "a", contextTokens: 512)) { done.resume(returning: $0) }
        }
        let ticket = UUID()
        async let writing = withCheckedContinuation { (done: CheckedContinuation<Result<GenerateResult, HelperFailure>, Never>) in
            models.generate(
                ticket,
                GenerateRequest(
                    modelID: "a", before: "", text: "x", after: "", measured: "x", lengthFactor: 3, extraTokens: 64,
                    sampling: Sampling(temperature: 0.7, topP: 0.6, topK: 20, repeatPenalty: 1.05, seed: 1)), wrote: { _ in }
            ) { done.resume(returning: $0) }
        }
        // The other task may not have asked yet.
        for _ in 0..<400 where models.health.open == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let host = ReadingHost { name, _ in CountingReader(name) }
        _ = host.load(try file(), id: "ben@1")
        #expect(try await host.read("ben@1").get().text == "ben")
        #expect(models.health.open == 1)
        models.cancel(ticket)
        #expect(await writing == .failure(.cancelled))
    }
}

private final class EndlessModel: NativeModel, @unchecked Sendable {
    let isOnGPU = false
    func generate(_ request: GenerateRequest, shouldStop: @escaping () -> Bool, wrote: @escaping (String) -> Void) throws -> GenerateResult {
        while !shouldStop() { Thread.sleep(forTimeInterval: 0.005) }
        throw HelperFailure.cancelled
    }
}

/// Reads nothing at first, or never.
private final class BlankReader: NativeReader, @unchecked Sendable {
    let isBlank: Bool
    let modes: Log
    init(isBlank: Bool, _ modes: Log) {
        self.isBlank = isBlank
        self.modes = modes
    }
    func read(width: Int, height: Int, pixels: Data, isRaw: Bool) -> ReadLineResult {
        modes.add(isRaw ? "raw" : "line")
        return ReadLineResult(words: isRaw && !isBlank ? [.init(text: "raw", confidence: 90, left: 0, right: 4)] : [])
    }
}
