#if canImport(TesseractRuntime)
import Foundation
import HelperCore
import OCRTesseract
import OverglossCore
#if os(macOS)
import OverglossMac
#endif
import OverglossTestSupport
import TesseractRuntime
import Testing

/// The helper's reading side without the other process.
struct InProcessReading: ReadingConnection {
    let host = ReadingHost { try TesseractReader(name: $0, model: $1) }
    func loadReadingModel(_ file: FileHandle, id: String) async throws { _ = try host.load(file, id: id).get() }
    func readLine(_ request: ReadLineRequest, pixels: Data) async throws -> ReadLineResult {
        try await withCheckedThrowingContinuation { done in host.read(request, pixels: pixels) { done.resume(with: $0) } }
    }
    func quit() {}
}

enum LanguageData {
    /// Where the language data is, under the names the app gives it. Nothing without OVERGLOSS_READING_DATA.
    static let folder = ProcessInfo.processInfo.environment["OVERGLOSS_READING_DATA"].map { URL(fileURLWithPath: $0) }

    static func reader() -> TesseractLineReader {
        let shelf = ReadingShelf()
        var files: [ReadingData: URL] = [:]
        for data in ReadingCatalog.measured.map(\.data) + [ReadingCatalog.english] {
            guard let file = folder?.appendingPathComponent(data.fileName), FileManager.default.fileExists(atPath: file.path) else { continue }
            files[data] = file
        }
        shelf.update(files)
        return TesseractLineReader(session: ReadingSession(helper: InProcessReading(), shelf: shelf), shelf: shelf)
    }
}

/// Finder, router and Tesseract together. On the Mac with Vision, elsewhere with what Vision answered there, or a Vision that sees nothing.
@Suite("Reading drawn screens", .serialized, .enabled(if: DrawnScreen.canDraw && LanguageData.folder != nil))
struct WholeReport {
    private func read(_ screen: DrawnScreen, as languages: [LanguageTag], _ reader: TesseractLineReader) async throws -> [TextLine] {
        #if os(macOS)
        let router = OCRRouter(first: VisionTextRecognizer(), reader: reader)
        #else
        let router = OCRRouter(first: FakeRecognizer(lines: screen.vision), reader: reader)
        #endif
        let display = DisplayGeometry(id: 1, frame: CGRect(origin: .zero, size: screen.image.size), scale: 1)
        let image = CapturedImage(source: screen.pixels ?? GrayPixels(image: screen.image), placement: ImagePlacement(display: display))
        var lines: [TextLine] = []
        // As the coordinator does it.
        for try await batch in router.recognize(image, hint: languages) {
            lines.removeAll { batch.replaces($0) }
            lines += batch.added
        }
        return lines
    }

    @Test("each language read on its own screens")
    func own() async throws {
        let reader = LanguageData.reader(), details = ProcessInfo.processInfo.environment["OVERGLOSS_DETAILS"] != nil
        for (language, screens) in Dictionary(grouping: try DrawnScreen.all(), by: \.language).sorted(by: { $0.key < $1.key }) {
            let tag = LanguageTag(bcp47: language)
            guard let entry = ReadingCatalog.entry(for: tag) else { continue }
            var cells: [String] = [], plain = ReadingScore(), mixed = ReadingScore(), strays = 0, slowest = 0.0, lines = 0
            for screen in screens.sorted(by: { $0.look > $1.look }) {
                let start = Date()
                let read = try await read(screen, as: [tag], reader)
                slowest = max(slowest, Date().timeIntervalSince(start))
                var one = ReadingScore(), two = ReadingScore()
                for line in screen.lines {
                    // "found" says where it is; what stands there counts.
                    let here = read.filter { $0.box.intersection(line.box).height > line.box.height * 0.5 && $0.box.midX > line.box.minX && $0.box.midX < line.box.maxX }
                    let got = here.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
                    if line.kind == "plain" { one.add(line.text, got) } else { two.add(line.text, got) }
                    if details, ReadingScore.normal(line.text) != ReadingScore.normal(got) { print("WRONG \(language) \(screen.look) \(line.text) | \(got)") }
                }
                let stray = read.filter { found in found.languageHint != nil && !screen.lines.contains { $0.box.insetBy(dx: -2, dy: -2).intersects(found.box) } }
                if details { for line in stray { print("JUNK \(language) \(screen.look) \(line.text) \(line.confidence)") } }
                if details { print("MARKS \(language) \(screen.look) \(read.filter { $0.languageHint != nil }.map { Int($0.confidence * 100) }.sorted())") }
                strays += stray.count
                lines += screen.lines.count
                plain = plain + one
                mixed = mixed + two
                cells.append("\(screen.look) \(one.text)/\(two.text)")
            }
            print("WHOLE \(language) plain \(plain.text) mixed \(mixed.text) numbers \(mixed.rightNumbers)/\(mixed.numbers) junk \(strays) of \(lines) slowest \(String(format: "%.1f", slowest)) s  \(cells.joined(separator: "  "))")
            // The gates of docs/07. When one fails, the language's level is wrong, not the gate.
            guard entry.level == .good else { continue }
            #expect(plain.rate <= 2 && mixed.rate <= 5 && mixed.rightNumbers == mixed.numbers, "\(language) isn't Good")
        }
    }

    @Test("several ticked languages: the right one is found, and quickly")
    func several() async throws {
        let reader = LanguageData.reader(), all = try DrawnScreen.all().filter { $0.look == "2x-dark" }
        for ticked in [["bn", "he", "hi"], ["ta", "ur", "ne", "hi"], ["he", "as", "bn"], ["ar", "fa", "ur"]] {
            for screen in all where ticked.contains(screen.language) {
                let start = Date(), read = try await read(screen, as: ticked.map { LanguageTag(bcp47: $0) }, reader)
                let time = Date().timeIntervalSince(start)
                var score = ReadingScore(), right = 0
                for line in screen.lines {
                    let here = read.filter { $0.box.intersects(line.box) && $0.box.midX > line.box.minX && $0.box.midX < line.box.maxX }
                    score.add(line.text, here.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " "))
                    if here.contains(where: { $0.languageHint?.languageCode == screen.language }) { right += 1 }
                }
                print("SEVERAL \(ticked) \(screen.language): \(score.text)% wrong, \(right) of \(screen.lines.count) in the right language, \(String(format: "%.1f", time)) s")
            }
        }
    }

    @Test("English stays as Vision read it, whatever is ticked")
    func english() async throws {
        let reader = LanguageData.reader()
        for screen in try DrawnScreen.all() where screen.language == "en" {
            var plain = ReadingScore(), ticked = ReadingScore()
            for languages in [[], ["he", "bn", "ur", "hi", "el"]] {
                let read = try await read(screen, as: languages.map { LanguageTag(bcp47: $0) }, reader)
                for line in screen.lines {
                    let got = read.filter { $0.box.midY > line.box.minY && $0.box.midY < line.box.maxY && $0.box.midX > line.box.minX && $0.box.midX < line.box.maxX }
                    let text = got.map(\.text).joined(separator: " ")
                    if languages.isEmpty { plain.add(line.text, text) } else { ticked.add(line.text, text) }
                    if line.text != text { print("ENGLISH \(languages) \(line.text) | \(text)") }
                }
            }
            print("ENGLISH \(screen.look) nothing ticked \(plain.text), five ticked \(ticked.text)")
            #expect(ticked.rate <= plain.rate + 0.5)
        }
    }

    /// Vision reads every screen again for each language, which takes the hosted Mac half an hour. Elsewhere
    /// its saved answers do.
    static let isQuick = {
        #if os(macOS)
        false
        #else
        true
        #endif
    }()

    @Test("text in other languages isn't mistaken for a ticked one", .enabled(if: isQuick))
    func others() async throws {
        let reader = LanguageData.reader(), screens = try DrawnScreen.all().filter { $0.look == "2x-light" }
        let details = ProcessInfo.processInfo.environment["OVERGLOSS_DETAILS"] != nil
        for entry in ReadingCatalog.offered {
            var wrong = 0, all = 0, worst: [String] = []
            for screen in screens where LanguageTag(bcp47: screen.language).scripts.isDisjoint(with: entry.language.scripts) {
                let read = try await read(screen, as: [entry.language], reader).filter { $0.languageHint != nil }
                if details, !read.isEmpty { print("MISTAKEN \(entry.id) on \(screen.language): \(read.count) of \(screen.lines.count) \(read.map { Int($0.confidence * 100) })") }
                wrong += read.count
                all += screen.lines.count
                worst += read.map { "\($0.text) \($0.confidence)" }
            }
            print("OTHERS \(entry.id) \(wrong) of \(all) lines  \(worst.prefix(4))")
        }
    }
}

struct GrayPixels: PixelSource {
    let image: GrayImage
    var size: CGSize { image.size }
    func gray() -> GrayImage? { image }
    func cropped(to rect: CGRect) -> (any PixelSource)? { image.cropped(to: rect).map(GrayPixels.init) }
    func patch(in rect: CGRect, maxSide: Int) -> PixelPatch? { nil }
}
#endif
