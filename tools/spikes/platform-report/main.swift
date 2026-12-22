// Prints what Vision and Translation support on this Mac. Spike S2.
import Foundation
import NaturalLanguage
import Translation
import Vision

let os = ProcessInfo.processInfo.operatingSystemVersionString
print("macOS: \(os)")

let request = RecognizeTextRequest()
let vision = request.supportedRecognitionLanguages.map { $0.maximalIdentifier }.sorted()
print("Vision accurate (\(vision.count)): \(vision.joined(separator: " "))")
print("Vision automaticallyDetectsLanguage default: \(request.automaticallyDetectsLanguage)")

let availability = LanguageAvailability()
let languages = await availability.supportedLanguages
print("Translation (\(languages.count)): \(languages.map { $0.maximalIdentifier }.sorted().joined(separator: " "))")

for (from, to) in [("ko", "en"), ("en", "ko"), ("ja", "ko"), ("bn", "en"), ("zh-Hant", "en")] {
    let status = await availability.status(
        from: Locale.Language(identifier: from), to: Locale.Language(identifier: to))
    print("pair \(from) -> \(to): \(status)")
}
