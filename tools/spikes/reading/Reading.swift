// Spike S2: how well does Vision read Korean interface text, several languages
// in one image, and scripts it doesn't list?
import AppKit
import Vision

struct Setup: Sendable {
    let name: String, languages: [String], auto: Bool
    var correction = true
}
let setups = [
    Setup(name: "ko,en auto", languages: ["ko-KR", "en-US"], auto: true),
    Setup(name: "ko,en fixed", languages: ["ko-KR", "en-US"], auto: false),
    Setup(name: "en,ko auto", languages: ["en-US", "ko-KR"], auto: true),
    Setup(name: "en,ko fixed", languages: ["en-US", "ko-KR"], auto: false),
    Setup(name: "ko fixed", languages: ["ko-KR"], auto: false),
    Setup(name: "nothing given, auto", languages: [], auto: true),
    Setup(name: "ko,en auto, no correction", languages: ["ko-KR", "en-US"], auto: true, correction: false),
]

struct Found: Sendable { let text: String, confidence: Float, box: CGRect, language: String }

nonisolated func read(_ image: CGImage, _ setup: Setup) async throws -> [Found] {
    var request = RecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.automaticallyDetectsLanguage = setup.auto
    request.usesLanguageCorrection = setup.correction
    if !setup.languages.isEmpty { request.recognitionLanguages = setup.languages.map { Locale.Language(identifier: $0) } }
    let size = CGSize(width: image.width, height: image.height)
    return try await request.perform(on: image).compactMap { seen in
        guard let best = seen.topCandidates(1).first else { return nil }
        return Found(text: best.string, confidence: best.confidence,
                     box: seen.boundingBox.toImageCoordinates(size, origin: .upperLeft), language: describe(seen))
    }
}

nonisolated func describe(_ seen: RecognizedTextObservation) -> String {
    let direction = seen.textDirection.map { "\($0)" } ?? "no direction"
    let wraps = seen.shouldWrapToNextLine.map { "wraps \($0)" } ?? "wrap unknown"
    return "\(seen.recognitionLanguages.map(\.minimalIdentifier)) \(direction), \(wraps)"
}

/// The same with the request made for documents.
nonisolated func readDocument(_ image: CGImage) async throws -> [Found] {
    var request = RecognizeDocumentsRequest()
    request.textRecognitionOptions.automaticallyDetectLanguage = true
    request.textRecognitionOptions.recognitionLanguages = ["ko-KR", "en-US"].map { Locale.Language(identifier: $0) }
    let size = CGSize(width: image.width, height: image.height)
    return try await request.perform(on: image).flatMap { $0.document.text.lines }.compactMap { seen in
        guard let best = seen.topCandidates(1).first else { return nil }
        return Found(text: best.string, confidence: best.confidence,
                     box: seen.boundingBox.toImageCoordinates(size, origin: .upperLeft), language: describe(seen))
    }
}

/// Text found on one row, left to right.
nonisolated func text(on row: CGRect, in found: [Found]) -> String {
    found.filter { row.minY - row.height / 2 < $0.box.midY && $0.box.midY < row.maxY + row.height / 2 }
        .sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
}

let looks: [(name: String, scale: CGFloat, dark: Bool, enlarge: Int)] = [
    ("2x light", 2, false, 1), ("2x dark", 2, true, 1), ("1x light", 1, false, 1), ("1x dark", 1, true, 1),
    ("1x light, enlarged 2x", 1, false, 2),
]
/// How many rows have over 80% of their width inside these boxes.
nonisolated func covered(_ rows: [CGRect], by boxes: [CGRect]) -> Int {
    rows.filter { row in
        let touching = boxes.filter { $0.intersects(row.insetBy(dx: 0, dy: row.height * 0.3)) }
        let xs = stride(from: row.minX, to: row.maxX, by: 1).filter { x in touching.contains { $0.minX <= x && x <= $0.maxX } }
        return Double(xs.count) >= 0.8 * Double(row.width)
    }.count
}

nonisolated func rectangles(_ image: CGImage, scaledBy factor: CGFloat = 1, characters: Bool = false) async throws -> [CGRect] {
    var request = DetectTextRectanglesRequest()
    request.reportCharacterBoxes = characters
    let size = CGSize(width: CGFloat(image.width) / factor, height: CGFloat(image.height) / factor)
    return try await request.perform(on: image).map { $0.boundingBox.toImageCoordinates(size, origin: .upperLeft) }
}

@main struct Reading {
    static func main() async throws {
        let lines = koreanLines.map(\.text)
        var confidences: [Float: (right: Int, wrong: Int)] = [:]
        print("Korean fonts: \(draw(lines, scale: 2, dark: false).fonts)")
        for look in looks {
            let page = draw(lines, scale: look.scale, dark: look.dark)
            let image = look.enlarge > 1 ? enlarged(page.image, by: look.enlarge) : page.image
            let rows = page.rows.map { $0.applying(.init(scaleX: CGFloat(look.enlarge), y: CGFloat(look.enlarge))) }
            let begin = ContinuousClock.now
            let lined = try await readDocument(image)
            let spent = ContinuousClock.now - begin
            var document = Score()
            for (line, row) in zip(koreanLines, rows) {
                let got = text(on: row, in: lined)
                document.add(expected: line.text, got: got)
                if normal(got) != normal(line.text) { print("     document request: '\(line.text)' -> '\(got)'") }
            }
            print("[\(look.name)] [document request] \(document.text), \(lined.count) pieces, \(spent)")
            for setup in setups {
                let start = ContinuousClock.now
                let found = try await read(image, setup)
                let took = ContinuousClock.now - start
                var all = Score(), byKind: [Line.Kind: Score] = [:], wrong: [String] = []
                for (line, row) in zip(koreanLines, rows) {
                    let got = text(on: row, in: found)
                    all.add(expected: line.text, got: got)
                    byKind[line.kind, default: Score()].add(expected: line.text, got: got)
                    if normal(got) != normal(line.text) { wrong.append("'\(line.text)' -> '\(got)'") }
                }
                for f in found {
                    let right = lines.contains { normal($0) == normal(f.text) }
                    confidences[f.confidence, default: (0, 0)].right += right ? 1 : 0
                    confidences[f.confidence, default: (0, 0)].wrong += right ? 0 : 1
                }
                print("[\(look.name)] [\(setup.name)] \(all.text), \(found.count) pieces, \(took)")
                if setup.name == "ko,en auto" || setup.name == "ko,en fixed" {
                    for kind in Line.Kind.allCases { print("     \(kind.rawValue): \(byKind[kind]?.text ?? "")") }
                    wrong.forEach { print("     \($0)") }
                }
            }
        }
        print("Korean confidence values (value: right, wrong):")
        for (value, count) in confidences.sorted(by: { $0.key < $1.key }) { print("  \(value): \(count.right), \(count.wrong)") }

        print("== many languages in one image")
        let page = draw(mixedImage.map(\.text), scale: 2, dark: false)
        let every = ["ko-KR", "en-US", "ja-JP", "zh-Hans", "zh-Hant", "fr-FR", "de-DE", "es-ES", "ru-RU", "th-TH", "ar-SA", "vi-VT"]
        for setup in setups.prefix(2) + setups.suffix(2).prefix(1) + [
            Setup(name: "all twelve, auto", languages: every, auto: true), Setup(name: "all twelve, fixed", languages: every, auto: false)] {
            let found = try await read(page.image, setup)
            var total = Score()
            print("[\(setup.name)]")
            for (item, row) in zip(mixedImage, page.rows) {
                var one = Score()
                let got = text(on: row, in: found)
                one.add(expected: item.text, got: got); total.add(expected: item.text, got: got)
                let info = found.filter { row.minY < $0.box.midY && $0.box.midY < row.maxY }.map { "\($0.confidence) \($0.language)" }
                print("  \(item.language) \(one.errors)/\(one.length) '\(got)' \(info)")
            }
            print("  total: \(total.text)")
        }

        print("== scripts Vision doesn't list")
        for script in otherScripts {
            let page = draw(script.lines.map(\.text), scale: 2, dark: false)
            let size = CGSize(width: page.image.width, height: page.image.height)
            let rects = try await DetectTextRectanglesRequest().perform(on: page.image).map { $0.boundingBox.toImageCoordinates(size, origin: .upperLeft) }
            // For each line: how many rectangles touch it, and how much of its width they cover.
            var single = 0, covered = 0, spanning = 0
            for row in page.rows {
                let touching = rects.filter { $0.intersects(row.insetBy(dx: 0, dy: row.height * 0.3)) }
                single += touching.count == 1 ? 1 : 0
                let xs = stride(from: row.minX, to: row.maxX, by: 1).filter { x in touching.contains { $0.minX <= x && x <= $0.maxX } }
                covered += Double(xs.count) >= 0.8 * Double(row.width) ? 1 : 0
            }
            for r in rects { spanning += page.rows.filter { r.intersects($0.insetBy(dx: 0, dy: $0.height * 0.3)) }.count > 1 ? 1 : 0 }
            print("[\(script.code)] rectangles: \(rects.count) for \(page.rows.count) lines; \(single) lines have exactly one; "
                + "\(covered) covered over 80%; \(spanning) rectangles span several lines")
            for setup in [setups[0], setups[5]] {
                let found = try await read(page.image, setup)
                print("  [\(setup.name)] \(found.count) pieces")
                for i in [0, 1, 4, 10, 11, 14, 15, 17] {
                    let row = page.rows[i]
                    let here = found.filter { row.minY < $0.box.midY && $0.box.midY < row.maxY }
                    print("    '\(script.lines[i].text)' -> \(here.map { "'\($0.text)' \($0.confidence) \($0.language)" })")
                }
                let levels = Dictionary(grouping: found, by: \.confidence).mapValues(\.count).sorted { $0.key < $1.key }
                print("    confidence values: \(levels.map { "\($0.key)×\($0.value)" }.joined(separator: " "))")
            }
        }
        print("== which lines does anything find? lines covered over 80%, of all lines")
        let pages: [(String, [String])] = [("en", ["Do you want to save the changes?", "File not found", "Create a new folder", "Enter your password", "Turn on Wi-Fi", "Save",
                             "This action can't be undone", "No internet connection", "Select all", "Change language"]), ("ko", lines)]
            + otherScripts.map { ($0.code, $0.lines.map(\.text)) }
        for (code, texts) in pages {
            let page = draw(texts, scale: 2, dark: false), small = draw(texts, scale: 1, dark: false)
            let plain = try await rectangles(page.image)
            let characters = try await rectangles(page.image, characters: true)
            let double = try await rectangles(enlarged(page.image, by: 2), scaledBy: 2)
            let triple = try await rectangles(enlarged(page.image, by: 3), scaledBy: 3)
            let low = try await rectangles(small.image)
            let missed = zip(texts, page.rows).filter { covered([$0.1], by: plain + double + triple) == 0 }.map(\.0)
            let text = try await read(page.image, setups[0]).map(\.box)
            var alone = 0
            for i in texts.indices {
                let one = draw([texts[i]], scale: 2, dark: false)
                let boxes = try await rectangles(one.image)
                alone += covered(one.rows, by: boxes)
            }
            var documents = RecognizeDocumentsRequest()
            documents.textRecognitionOptions.automaticallyDetectLanguage = true
            let size = CGSize(width: page.image.width, height: page.image.height)
            let found = try await documents.perform(on: page.image).flatMap { $0.document.text.lines }
                .map { $0.boundingBox.toImageCoordinates(size, origin: .upperLeft) }
            print("[\(code)] of \(texts.count): rectangles \(covered(page.rows, by: plain)), with character boxes \(covered(page.rows, by: characters)), "
                + "enlarged 2x \(covered(page.rows, by: double)), enlarged 3x \(covered(page.rows, by: triple)), at 1x \(covered(small.rows, by: low)), each line alone \(alone), "
                + "text request's boxes \(covered(page.rows, by: text)), both \(covered(page.rows, by: plain + text)), documents request \(covered(page.rows, by: found))")
            if !missed.isEmpty { print("     no rectangle at any size: \(missed)") }
        }

        print("== wrapped paragraphs: does Vision say that a line goes on?")
        for (name, text, width) in [
            ("ko", "업데이트를 설치하는 동안에는 컴퓨터를 끄지 마세요. 설치가 끝나면 자동으로 다시 시작되며, 열려 있던 문서는 모두 저장됩니다.", 210.0),
            ("en", "Don't turn off your computer while the update is being installed. It restarts by itself when the installation has finished, and all open documents are saved.", 230.0)] {
            let image = drawParagraph(text, width: width)
            for f in try await read(image, setups[0]) { print("  [\(name), text] '\(f.text)' \(f.language)") }
            var documents = RecognizeDocumentsRequest()
            documents.textRecognitionOptions.automaticallyDetectLanguage = true
            for seen in try await documents.perform(on: image) {
                for line in seen.document.text.lines { print("  [\(name), document] '\(line.transcript)' \(describe(line)), title \(line.isTitle)") }
                print("  [\(name), document] paragraphs: \(seen.document.paragraphs.map(\.transcript))")
            }
        }
        var documents = RecognizeDocumentsRequest()
        documents.textRecognitionOptions.automaticallyDetectLanguage = true
        for seen in try await documents.perform(on: draw(mixedImage.map(\.text), scale: 2, dark: false).image) {
            for line in seen.document.text.lines { print("  [mixed, document] '\(line.transcript)' \(describe(line))") }
        }
        printPicture("korean", draw(Array(lines[8..<28]), scale: 1, dark: false).image)
        printPicture("mixed", draw(mixedImage.map(\.text), scale: 1, dark: true).image)
    }
}
