import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore

/// An engine whose behaviour a test decides. It "translates" by writing the target in front.
public final class FakeEngine: TranslationEngine {
    public let id: EngineID
    public let privacy: PrivacyTier
    public let version: String
    public let needsSourceLanguage: Bool
    public let usesTerms: Bool
    /// Texts up to this length ask for the text nearby.
    private let contextUpTo: Int
    private let supportFor: @Sendable (LanguageTag?, LanguageTag) -> PairSupport
    private let behaviour: Behaviour
    private let calls = Calls()

    public typealias Output = AsyncThrowingStream<TranslatedBlock, any Error>.Continuation
    /// Runs a job by hand. Finishing the output is up to the caller of the closure.
    public typealias Behaviour = @Sendable (TranslationJob, Output) async throws -> Void

    actor Calls {
        var jobs: [TranslationJob] = []
        func add(_ job: TranslationJob) { jobs.append(job) }
    }

    /// Every job the engine was asked to do.
    public var jobs: [TranslationJob] { get async { await calls.jobs } }

    public init(
        id: EngineID = .apple, privacy: PrivacyTier = .onDevice, version: String = "1",
        needsSourceLanguage: Bool = true, contextUpTo: Int = 0, usesTerms: Bool = false,
        support: @escaping @Sendable (LanguageTag?, LanguageTag) -> PairSupport,
        behaviour: @escaping Behaviour = FakeEngine.echo
    ) {
        self.id = id
        self.privacy = privacy
        self.version = version
        self.needsSourceLanguage = needsSourceLanguage
        self.contextUpTo = contextUpTo
        self.usesTerms = usesTerms
        supportFor = support
        self.behaviour = behaviour
    }

    public convenience init(
        id: EngineID = .apple, privacy: PrivacyTier = .onDevice, needsSourceLanguage: Bool = true,
        support: PairSupport = .ready, behaviour: @escaping Behaviour = FakeEngine.echo
    ) {
        self.init(
            id: id, privacy: privacy, needsSourceLanguage: needsSourceLanguage,
            support: { _, _ in support }, behaviour: behaviour)
    }

    public static let echo: Behaviour = { job, output in
        for segment in job.segments {
            try await Task.sleep(for: .milliseconds(1))
            output.yield(TranslatedBlock(id: segment.id, text: translation(of: segment.text, into: job.target)))
        }
    }

    public static func translation(of text: String, into target: LanguageTag) -> String {
        "[\(target.bcp47)] \(text)"
    }

    public func support(from source: LanguageTag?, to target: LanguageTag) async -> PairSupport {
        supportFor(source, target)
    }

    public func usesContext(for text: String) -> Bool { text.count <= contextUpTo }

    public func translate(_ job: TranslationJob) -> AsyncThrowingStream<TranslatedBlock, any Error> {
        AsyncThrowingStream { output in
            let task = Task {
                guard !job.segments.isEmpty else { return output.finish() }
                await calls.add(job)
                if supportFor(job.source, job.target) == .unsupported {
                    output.finish(throwing: OverglossError.unsupportedPair(from: job.source, to: job.target))
                    return
                }
                do {
                    try await behaviour(job, output)
                    output.finish()
                } catch {
                    output.finish(throwing: error)
                }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }
}

/// Answers from a table: the first key that a text contains decides.
public struct FakeDetector: LanguageDetecting {
    public let knownLanguages: [LanguageTag]
    private let answers: [(contains: String, language: LanguageTag, confidence: Double)]

    public init(
        knows: [String] = ["en", "de", "fr", "es", "ja", "ko", "zh-Hans", "zh-Hant", "ru", "hi", "mr", "th"],
        answers: [(String, String, Double)] = []
    ) {
        knownLanguages = knows.map { LanguageTag(bcp47: $0) }
        self.answers = answers.map { ($0.0, LanguageTag(bcp47: $0.1), $0.2) }
    }

    public func hypotheses(for text: String, among candidates: [LanguageTag]) -> [LanguageHypothesis] {
        answers.filter { text.contains($0.contains) && candidates.contains($0.language) }
            .prefix(1).map { LanguageHypothesis(language: $0.language, confidence: $0.confidence) }
    }
}

/// Returns prepared lines, batch by batch, for each picture in turn.
public struct FakeRecognizer: TextRecognizing {
    /// Finds the batches for a picture by its width.
    private let batches: @Sendable (CapturedImage) async throws -> [RecognitionBatch]

    public init(_ batches: @escaping @Sendable (CapturedImage) async throws -> [RecognitionBatch]) {
        self.batches = batches
    }

    public init(lines: [TextLine]) {
        self.init { _ in [RecognitionBatch(added: lines)] }
    }

    public func supportedLanguages() async -> [LanguageTag] { [.korean, .english, .japanese] }

    public func recognize(
        _ image: CapturedImage, hint: [LanguageTag]
    ) -> AsyncThrowingStream<RecognitionBatch, any Error> {
        AsyncThrowingStream { output in
            let task = Task {
                do {
                    for batch in try await batches(image) { output.yield(batch) }
                    output.finish()
                } catch {
                    output.finish(throwing: error)
                }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }
}

public struct FakeWords: WordChecking {
    private let words: Set<String>
    public init(_ words: Set<String>) { self.words = words }
    public func isWord(_ word: String, language: LanguageTag?) async -> Bool { words.contains(word.lowercased()) }
}

/// A picture of one colour, with rectangles of other colours on it.
public struct FakePixels: PixelSource {
    public let size: CGSize
    private let base: PixelColor
    private let patches: [(rect: CGRect, color: PixelColor)]

    public init(width: CGFloat, height: CGFloat, color: PixelColor = .white, patches: [(CGRect, PixelColor)] = []) {
        size = CGSize(width: width, height: height)
        base = color
        self.patches = patches.map { ($0.0, $0.1) }
    }

    public func patch(in rect: CGRect, maxSide: Int) -> PixelPatch? {
        let area = rect.intersection(CGRect(origin: .zero, size: size))
        guard !area.isNull, area.width >= 1, area.height >= 1 else { return nil }
        let shrink = max(1, max(area.width, area.height) / CGFloat(maxSide))
        let width = max(1, Int(area.width / shrink)), height = max(1, Int(area.height / shrink))
        // Shrinking blends neighbours, as it does in a real picture: thin strokes turn pale.
        // So several samples are taken per pixel. Each rectangle is painted over its own samples only.
        let steps = Int(shrink.rounded(.up)), across = width * steps, down = height * steps
        let step = shrink / CGFloat(steps)
        var samples = [Int](repeating: -1, count: across * down)
        for (index, item) in patches.enumerated() where item.rect.intersects(area) {
            // Sample i lies at (i + 0.5) * step from the edge of the area.
            func range(_ low: CGFloat, _ high: CGFloat, _ count: Int) -> Range<Int> {
                let first = min(count, max(0, Int((low / step - 0.5).rounded(.up))))
                return first..<max(first, min(count, Int((high / step - 0.5).rounded(.up))))
            }
            let columns = range(item.rect.minX - area.minX, item.rect.maxX - area.minX, across)
            for y in range(item.rect.minY - area.minY, item.rect.maxY - area.minY, down) {
                for x in columns { samples[y * across + x] = index }
            }
        }
        var colors: [PixelColor] = []
        colors.reserveCapacity(width * height)
        let count = Double(steps * steps)
        for y in 0..<height {
            for x in 0..<width {
                var sum = PixelColor.black
                for row in 0..<steps {
                    for column in 0..<steps {
                        let index = samples[(y * steps + row) * across + x * steps + column]
                        let color = index < 0 ? base : patches[index].color
                        sum.red += color.red
                        sum.green += color.green
                        sum.blue += color.blue
                    }
                }
                colors.append(PixelColor(red: sum.red / count, green: sum.green / count, blue: sum.blue / count))
            }
        }
        return PixelPatch(width: width, height: height, colors: colors)
    }

    public func cropped(to rect: CGRect) -> (any PixelSource)? {
        let area = rect.intersection(CGRect(origin: .zero, size: size))
        guard !area.isNull, !area.isEmpty else { return nil }
        return FakePixels(
            width: area.width, height: area.height, color: base,
            patches: patches.map { ($0.rect.offsetBy(dx: -area.minX, dy: -area.minY), $0.color) })
    }
}

/// Latin letters are half as wide as the font size, Korean, Japanese and Chinese ones as wide.
public struct FakeMeasurer: TextMeasuring {
    public var lineHeightFactor: CGFloat
    public init(lineHeightFactor: CGFloat = 1.2) { self.lineHeightFactor = lineHeightFactor }

    public func size(of text: String, style: TextStyle, width: CGFloat) -> CGSize {
        let fontSize = style.fontSize
        func units(_ word: Substring) -> CGFloat {
            word.reduce(0) { $0 + (($1.unicodeScalars.first?.value ?? 0) >= 0x1100 && $1 != "…" ? 1 : 0.5) } * fontSize * (style.isBold ? 1.05 : 1)
        }
        var widest: CGFloat = 0, current: CGFloat = 0, lines: CGFloat = 1
        // Chinese and Japanese can break after every letter, other scripts at spaces.
        let isJoined = ScriptProfile(text).dominant?.joinsWithoutSpaces == true
        let words = isJoined ? text.indices.map { text[$0...$0] } : text.split(separator: " ")
        let space = isJoined ? 0 : fontSize * 0.5
        for word in words {
            let needed = units(word)
            if current > 0, current + space + needed > width {
                lines += 1
                current = needed
            } else {
                current += (current > 0 ? space : 0) + needed
            }
            widest = max(widest, current)
        }
        return CGSize(width: widest, height: lines * fontSize * lineHeightFactor)
    }
}

public final class RecordingLog: DiagnosticLogging, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [DiagnosticEvent] = []
    public init() {}
    public var events: [DiagnosticEvent] { lock.withLock { stored } }
    public func record(_ event: DiagnosticEvent) { lock.withLock { stored.append(event) } }
}

extension AppSettings {
    /// With the cloud on, agreed to and selected.
    public static func cloud(_ model: CloudModel = .opus, neverSend: [String] = CloudSettings.neverSendAtFirst) -> AppSettings {
        var settings = AppSettings()
        settings.engine = .cloud
        settings.cloud.turnOn(model)
        settings.cloud.neverSend = neverSend
        return settings
    }
}

extension ScreenApps {
    /// A picture with a window of each of these apps in it.
    public static func of(_ apps: String?...) -> ScreenApps {
        ScreenApps([
            CapturedImage(
                source: FakePixels(width: 100, height: 100),
                placement: ImagePlacement(display: DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 1)),
                windows: apps.map { AppArea(frame: CGRect(x: 0, y: 0, width: 50, height: 50), app: $0) })
        ])
    }
}
