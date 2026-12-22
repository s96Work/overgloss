import Foundation
import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Routing")
struct RoutingTests {
    @Test("16: a pair Apple supports goes to Apple, even when the local AI is installed")
    func appleFirst() async {
        let router = EngineRouter(order: [FakeEngine(id: .apple), FakeEngine(id: .hyMT3)])
        #expect(await router.route(from: tag("ko"), to: tag("en")) == .engine(.apple))
    }

    @Test("17: a missing Apple pack is offered even when the local AI is ready")
    func applePackMissing() async {
        let router = EngineRouter(order: [
            FakeEngine(id: .apple, support: .needsDownload), FakeEngine(id: .hyMT3),
        ])
        #expect(await router.route(from: tag("ja"), to: tag("en")) == .offerDownload(.apple, readyNow: .hyMT3))
    }

    @Test("17: with Apple as the only engine, its pack is offered alone")
    func onlyApplePackMissing() async {
        let router = EngineRouter(order: [FakeEngine(id: .apple, support: .needsDownload)])
        #expect(await router.route(from: tag("ja"), to: tag("en")) == .offerDownload(.apple, readyNow: nil))
    }

    @Test("18: a pair Apple lacks goes to the local AI, or its download is offered")
    func localAI() async {
        let apple = FakeEngine(id: .apple, support: .unsupported)
        let ready = EngineRouter(order: [apple, FakeEngine(id: .hyMT3)])
        #expect(await ready.route(from: tag("bn"), to: tag("en")) == .engine(.hyMT3))
        let missing = EngineRouter(order: [apple, FakeEngine(id: .hyMT3, support: .needsDownload)])
        #expect(await missing.route(from: tag("bn"), to: tag("en")) == .offerDownload(.hyMT3, readyNow: nil))
    }

    @Test("19: a cloud engine is never picked unless the user selected it")
    func neverCloud() async {
        let cloudID = EngineID(rawValue: "cloud")
        let engines = [
            FakeEngine(id: .apple, support: .unsupported),
            FakeEngine(id: cloudID, privacy: .cloud(provider: "Example")),
        ]
        #expect(await EngineRouter(order: engines).route(from: tag("bn"), to: tag("en")) == .noEngine)
        #expect(EngineRouter(order: engines).engine(cloudID) == nil)
        let selected = EngineRouter(order: engines, selectedCloudEngine: cloudID)
        #expect(await selected.route(from: tag("bn"), to: tag("en")) == .engine(cloudID))
    }

    @Test("an unknown source skips engines that need to know it")
    func unknownSource() async {
        let apple = FakeEngine(id: .apple)
        #expect(await EngineRouter(order: [apple]).route(from: nil, to: tag("en")) == .noEngine)
        let both = EngineRouter(order: [apple, FakeEngine(id: .hyMT3, needsSourceLanguage: false)])
        #expect(await both.route(from: nil, to: tag("en")) == .engine(.hyMT3))
    }
}

@Suite("Cache")
struct CacheTests {
    private func key(_ text: String, engine: EngineID = .apple, version: String = "1") -> TranslationCache.Key {
        TranslationCache.Key(text: text, source: tag("ko"), target: tag("en"), engine: engine, engineVersion: version)
    }

    @Test("spacing and Unicode form don't matter, engine and version do")
    func keys() async {
        let cache = TranslationCache()
        await cache.store("Save file", for: key("파일  저장\n"))
        #expect(await cache.value(for: key("파일 저장")) == "Save file")
        #expect(await cache.value(for: key("파일 저장".decomposedStringWithCanonicalMapping)) == "Save file")
        #expect(await cache.value(for: key("파일 저장", version: "2")) == nil)
        #expect(await cache.value(for: key("파일 저장", engine: .hyMT3)) == nil)
    }

    @Test("the least recently used entry goes first")
    func eviction() async {
        let cache = TranslationCache(capacity: 2)
        await cache.store("A", for: key("a"))
        await cache.store("B", for: key("b"))
        _ = await cache.value(for: key("a"))
        await cache.store("C", for: key("c"))
        #expect(await cache.value(for: key("a")) == "A")
        #expect(await cache.value(for: key("b")) == nil)
        #expect(await cache.count == 2)
    }
}
