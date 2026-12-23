#if canImport(TesseractRuntime)
import Foundation
import HelperCore
import OverglossCore
import TesseractRuntime
import Testing

/// Compares models and sizes on the boxes that were really drawn. For choosing the rules, not for passing:
/// OVERGLOSS_LAB="ben.fast,ben.best+eng.fast" with the folder of the files in OVERGLOSS_MODELS.
@Suite("Reading laboratory", .enabled(if: ProcessInfo.processInfo.environment["OVERGLOSS_LAB"] != nil))
struct Lab {
    @Test func compare() throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: environment["OVERGLOSS_MODELS"] ?? ".")
        let sizes = (environment["OVERGLOSS_SIZES"] ?? "1,2").split(separator: ",").compactMap { Double($0) }
        let screens = try DrawnScreen.all()
        for entry in (environment["OVERGLOSS_LAB"] ?? "").split(separator: ",") {
            let parts = entry.split(separator: ":").map(String.init), language = parts[0]
            // "hin.fast+eng.fast": both read alone, and their words are put together.
            let names = parts[1].split(separator: "+").map(String.init)
            let models = try names.map { try Data(contentsOf: folder.appendingPathComponent("\($0).traineddata")) }
            let isRightToLeft = LanguageTag(bcp47: language).scripts.contains { $0.isRightToLeft }
            for size in sizes {
                var cells: [String] = []
                for look in ["2x-light", "2x-dark", "1x-light", "1x-dark"] {
                    guard let screen = screens.first(where: { $0.language == language && $0.look == look }) else { continue }
                    let results = Shared([(String, String, [ReadWord])]())
                    DispatchQueue.concurrentPerform(iterations: 4) { worker in
                        let readers = zip(names, models).compactMap { name, model in
                            try? TesseractReader(name: name.replacingOccurrences(of: ".", with: ""), model: model)
                        }
                        for (index, line) in screen.lines.enumerated() where index % 4 == worker {
                            guard let part = screen.image.cropped(to: line.box.insetBy(dx: -4, dy: -4)) else { continue }
                            // Above 4 it is a height in pixels.
                            let factor = size > 4 ? size / line.box.height : size
                            let image = part.normalized().scaled(by: factor, border: 10)
                            func read(_ reader: TesseractReader) -> [ReadWord] {
                                reader.read(width: image.width, height: image.height, pixels: Data(image.pixels)).words.map {
                                    ReadWord(ReadTextRepair.repaired($0.text), confidence: $0.confidence, left: $0.left, right: $0.right)
                                }
                            }
                            var result = read(readers[0])
                            if readers.count > 1, LineMerger.needsEnglish(result) {
                                let english = read(readers[1])
                                if environment["OVERGLOSS_DETAILS"] != nil {
                                    print("WORDS \(language) \(look) \(result.map { "\($0.text) \($0.confidence) \($0.left)-\($0.right)" }) + \(english.map { "\($0.text) \($0.confidence) \($0.left)-\($0.right)" })")
                                }
                                result = LineMerger.merge(own: result, english: english, isRightToLeft: isRightToLeft)
                            }
                            result = LineMerger.finished(result, as: LanguageTag(bcp47: language))
                            results.change { $0.append((line.kind, line.text, result)) }
                        }
                    }
                    var plain = ReadingScore(), mixed = ReadingScore()
                    for (kind, text, words) in results.value {
                        let got = words.map(\.text).joined(separator: " ")
                        if kind == "plain" { plain.add(text, got) } else { mixed.add(text, got) }
                        if environment["OVERGLOSS_DETAILS"] != nil, ReadingScore.normal(text) != ReadingScore.normal(got) {
                            print("WRONG \(language) \(look) \(text) | \(got)")
                        }
                    }
                    cells.append("\(plain.text)/\(mixed.text) \(mixed.rightNumbers)of\(mixed.numbers)")
                }
                print("READ \(entry) x\(size): \(cells.joined(separator: "  "))")
            }
        }
    }
}

final class Shared<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func change(_ work: (inout Value) -> Void) { lock.withLock { work(&stored) } }
}
#endif
