import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Reading what Vision can't")
struct OCRRouterTests {
    private let rows = [CGRect(x: 20, y: 20, width: 200, height: 16), CGRect(x: 20, y: 80, width: 300, height: 16)]

    private func image(_ boxes: [CGRect]) -> CapturedImage {
        let display = DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 400, height: 200), scale: 1)
        return CapturedImage(source: DrawnLines(width: 400, height: 200, lines: boxes), placement: ImagePlacement(display: display))
    }

    private func words(_ text: String, _ confidence: Int = 92) -> [ReadWord] {
        text.split(separator: " ").enumerated().map { ReadWord(String($1), confidence: confidence, left: $0 * 50, right: $0 * 50 + 45) }
    }

    /// The batches, and why it ended.
    private func read(
        _ vision: [TextLine], boxes: [CGRect]? = nil, reads: [String], knows: [String] = ["ko", "en", "ja"], _ reader: FakeLineReader,
        rules: OCRRouter.Rules = .init()
    ) async -> (batches: [RecognitionBatch], error: OverglossError?) {
        // The real clock runs on while hundreds of other tests keep the Mac busy.
        var rules = rules
        rules.limit = .seconds(600)
        let router = OCRRouter(first: Vision(lines: vision, languages: knows), reader: reader, rules: rules)
        var batches: [RecognitionBatch] = []
        do {
            for try await batch in router.recognize(image(boxes ?? rows), hint: reads.map { LanguageTag(bcp47: $0) }) { batches.append(batch) }
            return (batches, nil)
        } catch { return (batches, error as? OverglossError) }
    }

    /// What the coordinator would be left with.
    private func result(_ batches: [RecognitionBatch]) -> [String] {
        var lines: [TextLine] = []
        for batch in batches {
            lines.removeAll { batch.replaces($0) }
            lines += batch.added
        }
        return lines.sorted { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }.map(\.text)
    }

    @Test("24: without a ticked language that needs it, no line reader runs, and unread text is mentioned")
    func nothingTicked() async {
        let reader = FakeLineReader(["bn": .ready]) { _, _ in [] }
        let unread = await read([], reads: ["ko"], reader)
        #expect(unread.error == .unreadText)
        let fine = await read(rows.map { TextLine(text: "설정", box: $0) }, reads: ["ko"], reader)
        #expect(fine.error == nil)
        #expect(result(fine.batches).count == 2)
        #expect(await reader.calls.isEmpty)
    }

    @Test("24: a ticked language without its data asks for the download")
    func dataMissing() async {
        let reader = FakeLineReader(["bn": .missing(bytes: 11_000_000)]) { _, _ in [] }
        let ended = await read([], reads: ["bn"], reader)
        #expect(ended.error == .readingDataMissing(LanguageTag(bcp47: "bn"), bytes: 11_000_000))
    }

    @Test("25: what Vision read confidently and completely is not read again")
    func readAlready() async {
        let reader = FakeLineReader(["bn": .ready]) { [words] line, _ in line.width > 800 ? words("ফাইল খুলুন", 92) : words("Open the file now", 92) }
        let ended = await read([TextLine(text: "Open the file now", box: rows[0])], reads: ["bn"], reader)
        #expect(ended.batches.count == 2)
        #expect(ended.batches.first?.added.map(\.text) == ["Open the file now"])
        #expect(result(ended.batches) == ["Open the file now", "ফাইল খুলুন"])
    }

    @Test("25: sure Latin lines are read again when there are few lines, or when the picture turns out to hold the language")
    func sureButWrong() async {
        // Vision reads this Georgian line as Latin letters, with full confidence.
        let junk = "Rumongos Wi-Fi", right = "ჩართეთ Wi-Fi"
        let boxes = (0..<6).map { CGRect(x: 20, y: 10 + 30 * CGFloat($0), width: $0 == 5 ? 100 : 200, height: 16) }
        for (count, hasStrongLine, isRight) in [(1, false, true), (5, false, false), (5, true, true)] {
            let reader = FakeLineReader(["ka": .ready]) { [words] line, _ in line.width < 400 ? words("ფაილი გახსნა", 95) : words(right, 90) }
            let vision = boxes.prefix(count).map { TextLine(text: junk, box: $0) }
            let ended = await read(vision, boxes: Array(boxes.prefix(count)) + (hasStrongLine ? [boxes[5]] : []), reads: ["ka"], reader)
            #expect(result(ended.batches).prefix(count).allSatisfy { $0 == (isRight ? right : junk) }, "\(count) \(hasStrongLine)")
            // Nobody waits for it.
            #expect(ended.batches.first?.added.first?.text == junk)
        }
    }

    @Test("26: a line Vision read only a part of is read whole")
    func partlyRead() async {
        let mixed = words("Firefox খুলুন")
        let reader = FakeLineReader(["bn": .ready]) { _, _ in mixed }
        let part = TextLine(text: "Firefox", box: CGRect(x: 20, y: 20, width: 90, height: 16))
        let ended = await read([part], boxes: [rows[0]], reads: ["bn"], reader)
        #expect(result(ended.batches) == ["Firefox খুলুন"])
        // The part alone was never shown.
        #expect(ended.batches.allSatisfy { !$0.added.map(\.text).contains("Firefox") })
    }

    @Test("27: Arabic script goes to the Urdu reader, however sure Vision was")
    func urdu() async {
        let text = words("کیا آپ تبدیلیاں محفوظ کرنا چاہتے ہیں")
        let reader = FakeLineReader(["ur": .ready]) { _, _ in text }
        let junk = TextLine(text: "كيا اب تبديليان", box: rows[0], confidence: 1)
        let ended = await read([junk], boxes: [rows[0]], reads: ["ur"], reader)
        #expect(result(ended.batches) == ["کیا آپ تبدیلیاں محفوظ کرنا چاہتے ہیں"])
        // Not without Urdu.
        let other = FakeLineReader(["bn": .ready]) { _, _ in text }
        #expect(result(await read([junk], boxes: [rows[0]], reads: ["bn"], other).batches) == [junk.text])
        // Its own reading isn't sure either, but it is in the right language.
        let weak = words("کیا آپ تبدیلیاں محفوظ کرنا", 70)
        let unsure = FakeLineReader(["ur": .ready]) { _, _ in weak }
        #expect(result(await read([junk], boxes: [rows[0]], reads: ["ur"], unsure).batches) == ["کیا آپ تبدیلیاں محفوظ کرنا"])
        #expect(await other.calls.isEmpty)
    }

    @Test("27: Lao that Vision took for Thai is read again, unless the user reads Thai too")
    func lao() async {
        let text = words("ສົ່ງຂໍ້ຄວາມແລ້ວ", 75)
        let vision = TextLine(text: "สิ่งห์ความแล้ว", box: rows[0], confidence: 1)
        #expect(result(await read([vision], boxes: [rows[0]], reads: ["lo"], FakeLineReader(["lo": .ready]) { _, _ in text }).batches) == ["ສົ່ງຂໍ້ຄວາມແລ້ວ"])
        let withThai = await read([vision], boxes: [rows[0]], reads: ["lo", "th"], knows: ["th"], FakeLineReader(["lo": .ready]) { _, _ in text })
        #expect(result(withThai.batches) == [vision.text])
    }

    @Test("27: good Arabic stays when the user reads Arabic and Persian")
    func arabicBesidePersian() async {
        let same = words("مرحبا بالعالم")
        let reader = FakeLineReader(["fa": .ready]) { _, _ in same }
        let ended = await read([TextLine(text: "مرحبًا بالعالم", box: rows[0])], boxes: [rows[0]], reads: ["ar", "fa"], knows: ["ar"], reader)
        #expect(result(ended.batches) == ["مرحبًا بالعالم"])
    }

    @Test("28: a new line replaces every Vision line it overlaps, and its neighbour in the same Vision line stays")
    func replaces() async {
        let left = CGRect(x: 20, y: 20, width: 120, height: 16), right = CGRect(x: 260, y: 20, width: 100, height: 16)
        let reader = FakeLineReader(["he": .ready]) { line, _ in
            line.width > 350 ? [ReadWord("הגדרות", confidence: 95, left: 0, right: 50)] : [ReadWord("Wi-Fi", confidence: 95, left: 0, right: 50)]
        }
        let vision = [TextLine(text: "nintin Wi-Fi", box: left.union(right), confidence: 1)]
        let ended = await read(vision, boxes: [left, right], reads: ["he"], reader)
        #expect(result(ended.batches) == ["הגדרות", "Wi-Fi"])
        #expect(ended.batches.last?.replacedBoxes.count == 1)
    }

    @Test("29: the surest language wins, and below the minimum the first reader's text stays")
    func surest() async {
        let reader = FakeLineReader(["bn": .ready, "ta": .ready]) { [words] _, language in
            language.languageCode == "bn" ? words("কখ গঘ", 61) : words("கோப்பு திற", 95)
        }
        let ended = await read([], boxes: [rows[0]], reads: ["bn", "ta"], reader)
        #expect(result(ended.batches) == ["கோப்பு திற"])
        #expect(ended.batches.last?.added.first?.languageHint == LanguageTag(bcp47: "ta"))

        let unsure = FakeLineReader(["bn": .ready]) { [words] _, _ in words("কখ গঘ", 40) }
        let doubtful = TextLine(text: "Cafe", box: rows[0], confidence: 0.5)
        #expect(result(await read([doubtful], boxes: [rows[0]], reads: ["bn"], unsure).batches) == ["Cafe"])
        #expect(await read([], boxes: [rows[0]], reads: ["bn"], unsure).batches.isEmpty)
    }

    @Test("English that Vision read well stays when Hebrew is ticked, and Hebrew junk goes")
    func overVision() async {
        for (vision, words, expected) in [
            ("Water the plants on Monday", [("Monday", 95), ("חסד", 90), ("Water", 95), ("the", 95), ("plants", 95)], "Water the plants on Monday"),
            ("nin'on nx nina", [("פתיחת", 95), ("המסמך", 95)], "פתיחת המסמך"),
        ] {
            let answer = words.enumerated().map { ReadWord($1.0, confidence: $1.1, left: $0 * 50, right: $0 * 50 + 45) }
            let reader = FakeLineReader(["he": .ready], confirms: ["Water the plants on Monday"]) { _, _ in answer }
            #expect(result(await read([TextLine(text: vision, box: rows[0])], boxes: [rows[0]], reads: ["he"], reader).batches) == [expected])
        }
    }

    @Test("weak lines are believed among clear ones, unless they are as tall as a Dock icon")
    func weakLines() async {
        let small = (0..<4).map { CGRect(x: 20, y: 10 + 24 * CGFloat($0), width: 60 + 20 * CGFloat($0), height: 12) }
        let boxes = small + [CGRect(x: 200, y: 20, width: 190, height: 12), CGRect(x: 20, y: 130, width: 300, height: 44)]
        let reader = FakeLineReader(["bn": .ready]) { [words] line, _ in
            line.height > 90 ? words("ফাইল খুলুন", line.width > 700 ? 20 : 95) : words("চ80চ কখগঘ", 30)
        }
        let ended = await read([], boxes: boxes, reads: ["bn"], reader)
        #expect(result(ended.batches).filter { $0 == "ফাইল খুলুন" }.count == 5)
        #expect(result(ended.batches).count == 5)
    }

    @Test("a page of guesses is a page in another language, unless some lines are clear", arguments: [1, 3])
    func guesses(clear: Int) async {
        let boxes = (0..<8).map { CGRect(x: 20, y: 10 + 22 * CGFloat($0), width: 100 + 20 * CGFloat($0), height: 12) }
        let reader = FakeLineReader(["hi": .ready]) { [words] line, _ in
            // The shortest lines are the clear ones.
            words("फाइल खोलें", line.width < 480 + 80 * (clear - 1) ? 95 : 40)
        }
        let ended = await read([], boxes: boxes, reads: ["hi"], reader)
        #expect(result(ended.batches).count == (clear == 1 ? 0 : 8))
    }

    @Test("the language that fits is tried first on the next lines")
    func learns() async {
        let boxes = (0..<8).map { CGRect(x: 20, y: 10 + 22 * CGFloat($0), width: 200, height: 12) }
        let reader = FakeLineReader(["bn": .ready, "ta": .ready]) { [words] _, language in
            language.languageCode == "bn" ? [] : words("கோப்பு திற", 95)
        }
        var rules = OCRRouter.Rules()
        rules.linesAtOnce = 1
        let ended = await read([], boxes: boxes, reads: ["bn", "ta"], reader, rules: rules)
        #expect(result(ended.batches).count == 8)
        #expect(await reader.calls.count == 9)
    }

    @Test("languages that share a script are compared over the whole picture")
    func sharedScript() async {
        let reader = FakeLineReader(["hi": .ready, "ne": .ready]) { [words] line, language in
            // Hindi is a little ahead in the short line only.
            words("फ़ाइल सहेजें", language.languageCode == "ne" ? 93 : line.width > 500 ? 85 : 95)
        }
        let ended = await read([], reads: ["hi", "ne"], reader)
        #expect(ended.batches.flatMap(\.added).allSatisfy { $0.languageHint == LanguageTag(bcp47: "ne") })
    }

    @Test("a broken reader is an error only when there is nothing else to show")
    func broken() async {
        struct Broken: Error {}
        let reader = FakeLineReader(["bn": .ready]) { _, _ in throw Broken() }
        #expect(await read([], reads: ["bn"], reader).error == .readingFailed)
        let half = await read([TextLine(text: "Open the file now", box: rows[0])], reads: ["bn"], reader)
        #expect(half.error == nil)
        #expect(result(half.batches) == ["Open the file now"])
    }

    @Test("the overlay offers the download when nothing could be read, and also beside text that was")
    func offered() async {
        let bengali = LanguageTag(bcp47: "bn"), problem = OverglossError.readingDataMissing(bengali, bytes: 11_000_000)
        for lines in [[], [TextLine(text: "설정을 저장할까요", box: CGRect(x: 0, y: 150, width: 90, height: 16))]] {
            let reader = FakeLineReader(["bn": .missing(bytes: 11_000_000)]) { _, _ in [] }
            let coordinator = TranslationCoordinator(
                recognizer: OCRRouter(first: FakeRecognizer(lines: lines), reader: reader), grouper: BlockGrouper(words: FakeWords([])),
                resolver: LanguageResolver(detector: FakeDetector()), router: EngineRouter(order: [FakeEngine()]), log: NoLog())
            var last: JobSnapshot?
            let image = image(rows)
            for await next in await coordinator.start(
                preferences: LanguagePreferences(target: .english, reads: [bengali, .korean]), capture: { [image] })
            { last = next }
            #expect(last?.phase == (lines.isEmpty ? .empty(problem) : .partial))
            #expect(last?.problem == problem)
            #expect(last?.problem?.suggestedAction == .downloadReadingData(bengali))
        }
    }

    /// What the readers really made of these lines, on drawn dialogs.
    @Test(
        "a right line in German, Vietnamese or Turkish stays, whatever another script's reader makes of it",
        arguments: [
            ("Möchten Sie die Änderungen speichern?", "hy", [("ԽլծՀհէռո", 36), ("Sie", 90), ("die", 90), ("Anderungen", 90), ("speichern?", 90)]),
            ("Đổi mật khẩu", "te", [("చిర।", 73), ("mat", 90), ("khau", 90)]),
            ("Créé hier à midi", "el", [("(γόό", 70), ("hier", 90), ("a", 90), ("midi", 90)]),
            ("Vazgeç", "el", [("ναζαες", 49)]),
        ])
    func otherLatin(vision: String, language: String, answer: [(String, Int)]) async {
        let words = answer.enumerated().map { ReadWord($1.0, confidence: $1.1, left: $0 * 50, right: $0 * 50 + 45) }
        for confidence: Float in [1, 0.5] {
            let line = TextLine(text: vision, box: rows[0], confidence: confidence)
            let ended = await read([line], boxes: [rows[0]], reads: [language], FakeLineReader([language: .ready]) { _, _ in words })
            #expect(result(ended.batches) == [vision], "\(confidence)")
        }
    }

    @Test("Korean that Vision isn't sure of stays when the other reader only guesses")
    func unsureKorean() async {
        let line = TextLine(text: "암호 변경", box: rows[0], confidence: 0.5)
        let reader = FakeLineReader(["bn": .ready]) { [words] _, _ in words("গ্রক পপ", 60) }
        #expect(result(await read([line], boxes: [rows[0]], reads: ["bn", "ko"], reader).batches) == [line.text])
    }

    @Test("a page of Korean that Vision isn't sure of asks for no download")
    func unsurePage() async {
        let lines = rows.map { TextLine(text: "암호 변경", box: $0, confidence: 0.5) }
        let ended = await read(lines, reads: ["ko", "bn"], FakeLineReader(["bn": .missing(bytes: 1)]) { _, _ in [] })
        #expect(ended.error == nil)
    }

    @Test("a line that touches the row above or below doesn't take it along")
    func tightRows() async {
        // Vision's boxes are higher than the letters, so in a tight list they overlap by a pixel or two.
        let boxes = (0..<3).map { CGRect(x: 20, y: 20 + 16 * CGFloat($0), width: 200, height: 12) }
        let vision = [0, 2].map { TextLine(text: "설정 \($0)", box: boxes[$0].insetBy(dx: 0, dy: -6)) }
        let reader = FakeLineReader(["bn": .ready]) { [words] _, _ in words("ফাইল খুলুন", 92) }
        let ended = await read(vision, boxes: boxes, reads: ["bn", "ko"], reader)
        #expect(result(ended.batches) == ["설정 0", "ফাইল খুলুন", "설정 2"])
    }

    @Test("the other half of a Vision line stays when only one half could be read better")
    func otherHalf() async {
        let left = CGRect(x: 20, y: 20, width: 120, height: 16), right = CGRect(x: 160, y: 20, width: 80, height: 16)
        let reader = FakeLineReader(["he": .ready]) { line, _ in
            line.width > 300 ? [ReadWord("הגדרות", confidence: 95, left: 0, right: 50)] : []
        }
        let vision = TextLine(text: "n n Update", box: left.union(right), confidence: 1)
        // The gap is too small to be sure that these are two lines.
        #expect(result(await read([vision], boxes: [left, right], reads: ["he"], reader).batches) == ["הגדרות", "Update"])
    }

    @Test("guesses wait for the last batch, because nothing takes them back")
    func earlyGuesses() async {
        let boxes = (0..<8).map { CGRect(x: 20, y: 10 + 22 * CGFloat($0), width: $0 == 0 ? 100 : 200, height: 12) }
        // One of them is clear by accident.
        let reader = FakeLineReader(["hi": .ready]) { [words] line, _ in
            try await Task.sleep(for: .milliseconds(20))
            return words("फाइल खोलें", line.width < 700 ? 95 : 40)
        }
        var rules = OCRRouter.Rules()
        rules.firstResults = .zero
        rules.linesAtOnce = 1
        #expect(await read([], boxes: boxes, reads: ["hi"], reader, rules: rules).batches.isEmpty)
    }

    @Test("whatever the readers say, no line is lost and none is there twice", arguments: 0..<30)
    func noneLost(seed: Int) async {
        var state = UInt64(seed + 1)
        func dice(_ sides: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(sides))
        }
        var boxes: [CGRect] = [], vision: [TextLine] = []
        let texts = ["설정 저장", "Open the file", "Möchten Sie das", "nintin nx", "สิ่งห์ความ", "Настройки"]
        for row in 0..<7 {
            let y = 8 + CGFloat(row) * 25
            let two = [CGRect(x: 20, y: y, width: 100 + CGFloat(dice(60)), height: 14), CGRect(x: 240, y: y, width: 60 + CGFloat(dice(80)), height: 14)]
            boxes += two
            func line(_ box: CGRect) -> TextLine {
                TextLine(text: texts[dice(texts.count)], box: box.insetBy(dx: -1, dy: -CGFloat(dice(8))), confidence: [0.3, 0.5, 1][dice(3)])
            }
            switch dice(4) {
            case 0: vision.append(line(two[0].union(two[1])))
            case 1: vision.append(line(two[dice(2)]))
            case 2: vision += two.map(line)
            default: break
            }
        }
        let marks = (0..<400).map { _ in dice(100) }
        let reader = FakeLineReader(["bn": .ready, "he": .ready]) { [words] line, language in
            let mark = marks[(line.width * 7 + language.bcp47.count) % 400]
            return mark < 20 ? [] : words(language.languageCode == "bn" ? "ফাইল খুলুন" : "פתיחת המסמך", mark)
        }
        var rules = OCRRouter.Rules()
        rules.firstResults = seed % 2 == 0 ? .zero : .seconds(60)
        let ended = await read(vision, boxes: boxes, reads: ["bn", "he", "ko"], reader, rules: rules)
        var shown: [TextLine] = []
        for batch in ended.batches {
            shown.removeAll { batch.replaces($0) }
            shown += batch.added
        }
        for (index, line) in shown.enumerated() {
            for other in shown[(index + 1)...] where RecognitionBatch(added: [], replacedBoxes: [line.box]).replaces(other) {
                Issue.record("\(line.text) and \(other.text) are in the same place")
            }
        }
        for line in vision where !shown.contains(where: { RecognitionBatch(added: [], replacedBoxes: [$0.box]).replaces(line) }) {
            Issue.record("\(line.text) is gone")
        }
    }

    @Test("slow lines come in two parts, and nothing is lost")
    func slow() async {
        let boxes = (0..<8).map { CGRect(x: 20, y: 10 + 22 * CGFloat($0), width: 200, height: 12) }
        let reader = FakeLineReader(["bn": .ready]) { [words] _, _ in
            try await Task.sleep(for: .milliseconds(20))
            return words("ফাইল খুলুন", 92)
        }
        var rules = OCRRouter.Rules()
        rules.firstResults = .milliseconds(30)
        rules.linesAtOnce = 2
        let ended = await read([], boxes: boxes, reads: ["bn"], reader, rules: rules)
        #expect(ended.batches.count == 2)
        #expect(result(ended.batches).count == 8)
    }
}

/// Vision with other languages on its list.
private struct Vision: TextRecognizing {
    let lines: [TextLine]
    let languages: [String]
    func supportedLanguages() async -> [LanguageTag] { languages.map { LanguageTag(bcp47: $0) } }
    func recognize(_ image: CapturedImage, hint: [LanguageTag]) -> AsyncThrowingStream<RecognitionBatch, any Error> {
        AsyncThrowingStream {
            $0.yield(RecognitionBatch(added: lines))
            $0.finish()
        }
    }
}
