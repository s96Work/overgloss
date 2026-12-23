import Foundation
import Testing

@testable import HelperCore

/// Writes "a b c …" until it is told to stop or has written `length` pieces.
private final class SlowModel: NativeModel, @unchecked Sendable {
    let isOnGPU = false
    let length: Int
    let onEnd: @Sendable () -> Void
    init(length: Int = 5, onEnd: @escaping @Sendable () -> Void = {}) {
        self.length = length
        self.onEnd = onEnd
    }
    deinit { onEnd() }

    func generate(
        _ request: GenerateRequest, shouldStop: @escaping () -> Bool, wrote: @escaping (String) -> Void
    ) throws -> GenerateResult {
        var text = ""
        for index in 0..<length {
            if shouldStop() { throw HelperFailure.cancelled }
            Thread.sleep(forTimeInterval: 0.01)
            text += "\(index) "
            wrote("\(index) ")
        }
        return GenerateResult(
            text: text, isComplete: true, promptTokens: 1, newTokens: length, firstMilliseconds: 1, writeMilliseconds: 10)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var number = 0
    var value: Int { lock.withLock { number } }
    func up() { lock.withLock { number += 1 } }
}

private func request(_ model: String = "a") -> GenerateRequest {
    GenerateRequest(
        modelID: model, before: "", text: "x", after: "", measured: "x", lengthFactor: 3, extraTokens: 64,
        sampling: Sampling(temperature: 0.7, topP: 0.6, topK: 20, repeatPenalty: 1.05, seed: 1))
}

extension ModelHost {
    fileprivate func load(_ id: String) async -> Result<LoadReport, HelperFailure> {
        await withCheckedContinuation { done in
            load(FileHandle.nullDevice, ModelSpec(id: id, contextTokens: 512)) { done.resume(returning: $0) }
        }
    }
    fileprivate func generate(_ ticket: UUID = UUID(), model: String = "a", wrote: @escaping @Sendable (String) -> Void = { _ in })
        async -> Result<GenerateResult, HelperFailure>
    {
        await withCheckedContinuation { done in
            generate(ticket, request(model), wrote: wrote) { done.resume(returning: $0) }
        }
    }
    fileprivate func waitUntilEmpty(within limit: Duration = .seconds(10)) async -> Bool {
        let end = ContinuousClock.now + limit
        while health.modelID != nil {
            if ContinuousClock.now > end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
}

@Suite("Helper: the model's host", .timeLimit(.minutes(1)))
struct ModelHostTests {
    private func times(idle: Duration = .seconds(60), pressure: Duration = .seconds(60)) -> ModelHost.Times {
        var times = ModelHost.Times()
        times.idle = idle
        times.idleUnderPressure = pressure
        times.update = .zero
        return times
    }

    @Test("text comes in pieces that grow, then the whole answer")
    func writes() async throws {
        let host = ModelHost(times: times()) { _, _ in SlowModel() }
        #expect(await host.generate() == .failure(.noModel))
        #expect(try await host.load("a").get().isOnGPU == false)
        let updates = Lines()
        let result = try await host.generate(wrote: { updates.add($0) }).get()
        #expect(result.text == "0 1 2 3 4 ")
        #expect(updates.all == ["0 ", "0 1 ", "0 1 2 ", "0 1 2 3 ", "0 1 2 3 4 "])
        #expect(host.health.modelID == "a" && host.health.open == 0)
        #expect(await host.generate(model: "b") == .failure(.noModel))
    }

    @Test("a second model replaces the first, the same one isn't loaded twice")
    func replaces() async throws {
        let opened = Counter(), closed = Counter()
        let host = ModelHost(times: times()) { _, _ in
            opened.up()
            return SlowModel { closed.up() }
        }
        _ = await host.load("a")
        _ = await host.load("a")
        #expect(opened.value == 1 && closed.value == 0)
        _ = await host.load("b")
        #expect(opened.value == 2 && closed.value == 1)
        #expect(host.health.modelID == "b")
    }

    @Test("cancelling stops the running request soon, and only that one")
    func cancels() async throws {
        let host = ModelHost(times: times()) { _, _ in SlowModel(length: 100) }
        _ = await host.load("a")
        let first = UUID(), second = UUID(), third = UUID()
        // How long one whole answer takes on this machine.
        let whole = await ContinuousClock().measure { _ = await host.generate() }
        let start = ContinuousClock.now
        async let one = host.generate(first)
        async let two = host.generate(second)
        async let three = host.generate(third)
        while host.health.open < 3 { try await Task.sleep(for: .milliseconds(1)) }
        host.cancel(first)
        host.cancel(second)
        host.cancel(UUID())
        let results = await (one, two, three)
        #expect(results.0 == .failure(.cancelled) && results.1 == .failure(.cancelled))
        #expect((try? results.2.get())?.newTokens == 100)
        #expect(ContinuousClock.now - start < whole * 2)
        #expect(host.health.open == 0)
    }

    @Test("a cancel that overtakes its request still counts, and the next request runs")
    func cancelsEarly() async throws {
        let host = ModelHost(times: times()) { _, _ in SlowModel(length: 100) }
        _ = await host.load("a")
        let ticket = UUID()
        host.cancel(ticket)
        #expect(await host.generate(ticket) == .failure(.cancelled))
        #expect((try? await host.generate().get())?.newTokens == 100)
    }

    @Test("switching models back and forth ends with the last one, and frees every other")
    func switches() async throws {
        let opened = Counter(), closed = Counter()
        let host = ModelHost(times: times()) { _, _ in
            opened.up()
            return SlowModel(onEnd: { closed.up() })
        }
        await withTaskGroup(of: Void.self) { group in
            for round in 0..<20 { group.addTask { _ = await host.load(round.isMultiple(of: 2) ? "a" : "b") } }
        }
        _ = await host.load("b")
        #expect(host.health.modelID == "b" && opened.value - closed.value == 1)
        #expect((try? await host.generate(model: "b").get()) != nil)
        #expect(await host.generate(model: "a") == .failure(.noModel))
    }

    @Test("an idle model is released, a used one stays")
    func idle() async throws {
        let closed = Counter()
        let host = ModelHost(times: times(idle: .milliseconds(3500))) { _, _ in SlowModel(length: 2) { closed.up() } }
        _ = await host.load("a")
        // Longer than the idle time in all. A pause can take much longer than it says while other tests compute.
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(500))
            #expect((try? await host.generate().get()) != nil)
        }
        #expect(closed.value == 0)
        #expect(await host.waitUntilEmpty())
        #expect(closed.value == 1)
        #expect(await host.generate() == .failure(.noModel))
    }

    @Test("a memory warning releases the model in the next pause, an emergency at once")
    func memory() async throws {
        let host = ModelHost(times: times(pressure: .milliseconds(80))) { _, _ in SlowModel(length: 100) }
        _ = await host.load("a")
        async let long = host.generate()
        while host.health.open < 1 { try await Task.sleep(for: .milliseconds(1)) }
        host.memoryPressure(isCritical: false)
        #expect((try? await long.get()) != nil)
        #expect(await host.waitUntilEmpty())

        host.memoryIsFine()
        _ = await host.load("a")
        let start = ContinuousClock.now
        async let running = host.generate()
        async let waiting = host.generate()
        while host.health.open < 2 { try await Task.sleep(for: .milliseconds(1)) }
        host.memoryPressure(isCritical: true)
        let results = await (running, waiting)
        #expect(results.0 == .failure(.lowMemory) && results.1 == .failure(.lowMemory))
        #expect(ContinuousClock.now - start < .milliseconds(800))
        #expect(await host.waitUntilEmpty())
    }

    @Test("a model that can't be opened says so, and names memory when that is short")
    func failsToOpen() async {
        struct Broken: Error {}
        let host = ModelHost(times: times()) { _, _ in throw Broken() }
        #expect(await host.load("a") == .failure(.loadFailed))
        host.memoryPressure(isCritical: false)
        #expect(await host.load("a") == .failure(.lowMemory))
        #expect(host.health.modelID == nil)
    }

    @Test("answers survive the way through JSON")
    func messages() throws {
        let request = request()
        #expect(try JSONDecoder().decode(GenerateRequest.self, from: JSONEncoder().encode(request)) == request)
        let failed = HelperReply<LoadReport>(.failure(.lowMemory))
        #expect(HelperReply<LoadReport>.decode(failed.data) == .failure(.lowMemory))
        let good = HelperReply<LoadReport>(.success(LoadReport(milliseconds: 5, isOnGPU: true)))
        #expect(HelperReply<LoadReport>.decode(good.data) == .success(LoadReport(milliseconds: 5, isOnGPU: true)))
        #expect(HelperReply<LoadReport>.decode(Data("nonsense".utf8)) == .failure(.failed))
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []
        var all: [String] { lock.withLock { stored } }
        func add(_ line: String) { lock.withLock { stored.append(line) } }
    }
}
