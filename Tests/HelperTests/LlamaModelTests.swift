#if canImport(LlamaRuntime)
import Foundation
import HelperCore
import LlamaRuntime
import Testing

/// llama.cpp itself, with a tiny model made on the spot.
@Suite("Helper: llama.cpp", .serialized, .timeLimit(.minutes(2)))
struct LlamaModelTests {
    private func model(_ change: (inout Data) -> Void = { _ in }) throws -> LlamaModel {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tiny-\(UUID().uuidString).gguf")
        try TinyModel.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var data = try Data(contentsOf: file)
        change(&data)
        try data.write(to: file)
        let handle = try FileHandle(forReadingFrom: file)
        // The model outlives the handle and the file's name, as in the helper.
        defer { try? handle.close() }
        return try LlamaModel(handle, ModelSpec(id: "tiny", contextTokens: 1024, useGPU: false), threads: 1)
    }

    private func request(_ text: String, tokens: Int = 40, seed: UInt32 = 1, before: String = TinyModel.controlToken) -> GenerateRequest {
        GenerateRequest(
            modelID: "tiny", before: before, text: text, after: "<s>", measured: "", lengthFactor: 1, extraTokens: tokens,
            sampling: Sampling(temperature: 0.7, topP: 0.9, topK: 40, repeatPenalty: 1.05, seed: seed))
    }

    @Test("writes up to the limit, piece by piece, and the same again with the same seed")
    func writes() throws {
        let model = try model()
        #expect(!model.isOnGPU)
        var pieces: [String] = []
        let first = try model.generate(request("ab"), shouldStop: { false }, wrote: { pieces.append($0) })
        #expect(first.newTokens == 40 || first.isComplete)
        #expect(first.promptTokens == 3)
        #expect(pieces.count > 5 && pieces.joined() == first.text)
        #expect(first.firstMilliseconds > 0)
        let again = try model.generate(request("ab"), shouldStop: { false }, wrote: { _ in })
        #expect(again.text == first.text)
        #expect(try model.generate(request("ab", seed: 2), shouldStop: { false }, wrote: { _ in }).text != first.text)
    }

    @Test("text from the screen never becomes a control token or any other mark")
    func marks() throws {
        let model = try model()
        // 3 bytes for each "｜", and one token for every other character.
        #expect(model.countTokens(TinyModel.controlToken) == TinyModel.controlToken.utf8.count)
        for mark in ["<think>", "</think>", "/think", "</s>", "<s>"] {
            #expect(model.countTokens(mark) == mark.utf8.count, "\(mark)")
        }
        #expect(model.countTokens("ab") == 1)
        let plain = try model.generate(request(TinyModel.controlToken, tokens: 1), shouldStop: { false }, wrote: { _ in })
        #expect(plain.promptTokens == 2 + TinyModel.controlToken.utf8.count)
    }

    @Test("stops when asked, before it starts and while it writes, and works again afterwards")
    func stops() throws {
        let model = try model()
        #expect(throws: HelperFailure.cancelled) { try model.generate(request("ab"), shouldStop: { true }, wrote: { _ in }) }
        var count = 0
        #expect(throws: HelperFailure.cancelled) {
            try model.generate(request("ab", tokens: 500), shouldStop: { count > 3 }, wrote: { _ in count += 1 })
        }
        #expect(count < 10)
        #expect(try model.generate(request("ab"), shouldStop: { false }, wrote: { _ in }).newTokens > 1)
    }

    @Test("a long question is read in steps; one that doesn't fit is refused")
    func long() throws {
        let model = try model()
        let fits = try model.generate(
            request(String(repeating: "ab", count: 760), tokens: 20), shouldStop: { false }, wrote: { _ in })
        #expect(fits.promptTokens > 700)
        #expect(throws: HelperFailure.tooLong) {
            try model.generate(request(String(repeating: "ab", count: 1000)), shouldStop: { false }, wrote: { _ in })
        }
    }

    @Test("numbers that make no sense and huge texts end in an error or a short answer, never in a crash")
    func nonsense() throws {
        let model = try model()
        for (factor, extra) in [(1e300, 0), (-1e300, 0), (1, Int.min), (1, Int.max), (0, 0)] {
            let request = GenerateRequest(
                modelID: "tiny", before: TinyModel.controlToken, text: "ab", after: "<s>", measured: "ab", lengthFactor: factor,
                extraTokens: extra, sampling: Sampling(temperature: 0, topP: 0, topK: -5, repeatPenalty: 0.5, seed: .max))
            do { #expect(try model.generate(request, shouldStop: { false }, wrote: { _ in }).newTokens <= 1024) } catch HelperFailure.tooLong {}
        }
        #expect(throws: HelperFailure.tooLong) {
            try model.generate(request(String(repeating: "가", count: 2_000_000)), shouldStop: { false }, wrote: { _ in })
        }
        let odd = "a\u{0}b\u{FFFD}\u{10FFFF}\u{202E}"
        #expect(try model.generate(request(odd), shouldStop: { false }, wrote: { _ in }).newTokens >= 0)
        for size in [0, -1, Int.max] {
            #expect(throws: HelperFailure.loadFailed) { try LlamaModel(.nullDevice, ModelSpec(id: "x", contextTokens: size)) }
        }
    }

    @Test("a damaged file is refused")
    func damaged() {
        #expect(throws: HelperFailure.loadFailed) { try model { $0 = $0.prefix($0.count / 2) } }
        #expect(throws: HelperFailure.loadFailed) { try model { $0 = Data(repeating: 1, count: 5000) } }
        #expect(throws: HelperFailure.loadFailed) { try model { $0 = Data() } }
    }

    @Test("the host runs it like the helper does")
    func hosted() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tiny-\(UUID().uuidString).gguf")
        try TinyModel.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let host = ModelHost { try LlamaModel($0, $1, threads: 1) }
        let handle = try FileHandle(forReadingFrom: file)
        let loaded = await withCheckedContinuation { done in
            host.load(handle, ModelSpec(id: "tiny", contextTokens: 512, useGPU: false)) { done.resume(returning: $0) }
        }
        #expect((try? loaded.get())?.isOnGPU == false)
        let result = await withCheckedContinuation { done in
            host.generate(UUID(), request("ab"), wrote: { _ in }) { done.resume(returning: $0) }
        }
        #expect((try? result.get())?.text.isEmpty == false)
        await withCheckedContinuation { done in host.unload { done.resume() } }
        #expect(host.health.modelID == nil)
    }
}
#endif
