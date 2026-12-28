
import Foundation
import HelperCore
import OverglossCore
import Testing

@testable import Egress
@testable import EngineLlama

func tag(_ code: String) -> LanguageTag { LanguageTag(bcp47: code) }

@Suite("Local AI: models")
struct ModelCatalogTests {
    @Test("every model has an exact address the downloader accepts, a size and a checksum")
    func catalogue() throws {
        for model in ModelCatalog.all {
            #expect(model.address.scheme == "https" && model.address.host == "huggingface.co")
            #expect(EgressPolicy.models.hosts.contains("huggingface.co"))
            let parts = model.address.pathComponents
            #expect(parts[1] == "tencent" && parts[3] == "resolve")
            #expect(parts[4].count == 40 && parts[4].allSatisfy(\.isHexDigit))
            #expect(model.fileName.hasSuffix(".gguf"))
            #expect(model.sha256.count == 64 && model.sha256.allSatisfy(\.isHexDigit))
            #expect(model.bytes > 1_000_000_000)
            #expect(model.id.contains(parts[4].prefix(7)), "a new file needs a new ID, or old speeds stay")
        }
        #expect(ModelCatalog.all.map(\.bytes) == ModelCatalog.all.map(\.bytes).sorted())
    }

    @Test("the small model is suggested first, the 7B only with enough memory and speed")
    func suggestions() {
        let small = ModelCatalog.small.id, medium = ModelCatalog.medium.id
        #expect(ModelAdvisor(memory: 64).suggestion(installed: []) == ModelCatalog.small)
        #expect(ModelAdvisor(memory: 64).suggestion(installed: [small]) == nil, "not measured yet")
        // 40 tokens a second is about 15 for a model 2.7 times the size.
        #expect(ModelAdvisor(memory: 16, speeds: [small: 40]).suggestion(installed: [small]) == ModelCatalog.medium)
        #expect(ModelAdvisor(memory: 16, speeds: [small: 25]).suggestion(installed: [small]) == nil)
        #expect(ModelAdvisor(memory: 8, speeds: [small: 90]).suggestion(installed: [small]) == nil)
        #expect(ModelAdvisor(memory: 16, speeds: [small: 40]).suggestion(installed: [small, medium]) == nil)
        #expect(ModelAdvisor(memory: 16).suitable == [ModelCatalog.small, ModelCatalog.medium])
        #expect(ModelAdvisor(memory: 32).suitable.count == 3)
    }

    @Test("the model in use is the user's choice, else the best one that keeps up")
    func inUse() {
        let small = ModelCatalog.small, medium = ModelCatalog.medium, large = ModelCatalog.large
        let both: Set = [small.id, medium.id]
        #expect(ModelAdvisor(memory: 16).modelInUse(installed: [], chosen: nil) == nil)
        #expect(ModelAdvisor(memory: 16).modelInUse(installed: both, chosen: nil) == medium)
        #expect(ModelAdvisor(memory: 16, speeds: [medium.id: 5]).modelInUse(installed: both, chosen: nil) == small)
        #expect(ModelAdvisor(memory: 16, speeds: [medium.id: 5]).modelInUse(installed: both, chosen: medium.id) == medium)
        #expect(ModelAdvisor(memory: 16, speeds: [medium.id: 5]).modelInUse(installed: [medium.id], chosen: small.id) == medium)
        #expect(ModelAdvisor(memory: 64).modelInUse(installed: [small.id, large.id], chosen: nil) == small)
        #expect(ModelAdvisor(memory: 64).modelInUse(installed: [large.id], chosen: nil) == large)
    }
}

@Suite("Local AI: languages and prompts")
struct PromptTests {
    @Test("names come from the model card")
    func names() throws {
        #expect(HyLanguages.entry(for: tag("bn"))?.english == "Bengali")
        #expect(HyLanguages.entry(for: tag("bn-BD"))?.chinese == "孟加拉语")
        #expect(HyLanguages.entry(for: tag("zh-TW"))?.english == "Traditional Chinese")
        #expect(HyLanguages.entry(for: tag("zh"))?.english == "Chinese")
        #expect(HyLanguages.entry(for: tag("fil"))?.english == "Filipino")
        #expect(HyLanguages.entry(for: tag("no"))?.english == "Norwegian")
        #expect(HyLanguages.entry(for: tag("nn"))?.english == "Norwegian Nynorsk")
        #expect(HyLanguages.entry(for: tag("kk"))?.english == "Cyrillic Kazakh")
        #expect(HyLanguages.entry(for: tag("kk-Arab"))?.english == "Arabic Kazakh")
        #expect(HyLanguages.entry(for: tag("mn"))?.english == "Cyrillic Mongolian")
        #expect(HyLanguages.entry(for: tag("tlh")) == nil)
        #expect(HyLanguages.targets.count == 99)
        #expect(Set(HyLanguages.targets.map(\.withoutRegion)).count == 99, "each stands for one line in the list")
    }

    @Test("18: pairs")
    func pairs() {
        #expect(HyLanguages.canTranslate(from: .english, to: tag("bn")))
        #expect(HyLanguages.canTranslate(from: nil, to: tag("bn")))
        #expect(!HyLanguages.canTranslate(from: .english, to: tag("tlh")))
        #expect(!HyLanguages.canTranslate(from: tag("tlh"), to: .english))
        #expect(!HyLanguages.canTranslate(from: .english, to: tag("en-GB")))
        #expect(!HyLanguages.canTranslate(from: .english, to: tag("mvf")))
        #expect(HyLanguages.canTranslate(from: tag("zh-Hans"), to: tag("zh-Hant")))
    }

    private func builder(_ model: AIModel = ModelCatalog.small, _ target: String = "bn") throws -> PromptBuilder {
        PromptBuilder(model: model, target: try #require(HyLanguages.entry(for: tag(target))))
    }

    @Test("the plain prompt is word for word the makers'")
    func plain() throws {
        let request = try builder().plain("Save changes?")
        #expect(
            request.text
                == "Translate the following text into Bengali. Note that you should only output the translated result without any additional explanation:\n\nSave changes?")
        #expect(request.before == "<｜hy_begin▁of▁sentence｜><｜hy_User｜>")
        #expect(request.after == "<｜hy_Assistant｜>")
        #expect(request.sampling == Sampling(temperature: 0.7, topP: 0.6, topK: 20, repeatPenalty: 1.05, seed: 1))
        #expect(request.measured == "Save changes?" && request.lengthFactor == 9 && request.extraTokens == 64)
        #expect(try builder().plain("x", seed: 1).sampling.seed == 2)
        #expect(try builder(ModelCatalog.medium).plain("x").after == "<|extra_0|>")
        #expect(try builder(ModelCatalog.large).plain("x").sampling.topP == 1)
        #expect(try builder(ModelCatalog.small, "my").plain("x").lengthFactor == 14)
        #expect(try builder(ModelCatalog.small, "ko").plain("x").lengthFactor == 4)
    }

    @Test("the background prompt is the Chinese one")
    func background() throws {
        let request = try builder().withBackground("Run", ["Build finished", "3 warnings"])
        #expect(
            request.text
                == "【背景信息】\nBuild finished\n3 warnings\n\n请结合背景信息将以下文本翻译为 孟加拉语。\n\n【待翻译文本】\nRun")
        #expect(request.measured == "Run")
    }

    @Test("only labels get a background")
    func short() {
        #expect(PromptBuilder.isShort("Run"))
        #expect(PromptBuilder.isShort("다시 시도"))
        #expect(!PromptBuilder.isShort("Do you want to save"))
        #expect(!PromptBuilder.isShort("Open %@"))
        #expect(!PromptBuilder.isShort("ファイルを保存できませんでした。もう一度やり直してください。"))
    }

    @Test("166: the question to the local AI is the same when the app speaks Korean")
    func questionInKorean() throws {
        let english = try builder().plain("Save")
        #expect(try InterfaceLanguage.$scoped.withValue(.korean) { try builder().plain("Save") } == english)
    }

    @Test("long text is cut at good places and nothing is lost")
    func pieces() {
        let text = (0..<60).map { "Sentence number \($0) says something of medium length." }.joined(separator: " ")
        let pieces = PromptBuilder.pieces(of: text)
        #expect(pieces.count == 3)
        #expect(pieces.joined() == text)
        #expect(pieces.dropLast().allSatisfy { $0.hasSuffix(".") && $0.count <= 1200 })
        #expect(PromptBuilder.pieces(of: String(repeating: "字", count: 2500)).map(\.count) == [1200, 1200, 100])
        #expect(PromptBuilder.pieces(of: "short") == ["short"])
    }
}
