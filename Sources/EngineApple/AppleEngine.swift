import Foundation
import OverglossCore
import Translation

/// Apple Translation, on the device. Works without a view, but only with languages
/// that are already on the Mac; downloads are asked for in `LanguageDownloads`.
public final class AppleEngine: TranslationEngine {
    public let id = EngineID.apple
    public let privacy = PrivacyTier.onDevice
    public let needsSourceLanguage = true
    /// Apple's models come with the system, so a system update may change results.
    public let version = ProcessInfo.processInfo.operatingSystemVersionString

    private let sessions = AppleSessions()

    public init() {}

    public func support(from source: LanguageTag?, to target: LanguageTag) async -> PairSupport {
        guard let source else { return .unsupported }
        return await ApplePair.find(from: source, to: target).support
    }

    /// The languages Apple can translate on this Mac, downloaded or not.
    public static func supportedLanguages() async -> [LanguageTag] {
        await LanguageAvailability().supportedLanguages.map { LanguageTag(bcp47: $0.minimalIdentifier) }
    }

    /// The pair in the forms Apple uses, for asking the system to download it.
    /// Nil when Apple can't translate it at all.
    public static func downloadPair(
        from source: LanguageTag, to target: LanguageTag
    ) async -> (source: Locale.Language, target: Locale.Language)? {
        let pair = await ApplePair.find(from: source, to: target)
        return pair.support == .unsupported ? nil : (pair.source.appleLanguage, pair.target.appleLanguage)
    }

    public func translate(_ job: TranslationJob) -> AsyncThrowingStream<TranslatedBlock, any Error> {
        AsyncThrowingStream { output in
            guard !job.segments.isEmpty else { return output.finish() }
            let sessions = sessions
            let task = Task {
                do {
                    try await Self.run(job, sessions: sessions, output: output)
                    output.finish()
                } catch {
                    output.finish(throwing: Self.mapped(error, job))
                }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    private static func run(
        _ job: TranslationJob, sessions: AppleSessions,
        output: AsyncThrowingStream<TranslatedBlock, any Error>.Continuation
    ) async throws {
        guard let source = job.source else { throw OverglossError.unknownSource }
        let pair = await ApplePair.find(from: source, to: job.target)
        switch pair.support {
        case .ready: break
        case .needsDownload: throw OverglossError.pairNotDownloaded(from: source, to: job.target)
        case .unsupported: throw OverglossError.unsupportedPair(from: source, to: job.target)
        }

        var open = Dictionary(job.segments.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        var damaged: [TranslationSegment] = []
        func take(_ id: Int, _ text: String) {
            guard let original = open.removeValue(forKey: id) else { return }
            if Placeholders.survive(from: original, in: text) {
                output.yield(TranslatedBlock(id: id, text: text))
            } else {
                damaged.append(TranslationSegment(id: id, text: original))
            }
        }

        do {
            for try await result in sessions.translate(job.segments, pair) { take(result.id, result.text) }
        } catch where isAboutOneText(error) {
            // One text can spoil a whole batch, so try the rest one at a time.
            var failures = 0
            for segment in job.segments where open[segment.id] != nil {
                try Task.checkCancellation()
                do {
                    for try await result in sessions.translate([segment], pair) {
                        take(result.id, result.text)
                    }
                    failures = 0
                } catch where isAboutOneText(error) {
                    failures += 1
                    if failures == 3 { throw error }
                }
            }
        }

        for segment in damaged {
            try Task.checkCancellation()
            do {
                if let text = try await aroundPlaceholders(segment.text, pair, sessions) {
                    output.yield(TranslatedBlock(id: segment.id, text: text))
                }
            } catch where isAboutOneText(error) {
                // Left out, so only this one counts as failed.
            }
        }
    }

    /// Translates the text between placeholders piece by piece, so that "%@" and "{name}" survive.
    private static func aroundPlaceholders(
        _ text: String, _ pair: ApplePair, _ sessions: AppleSessions
    ) async throws -> String? {
        let pieces = Placeholders.split(text)
        var segments: [TranslationSegment] = []
        for (index, piece) in pieces.enumerated() {
            if case .text(let words) = piece, words.contains(where: \.isLetter) {
                segments.append(TranslationSegment(id: index, text: words.trimmingCharacters(in: .whitespaces)))
            }
        }
        var translated: [Int: String] = [:]
        for try await result in sessions.translate(segments, pair) { translated[result.id] = result.text }
        guard translated.count == segments.count else { return nil }
        return pieces.enumerated().map { index, piece -> String in
            switch piece {
            case .placeholder(let value): return value
            case .text(let words):
                guard let result = translated[index] else { return words }
                let start = words.prefix(while: \.isWhitespace)
                let end = String(words.reversed().prefix(while: \.isWhitespace).reversed())
                return start + result + end
            }
        }.joined()
    }

    private static func isAboutOneText(_ error: any Error) -> Bool {
        if error is CancellationError || Task.isCancelled { return false }
        return !(TranslationError.notInstalled ~= error || TranslationError.alreadyCancelled ~= error
            || TranslationError.unsupportedLanguagePairing ~= error
            || TranslationError.unsupportedSourceLanguage ~= error
            || TranslationError.unsupportedTargetLanguage ~= error)
    }

    private static func mapped(_ error: any Error, _ job: TranslationJob) -> OverglossError {
        if let known = error as? OverglossError { return known }
        if error is CancellationError || TranslationError.alreadyCancelled ~= error { return .cancelled }
        if TranslationError.notInstalled ~= error, let source = job.source {
            return .pairNotDownloaded(from: source, to: job.target)
        }
        if TranslationError.unsupportedLanguagePairing ~= error || TranslationError.unsupportedSourceLanguage ~= error
            || TranslationError.unsupportedTargetLanguage ~= error
        {
            return .unsupportedPair(from: job.source, to: job.target)
        }
        return .engineFailed
    }
}

/// A language pair in the exact forms Apple has, and whether it can be used.
struct ApplePair: Sendable, Hashable {
    let source: LanguageTag
    let target: LanguageTag
    let support: PairSupport

    /// `LanguageAvailability` is not `Sendable`, so it never leaves this function.
    static func find(from source: LanguageTag, to target: LanguageTag) async -> ApplePair {
        let availability = LanguageAvailability()
        var fallback: ApplePair?
        func check(_ from: LanguageTag, _ to: LanguageTag) async -> ApplePair? {
            let status = await availability.status(from: from.appleLanguage, to: to.appleLanguage)
            switch status {
            case .installed: return ApplePair(source: from, target: to, support: .ready)
            case .supported:
                fallback = fallback ?? ApplePair(source: from, target: to, support: .needsDownload)
                return nil
            case .unsupported: return nil
            @unknown default: return nil
            }
        }
        if let ready = await check(source, target) { return ready }

        // "en" may only be there as "en-GB".
        let known = await availability.supportedLanguages.map { LanguageTag(bcp47: $0.minimalIdentifier) }
        for from in LanguageMatcher.variants(of: source, in: known) {
            for to in LanguageMatcher.variants(of: target, in: known) where (from, to) != (source, target) {
                if let ready = await check(from, to) { return ready }
            }
        }
        return fallback ?? ApplePair(source: source, target: target, support: .unsupported)
    }
}

extension LanguageTag {
    var appleLanguage: Locale.Language { Locale.Language(identifier: bcp47) }
}
