import Foundation

/// What the app and the helper say to each other. The helper knows nothing about languages
/// or prompts: it gets finished text and returns what the model wrote.

/// How a model is opened.
public struct ModelSpec: Codable, Sendable, Equatable {
    public let id: String
    /// How many tokens a question and its answer may have together.
    public let contextTokens: Int
    public let useGPU: Bool

    public init(id: String, contextTokens: Int, useGPU: Bool = true) {
        self.id = id
        self.contextTokens = contextTokens
        self.useGPU = useGPU
    }
}

public struct Sampling: Codable, Sendable, Equatable {
    public var temperature: Float
    public var topP: Float
    /// 0 turns it off.
    public var topK: Int32
    public var repeatPenalty: Float
    /// The same seed gives the same answer.
    public var seed: UInt32

    public init(temperature: Float, topP: Float, topK: Int32, repeatPenalty: Float, seed: UInt32) {
        self.temperature = temperature
        self.topP = topP
        self.topK = topK
        self.repeatPenalty = repeatPenalty
        self.seed = seed
    }
}

public struct GenerateRequest: Codable, Sendable, Equatable {
    /// The model it was written for. Another one would need another format.
    public let modelID: String
    /// The model's own control tokens before and after the text. Only these are read as tokens.
    public let before: String
    public let after: String
    /// May hold text from the screen, so nothing in it can become a control token.
    public let text: String
    /// The answer may have `lengthFactor` times the tokens of this part, and `extraTokens` more.
    public let measured: String
    public let lengthFactor: Double
    public let extraTokens: Int
    public let sampling: Sampling

    public init(
        modelID: String, before: String, text: String, after: String, measured: String, lengthFactor: Double,
        extraTokens: Int, sampling: Sampling
    ) {
        self.modelID = modelID
        self.before = before
        self.text = text
        self.after = after
        self.measured = measured
        self.lengthFactor = lengthFactor
        self.extraTokens = extraTokens
        self.sampling = sampling
    }
}

public struct GenerateResult: Codable, Sendable, Equatable {
    public let text: String
    /// False when the length limit ended it.
    public let isComplete: Bool
    public let promptTokens: Int
    public let newTokens: Int
    /// Until the first token was there.
    public let firstMilliseconds: Double
    /// For all tokens after the first.
    public let writeMilliseconds: Double

    public init(
        text: String, isComplete: Bool, promptTokens: Int, newTokens: Int, firstMilliseconds: Double,
        writeMilliseconds: Double
    ) {
        self.text = text
        self.isComplete = isComplete
        self.promptTokens = promptTokens
        self.newTokens = newTokens
        self.firstMilliseconds = firstMilliseconds
        self.writeMilliseconds = writeMilliseconds
    }

    /// Nil when there were too few tokens to measure.
    public var tokensPerSecond: Double? {
        guard newTokens >= 10, writeMilliseconds > 0 else { return nil }
        return Double(newTokens - 1) / writeMilliseconds * 1000
    }
}

public struct LoadReport: Codable, Sendable, Equatable {
    public let milliseconds: Double
    /// False when the model runs on the processor, for example in a virtual Mac.
    public let isOnGPU: Bool

    public init(milliseconds: Double, isOnGPU: Bool) {
        self.milliseconds = milliseconds
        self.isOnGPU = isOnGPU
    }
}

public struct HelperHealth: Codable, Sendable, Equatable {
    public let processID: Int32
    public let isSandboxed: Bool
    public let modelID: String?
    /// Requests that wait or run.
    public let open: Int

    public init(processID: Int32, isSandboxed: Bool, modelID: String?, open: Int) {
        self.processID = processID
        self.isSandboxed = isSandboxed
        self.modelID = modelID
        self.open = open
    }
}

public enum HelperFailure: String, Error, Codable, Sendable, Equatable {
    /// The model isn't loaded: never was, or was released.
    case noModel
    case loadFailed
    case lowMemory
    /// Question and answer don't fit into the context.
    case tooLong
    case cancelled
    case failed
    /// The helper crashed or was stopped. Only the app's side says this.
    case stopped
}

/// One answer over XPC, as JSON.
public struct HelperReply<Value: Codable & Sendable>: Codable, Sendable {
    public let value: Value?
    public let failure: HelperFailure?

    public init(_ result: Result<Value, HelperFailure>) {
        switch result {
        case .success(let value): (self.value, failure) = (value, nil)
        case .failure(let failure): (value, self.failure) = (nil, failure)
        }
    }

    public var result: Result<Value, HelperFailure> { value.map { .success($0) } ?? .failure(failure ?? .failed) }

    public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
    public static func decode(_ data: Data) -> Result<Value, HelperFailure> {
        (try? JSONDecoder().decode(Self.self, from: data))?.result ?? .failure(.failed)
    }
}
