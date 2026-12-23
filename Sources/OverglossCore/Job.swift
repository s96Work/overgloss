import Foundation

public enum BlockStatus: Sendable, Equatable {
    /// Waiting for its translation.
    case waiting
    /// The first words from an engine that writes as it goes.
    case partial(String, EngineID)
    case translated(String, EngineID)
    /// Left alone on purpose: numbers, addresses, or text already in the target language.
    case original
    /// Left alone because something is missing or went wrong.
    case failed(OverglossError)
}

public struct BlockState: Sendable, Equatable, Identifiable {
    public var block: TextBlock
    public var status: BlockStatus
    public var id: Int { block.id }

    public init(block: TextBlock, status: BlockStatus) {
        self.block = block
        self.status = status
    }

    /// What to draw, if there is anything yet.
    public var translation: String? {
        switch status {
        case .partial(let text, _), .translated(let text, _): text
        case .waiting, .original, .failed: nil
        }
    }

    public var error: OverglossError? {
        if case .failed(let error) = status { error } else { nil }
    }
}

public enum JobPhase: Sendable, Equatable {
    case capturing
    case recognising
    case translating
    /// At least one block is drawn, more are coming.
    case showing
    case complete
    /// Some blocks failed. `JobSnapshot.problem` says why.
    case partial
    case empty(OverglossError)
    case failed(OverglossError)

    public var isFinished: Bool {
        switch self {
        case .capturing, .recognising, .translating, .showing: false
        case .complete, .partial, .empty, .failed: true
        }
    }
}

/// The whole state of a job at one moment. The overlay draws the newest one it gets.
public struct JobSnapshot: Sendable {
    public let generation: Int
    public internal(set) var phase: JobPhase = .capturing
    public internal(set) var images: [CapturedImage] = []
    /// In reading order, picture by picture.
    public internal(set) var blocks: [BlockState] = []
    public let target: LanguageTag
    /// An engine that could translate now what waits for a download.
    public internal(set) var readyNow: EngineID?
    /// Who got text of this capture, or whose earlier answer is shown. Nil when everything stayed on the Mac.
    public internal(set) var cloudProvider: String?
    /// Why the Mac's own engines were used although the user chose the cloud.
    public internal(set) var cloudSkip: CloudSkip?
    /// Text was found that nobody could read.
    var readingProblem: OverglossError?

    init(generation: Int, target: LanguageTag) {
        self.generation = generation
        self.target = target
    }

    /// The languages being translated, the one with the most text first.
    public var sources: [LanguageTag] {
        var weights: [LanguageTag: Int] = [:]
        for state in blocks where state.status != .original {
            if let language = state.block.source.language { weights[language, default: 0] += state.block.text.count }
        }
        return weights.sorted { ($0.value, $1.key.bcp47) > ($1.value, $0.key.bcp47) }.map(\.key)
    }

    /// The engines whose results are shown.
    public var engines: [EngineID] {
        var found: [EngineID] = []
        for state in blocks {
            switch state.status {
            case .partial(_, let engine), .translated(_, let engine):
                if !found.contains(engine) { found.append(engine) }
            case .waiting, .original, .failed: break
            }
        }
        return found
    }

    /// The most useful thing to tell the user, if anything went wrong.
    public var problem: OverglossError? {
        switch phase {
        case .empty(let error), .failed(let error): return error
        default: break
        }
        var problems = blocks.compactMap(\.error)
        // Beside text that was read, only a missing download is worth a word.
        if case .readingDataMissing(let language, let bytes)? = readingProblem {
            problems.append(.readingDataMissing(language, bytes: bytes))
        }
        return problems.min { $0.importance < $1.importance }
    }

    /// All translations in reading order. Blocks that were left alone keep their original text.
    public var translatedText: String {
        blocks.map { $0.translation ?? $0.block.text }.joined(separator: "\n")
    }

    public var originalText: String { blocks.map(\.block.text).joined(separator: "\n") }
}

extension OverglossError {
    /// Lower comes first when one message has to stand for several.
    fileprivate var importance: Int {
        switch self {
        case .pairNotDownloaded, .aiModelMissing, .readingDataMissing: 0
        case .lowMemory, .engineFailed, .badResponse, .cloud: 1
        case .unsupportedPair: 2
        case .unknownSource: 3
        default: 4
        }
    }
}

/// "Treat what you took for Chinese as Japanese."
public struct SourceCorrection: Sendable, Equatable {
    /// The language the blocks were given. Nil means the ones nobody could tell.
    public let from: LanguageTag?
    /// Nil goes back to what the app detects.
    public let to: LanguageTag?
    /// For every block, whatever it was given.
    public let isForAll: Bool

    public init(from: LanguageTag?, to: LanguageTag) {
        self.from = from
        self.to = to
        isForAll = false
    }

    /// "All of this is Bengali." Nil detects everything again.
    public init(allTo language: LanguageTag?) {
        from = nil
        to = language
        isForAll = true
    }

    func covers(_ language: LanguageTag?) -> Bool { isForAll || language == from }
}
