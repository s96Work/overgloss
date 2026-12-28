import Foundation
import HelperCore
import OverglossCore

/// How a model wants its question wrapped. Built by us, because llama.cpp's own templates get the
/// 1.8B wrong. No system prompt.
public struct ChatFormat: Sendable, Equatable {
    /// Control tokens. The text between them never becomes one.
    let before: String
    let after: String
}

/// A model the app can download: everything about it is fixed in the app, so nobody can swap the file.
public struct AIModel: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public var summary: String { describe() }
    /// At one exact revision.
    public let address: URL
    public let bytes: Int64
    public let sha256: String
    public let licence: String
    /// Physical memory in GB from which the app offers it. Start values.
    public let minimumMemory: Int
    let format: ChatFormat
    let sampling: Sampling
    /// In the language of the app, whenever it is asked for.
    let describe: @Sendable () -> String

    public var fileName: String { address.lastPathComponent }
    public static func == (left: AIModel, right: AIModel) -> Bool { left.id == right.id }
}

public enum ModelCatalog {
    public static let small = AIModel(
        id: "hy-mt3-1.8b-q8@0296962", name: "Hy-MT3 1.8B",
        address: address("Hy-MT3-1.8B-GGUF", "02969629feae5b30a9c084179517a5de188f8862", "Hy-MT3-1.8B-Q8_0.gguf"),
        bytes: 1_908_528_448, sha256: "03e246991a57d31fe01ac203331e032eabd327ffd0098e570411b811f6119af8",
        licence: "Apache 2.0", minimumMemory: 8,
        format: ChatFormat(before: "<｜hy_begin▁of▁sentence｜><｜hy_User｜>", after: "<｜hy_Assistant｜>"),
        sampling: common, describe: { tr("Small and fast, less accurate") })

    public static let medium = AIModel(
        id: "hy-mt3-7b-q4@4447cb3", name: "Hy-MT3 7B",
        address: address("Hy-MT3-7B-GGUF", "4447cb3fa166b0a9b7219fe942a7fa979ac46423", "Hy-MT3-7B-Q4_K_M.gguf"),
        bytes: 5_145_531_232, sha256: "e08a5098918c6615e1a84fbe714637237bfdc832e17761bdde4bb65878eb17c9",
        licence: "Apache 2.0", minimumMemory: 16,
        format: ChatFormat(before: "<|startoftext|>", after: "<|extra_0|>"), sampling: common, describe: { tr("Much more accurate, slower") })

    public static let large = AIModel(
        id: "hy-mt3-30b-q4@f42e858", name: "Hy-MT3 30B",
        address: address("Hy-MT3-30B-A3B-GGUF", "f42e8581c94e4d1b2259d6171fa199a7fae56edd", "Hy-MT3-30B-A3B-Q4_K_M.gguf"),
        bytes: 19_502_694_048, sha256: "6e301af0e6d374ff16953dd61665c53e2993ef0b439e2d5ee28f1b6f6570bfea",
        licence: "Apache 2.0", minimumMemory: 32,
        format: ChatFormat(
            before: "<｜hy_begin▁of▁sentence｜><｜reasoning_mode｜>reasoning_effort:no_think<｜hy_User｜>",
            after: "<｜hy_Assistant｜><think></think>"),
        sampling: Sampling(temperature: 0.7, topP: 1, topK: 0, repeatPenalty: 1, seed: 1), describe: { tr("The largest, for Macs with a lot of memory") })

    /// Smallest first.
    public static let all = [small, medium, large]

    public static func model(_ id: String) -> AIModel? { all.first { $0.id == id } }

    /// The model card's settings. The fixed seed makes results repeatable.
    private static let common = Sampling(temperature: 0.7, topP: 0.6, topK: 20, repeatPenalty: 1.05, seed: 1)

    private static func address(_ repository: String, _ revision: String, _ file: String) -> URL {
        // swift-format-ignore: a fixed address, checked by a test
        URL(string: "https://huggingface.co/tencent/\(repository)/resolve/\(revision)/\(file)") ?? URL(fileURLWithPath: "/")
    }
}

/// Which model suits this Mac. The small one always comes first and is timed, so nobody downloads
/// 5 GB to find out that it is too slow.
public struct ModelAdvisor: Sendable, Equatable {
    /// Below this a paragraph takes too long. Start value, in tokens a second.
    public static let comfortableSpeed = 12.0

    /// Of the Mac, in GB.
    public var memory: Int
    /// Measured, by model ID.
    public var speeds: [String: Double]

    public init(memory: Int, speeds: [String: Double] = [:]) {
        self.memory = memory
        self.speeds = speeds
    }

    /// Everything this Mac has the memory for.
    public var suitable: [AIModel] { ModelCatalog.all.filter { $0.minimumMemory <= memory } }

    /// Writing a token reads the whole model once, so time grows with its size. The 30B reads only
    /// a part of itself for each token, which this doesn't know, so it is never suggested.
    public func expectedSpeed(of model: AIModel) -> Double? {
        if let measured = speeds[model.id] { return measured }
        guard model != ModelCatalog.large, let known = speeds[ModelCatalog.small.id] else { return nil }
        return known * Double(ModelCatalog.small.bytes) / Double(model.bytes)
    }

    public func isFastEnough(_ model: AIModel) -> Bool? { expectedSpeed(of: model).map { $0 >= Self.comfortableSpeed } }

    /// The next model worth downloading, or nil when there is nothing better for this Mac.
    public func suggestion(installed: Set<String>) -> AIModel? {
        if installed.isEmpty { return ModelCatalog.small }
        let better = ModelCatalog.medium
        guard suitable.contains(better), !installed.contains(better.id), !installed.contains(ModelCatalog.large.id),
            isFastEnough(better) == true
        else { return nil }
        return better
    }

    /// The model to translate with: the user's choice, or the best one that keeps up.
    public func modelInUse(installed: Set<String>, chosen: String?) -> AIModel? {
        let here = ModelCatalog.all.filter { installed.contains($0.id) }
        if let chosen, let model = here.first(where: { $0.id == chosen }) { return model }
        return here.last { $0 != ModelCatalog.large && suitable.contains($0) && isFastEnough($0) != false }
            ?? here.first
    }
}

/// The downloaded models and the one in use. The engine asks it at the start of every job.
public final class ModelShelf: @unchecked Sendable {
    private let lock = NSLock()
    private var advisor: ModelAdvisor
    private var files: [String: URL] = [:]
    private var chosen: String?

    public init(advisor: ModelAdvisor) { self.advisor = advisor }

    /// `files` holds the finished files by model ID.
    public func update(files: [String: URL], chosen: String?, speeds: [String: Double]) {
        lock.withLock {
            self.files = files
            self.chosen = chosen
            advisor.speeds = speeds
        }
    }

    public var inUse: AIModel? { lock.withLock { advisor.modelInUse(installed: Set(files.keys), chosen: chosen) } }
    /// The small model is here, and something larger is in use.
    func hasSmaller(than model: AIModel) -> Bool {
        lock.withLock { model != ModelCatalog.small && files[ModelCatalog.small.id] != nil }
    }
    func file(of model: AIModel) -> URL? { lock.withLock { files[model.id] } }
}
