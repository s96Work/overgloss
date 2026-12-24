import Foundation
import Testing

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport

/// Live mode in small steps. The long clip is in `LiveClipTests`.
@Suite("Live mode")
struct LiveModeTests {
    private func plane(_ texts: [ClipText] = [], shade: UInt8 = 20, _ width: CGFloat = 480, _ height: CGFloat = 160) -> LumaPlane {
        ClipPixels(size: CGSize(width: width, height: height), texts: texts, background: { _, _ in shade }).plane
    }

    private func text(_ id: Int, _ text: String, x: CGFloat = 40, y: CGFloat, strength: Double = 1) -> ClipText {
        ClipText(id: id, text: text, box: CGRect(x: x, y: y, width: CGFloat(text.count) * 10, height: 20), strength: strength)
    }

    // MARK: - When to read

    @Test("31. reads when the picture is quiet, soon after known text went, and after 1.5 seconds when it never is")
    func settling() {
        var settler = LiveSettler()
        #expect(settler.due == nil)
        settler.changed(at: .seconds(10))
        settler.changed(at: .milliseconds(10_250))
        #expect(settler.due == .milliseconds(10_550))
        for step in 2...20 { settler.changed(at: .seconds(10) + .milliseconds(250) * step) }
        #expect(settler.due == .milliseconds(11_500))
        settler.began()
        #expect(settler.due == nil)
        settler.lookAgain(after: .seconds(20))
        #expect(settler.due == .milliseconds(20_400))
        settler.began()
        // Over a moving picture, known letters that vanish are the only sign of the next subtitle.
        for step in 0...6 {
            settler.changed(at: .seconds(30) + .milliseconds(250) * step)
            if step == 3 { settler.began() }
            if step == 1 || step >= 4 { settler.lostText(at: .seconds(30) + .milliseconds(250) * step) }
            if step == 1 { #expect(settler.due == .milliseconds(30_550), "waits for quiet") }
        }
        #expect(settler.due == .milliseconds(31_300))
    }

    // MARK: - What to read

    @Test("32. only the changed part is read again, and never half a line")
    func changedAreas() throws {
        var changes = ChangeDetector()
        let first = plane([text(1, "one line that stays here", y: 20)])
        var hasMoved = changes.add(first)
        #expect(hasMoved)
        #expect(ChangeDetector.areas(changes.unread(), in: first, lines: []) == [first.bounds])
        changes.markRead(first.bounds, of: first, hadNewText: true)
        hasMoved = changes.add(first)
        #expect(!hasMoved)
        #expect(!changes.unread().contains(true))

        let second = plane([text(1, "one line that stays here", y: 20), text(2, "new", y: 120)])
        hasMoved = changes.add(second)
        #expect(hasMoved)
        let known = [CGRect(x: 40, y: 20, width: 240, height: 20), CGRect(x: 60, y: 95, width: 300, height: 20)]
        let areas = ChangeDetector.areas(changes.unread(), in: second, lines: known)
        let area = try #require(areas.first)
        #expect(areas.count == 1 && area.contains(CGRect(x: 40, y: 120, width: 30, height: 20)))
        #expect(area.contains(known[1]) && !area.overlaps(known[0]))
    }

    @Test("32. a blinking cursor is read once for each of its two looks")
    func blinking() {
        var changes = ChangeDetector()
        let on = plane([text(1, "|", y: 40)]), off = plane()
        for (index, frame) in [on, off, on, off, on, off].enumerated() {
            let hasMoved = changes.add(frame)
            #expect(hasMoved)
            #expect(changes.unread().contains(true) == (index < 2), "look \(index)")
            changes.markRead(frame.bounds, of: frame, hadNewText: index == 0)
        }
        // New text means that nothing is known about the other look any more.
        let word = plane([text(2, "word", y: 40)])
        _ = changes.add(word)
        changes.markRead(word.bounds, of: word, hadNewText: true)
        _ = changes.add(on)
        #expect(changes.unread().contains(true))
    }

    @Test("a frame's bytes become brightness, whatever the length of its rows")
    func luma() throws {
        // Two pixels a row, and four bytes that belong to no pixel.
        let bytes: [UInt8] = [255, 255, 255, 255, 0, 0, 0, 255, 9, 9, 9, 9, 0, 0, 255, 255, 0, 255, 0, 255, 9, 9, 9, 9]
        let plane = try #require(bytes.withUnsafeBytes { LumaPlane(bgra: $0, width: 2, height: 2, bytesPerRow: 12) })
        #expect(plane.bytes == [255, 0, 53, 182])
        #expect(bytes.withUnsafeBytes { LumaPlane(bgra: $0, width: 2, height: 3, bytesPerRow: 12) } == nil)
        #expect(LumaPlane.luma(.white) == 255 && LumaPlane.luma(.black) == 0)
    }

    @Test("43. of the next frame only the redrawn part is looked at, and the same picture drawn again is no change")
    func redrawn() throws {
        var bytes = [UInt8](repeating: 40, count: 20 * 4 * 10)
        func plane() throws -> LumaPlane {
            try #require(bytes.withUnsafeBytes { LumaPlane(bgra: $0, width: 20, height: 10, bytesPerRow: 80) })
        }
        var known = try plane()
        func refresh(_ rects: [CGRect]) -> Bool { bytes.withUnsafeBytes { known.refresh(rects, bgra: $0, bytesPerRow: 80) } }
        #expect(!refresh([CGRect(x: 0, y: 0, width: 20, height: 10)]))
        for channel in 0..<3 { bytes[3 * 80 + 5 * 4 + channel] = 200 }
        #expect(!refresh([CGRect(x: 10, y: 0, width: 10, height: 10)]), "outside of what was redrawn")
        #expect(refresh([CGRect(x: 10, y: 0, width: 10, height: 10), CGRect(x: 4.5, y: 2.5, width: 3, height: 90)]))
        #expect(try known == plane())
        #expect(!refresh([CGRect(x: 0, y: 0, width: 20, height: 10)]))
        #expect(!refresh([CGRect(x: 30, y: 0, width: 5, height: 5)]))
    }

    // MARK: - The same text or not

    @Test("33. look-alike letters, marks and spaces are a misreading; a digit never is", arguments: [
        ("Where are you going?", "Where are you goinq?", TextLikeness.close(1)),
        ("I will call you", "l wilI call you", .close(2)),
        ("Hello, world.", "Hello world", .same),
        ("I’ll be there", "I'll be there", .same),
        ("Il est arrivé", "Il est arrive", .same),
        ("어디로 가고 있어요", "어디로가고 있어요.", .same),
        ("어디로 가고 있어요", "어디로 가고 있이요", .close(1)),
        ("Room 12", "Room 13", .otherNumbers),
        ("Room 12", "Room l2", .otherNumbers),
        ("It costs 1.5", "It costs 15", .otherNumbers),
        ("It is -5 outside", "It is 5 outside", .otherNumbers),
        ("Meet at 12:30", "Meet at 12:30.", .same),
        ("1,000 people", "1.000 people", .same),
        ("us", "US", .close(2)),
        ("cat", "car", .different),
        ("Are you coming?", "Are you coming", .close(1)),
        ("Where are you going", "I have no idea", .different),
        ("", "x", .different),
    ])
    func likeness(_ a: String, _ b: String, _ expected: TextLikeness) {
        #expect(TextLikeness.of(a, b) == expected)
        #expect(TextLikeness.of(b, a) == expected)
    }

    @Test("34. the letters' shapes are recognised over another background, and one other letter is noticed")
    func inkMask() throws {
        func frame(_ words: String, _ seed: UInt64, x: CGFloat = 40) -> ClipPixels {
            ClipPixels(size: CGSize(width: 480, height: 80), texts: [text(1, words, x: x, y: 30)]) { column, row in
                var numbers = SeededNumbers(seed: seed &+ UInt64(column * 31 + row))
                return UInt8(20 + numbers.next() % 90)
            }
        }
        let box = CGRect(x: 40, y: 30, width: 180, height: 20)
        let colors = TextColors(text: PixelColor(red: 0.94, green: 0.94, blue: 0.94), background: PixelColor(red: 0.2, green: 0.2, blue: 0.2))
        let mask = try #require(InkMask(of: box, colors: colors, in: frame("Is it now or later", 1).plane))
        #expect(mask.matches(frame("Is it now or later", 2).plane))
        #expect(!mask.matches(frame("Is it not or later", 1).plane))
        #expect(!mask.matches(frame("Is it now or later", 2, x: 43).plane))
        #expect(mask.matches(frame("Is it now or later", 2, x: 43).plane, reach: 3))
        #expect(InkMask(of: box, colors: TextColors(text: .white, background: .white), in: plane()) == nil)
    }

    // MARK: - One session

    @Test("35. on a picture that stays the same, no misreading draws or translates anything again")
    func misreadings() async throws {
        let stage = LiveStage(reader: ClipReader(.many, seed: 7))
        let lines = (0..<4).map { text($0, "This line number stays the same", y: 20 + CGFloat($0) * 40) }
        // Something at their end changes all the time, so all four are read again and again.
        var numbers = SeededNumbers(seed: 3), settled = 0
        for step in 0..<240 {
            await stage.show(lines, size: CGSize(width: 480, height: 200)) { column, _ in column > 45 ? UInt8(numbers.next() % 200) : 20 }
            if step == 20 { settled = stage.draws.count }
        }
        #expect(await stage.session.done.readings > 30)
        #expect(stage.reader.counts.wrong > 30)
        #expect(settled >= 4 && stage.draws.count == settled, "\(stage.draws.count) instead of \(settled)")
        #expect(await stage.engine.jobs.flatMap(\.segments).count == settled)
    }

    @Test("36. a doubtful letter over a moving picture is looked at twice; a changed digit counts at once")
    func doubt() {
        let box = CGRect(x: 40, y: 40, width: 200, height: 20), all = CGRect(x: 0, y: 0, width: 480, height: 160)
        func moving(_ seed: UInt64) -> LumaPlane {
            ClipPixels(size: all.size, texts: []) { column, row in
                var numbers = SeededNumbers(seed: seed &+ UInt64(column * 31 + row))
                return UInt8(numbers.next() % 250)
            }.plane
        }
        func line(_ words: String) -> TextLine { TextLine(text: words, box: box) }
        var live = LiveText()
        func merge(_ lines: [TextLine], _ plane: LumaPlane) -> LiveText.Outcome { live.merge(lines, in: all, of: plane) }
        #expect(merge([line("Do it now, please")], moving(1)).hasChanged)
        // Once is a misreading.
        #expect(merge([line("Do it not, please")], moving(2)) == .init(hasChanged: false, doubtful: [box]))
        #expect(merge([line("Do it now, please")], moving(3)) == .init())
        // Twice in a row is not.
        #expect(!merge([line("Do it not, please")], moving(4)).hasChanged)
        #expect(merge([line("Do it not, please")], moving(5)).hasChanged)
        #expect(live.lines.map(\.text) == ["Do it not, please"])
        // Not read at all: the same.
        #expect(merge([], moving(6)) == .init(hasChanged: false, doubtful: [box]))
        #expect(merge([line("Do it not, please")], moving(7)) == .init())
        _ = merge([], moving(8))
        #expect(merge([], moving(9)).hasChanged)
        #expect(live.lines.isEmpty)
        // On a plain background there is no doubt that a line is gone.
        _ = merge([line("Room 12 is free")], moving(10))
        #expect(merge([line("Room 13 is free")], moving(11)).hasChanged)
        #expect(merge([], plane()).hasChanged)
        #expect(live.lines.isEmpty)
    }

    @Test("36. a line read in pieces, and pieces read as one line, are the same line when they say the same")
    func pieces() {
        let all = CGRect(x: 0, y: 0, width: 480, height: 160)
        func moving(_ seed: UInt64) -> LumaPlane {
            ClipPixels(size: all.size, texts: []) { column, row in
                var numbers = SeededNumbers(seed: seed &+ UInt64(column * 31 + row))
                return UInt8(numbers.next() % 250)
            }.plane
        }
        let whole = [TextLine(text: "Our cook drew the cup", box: CGRect(x: 40, y: 40, width: 210, height: 20))]
        let parts = [
            TextLine(text: "Our", box: CGRect(x: 41, y: 40, width: 31, height: 20)),
            TextLine(text: "cook drew the cup.", box: CGRect(x: 80, y: 41, width: 171, height: 20)),
        ]
        for (first, second) in [(whole, parts), (parts, whole)] {
            var live = LiveText()
            _ = live.merge(first, in: all, of: moving(1))
            #expect(live.merge(second, in: all, of: moving(2)) == .init())
            #expect(live.lines == first)
        }
        // One of the pieces is misread as well: the other one isn't a line of its own.
        var doubtful = LiveText()
        _ = doubtful.merge([TextLine(text: "I have the silver rings", box: CGRect(x: 40, y: 40, width: 230, height: 20))], in: all, of: moving(1))
        let misread = [
            TextLine(text: "I", box: CGRect(x: 40, y: 40, width: 10, height: 20)),
            TextLine(text: "have the silver ringx", box: CGRect(x: 48, y: 40, width: 222, height: 20)),
        ]
        #expect(!doubtful.merge(misread, in: all, of: moving(2)).hasChanged)
        #expect(doubtful.lines.map(\.text) == ["I have the silver rings"])
        // Another number in one of the pieces is news all the same.
        var live = LiveText()
        _ = live.merge([TextLine(text: "Room 12 is free", box: CGRect(x: 40, y: 40, width: 150, height: 20))], in: all, of: moving(1))
        let other = [
            TextLine(text: "Room 13", box: CGRect(x: 40, y: 40, width: 70, height: 20)),
            TextLine(text: "is free", box: CGRect(x: 120, y: 40, width: 70, height: 20)),
        ]
        #expect(live.merge(other, in: all, of: moving(2)).hasChanged)
        #expect(live.lines.map(\.text) == ["Room 13", "is free"])
    }

    @Test("36. a line that is misread while it fades out isn't drawn once more")
    func fadingOut() {
        func frame(_ strength: Double, _ seed: UInt64) -> LumaPlane {
            ClipPixels(size: CGSize(width: 480, height: 80), texts: [text(1, "The train has left", y: 30, strength: strength)]) { column, row in
                var numbers = SeededNumbers(seed: seed &+ UInt64(column * 31 + row))
                return UInt8(10 + numbers.next() % 80)
            }.plane
        }
        // Too pale to tell its colours from the picture's.
        func line(_ words: String, isPale: Bool) -> TextLine {
            let colors = TextColors(text: PixelColor(red: 0.94, green: 0.94, blue: 0.94), background: PixelColor(red: 0.1, green: 0.1, blue: 0.1))
            return TextLine(text: words, box: CGRect(x: 40, y: 30, width: 180, height: 20), colors: isPale ? nil : colors)
        }
        let all = CGRect(x: 0, y: 0, width: 480, height: 80)
        var live = LiveText()
        _ = live.merge([line("The train has left", isPale: false)], in: all, of: frame(1, 1))
        let outcome = live.merge([line("(he train has left", isPale: true)], in: all, of: frame(0.2, 2))
        #expect(!outcome.hasChanged && outcome.doubtful.count == 1)
        // Still there a moment later, so it is another line.
        #expect(live.merge([line("(he train has left", isPale: true)], in: all, of: frame(0.2, 3)).hasChanged)
    }

    @Test("45. text that was read while it was still fading in is drawn in the colour it has by then")
    func pale() async throws {
        let isBright = Gate()
        let engine = FakeEngine { job, output in
            await isBright.wait()
            for segment in job.segments { output.yield(TranslatedBlock(id: segment.id, text: "A translation")) }
        }
        let stage = LiveStage(engine: engine, waitsForEngine: false)
        // Over a moving picture it is read before the fade ends.
        var numbers = SeededNumbers(seed: 4)
        func show(_ strength: Double, _ frames: Int) async {
            for _ in 0..<frames {
                await stage.show([text(1, "Something to read", y: 40, strength: strength)]) { _, _ in UInt8.random(in: 10...40, using: &numbers) }
            }
        }
        await show(0.5, 8)
        let before = try #require(await stage.session.snapshot.blocks.first?.block.colors)
        #expect(before.text.luminance < 0.5)
        await show(1, 1)
        await isBright.open()
        await stage.update { $0.contains { $0.translation != nil } }
        let drawn = try #require(stage.draws.first)
        #expect(LumaPlane.luma(drawn.colors.text) > 220, "\(drawn.colors)")
        await show(1, 12)
        #expect(stage.draws.count == 1)
    }

    @Test("37. a line that was read when half of it was still outside gets its words once it is inside")
    func scrolledIn() {
        let all = CGRect(x: 0, y: 0, width: 480, height: 160)
        let colors = TextColors(text: PixelColor(red: 0.94, green: 0.94, blue: 0.94), background: PixelColor(red: 0.08, green: 0.08, blue: 0.08))
        func frame(_ y: CGFloat) -> LumaPlane { plane([text(1, "Bring something to eat", y: y)]) }
        var live = LiveText()
        _ = live.merge([TextLine(text: "Rrino somethino to eat", box: CGRect(x: 40, y: 143, width: 220, height: 17), colors: colors)], in: all, of: frame(143))
        let words = "Bring something to eat"
        _ = live.merge([TextLine(text: words, box: CGRect(x: 40, y: 125, width: 220, height: 20), colors: colors)], in: all, of: frame(125))
        #expect(live.lines.map(\.text) == [words])
        // From then on it only moves.
        let outcome = live.merge([TextLine(text: "Bring somethinq to eat", box: CGRect(x: 40, y: 85, width: 220, height: 20), colors: colors)], in: all, of: frame(85))
        #expect(outcome.hasChanged && live.lines.map(\.text) == [words])
    }

    @Test("36. text that comes back is the text it was, so the cache knows it")
    func comesBack() {
        let all = CGRect(x: 0, y: 0, width: 480, height: 160)
        var live = LiveText()
        _ = live.merge([TextLine(text: "I will wait", box: CGRect(x: 40, y: 40, width: 110, height: 20))], in: all, of: plane())
        _ = live.merge([], in: all, of: plane())
        #expect(live.lines.isEmpty)
        _ = live.merge([TextLine(text: "l will wait.", box: CGRect(x: 40, y: 40, width: 110, height: 20))], in: all, of: plane())
        #expect(live.lines.map(\.text) == ["I will wait"])
    }

    @Test("37. a chat that scrolls takes its translations along; only the new line is translated")
    func scrolling() async throws {
        let stage = LiveStage(size: CGSize(width: 480, height: 200))
        let words = ["Are you coming tonight", "Yes but a little later", "Bring something to drink", "Of course I will", "See you there"]
        func chat(_ count: Int, _ offset: CGFloat = 0) -> [ClipText] {
            (0..<count).map { text($0, words[$0], x: 24, y: 150 - CGFloat(count - 1 - $0) * 45 + offset) }
        }
        for _ in 0..<4 { await stage.show(chat(3)) }
        #expect(stage.draws.count == 3)
        // The new line pushes the others up in a few steps.
        for step in [30, 15, 0, 0, 0, 0] { await stage.show(chat(4, CGFloat(step))) }
        #expect(stage.draws.count == 4 && stage.moves.count == 3)
        #expect(stage.layout.plan.count == 4)
        for _ in 0..<4 { await stage.show(chat(5)) }
        #expect(stage.draws.count == 5)
        #expect(await stage.engine.jobs.flatMap(\.segments).map(\.text) == words)
        // Each translation stands where its original is now.
        for block in stage.layout.plan {
            let original = try #require(chat(5).first { block.fullText.hasSuffix($0.text) })
            #expect(abs(block.frame.minY * 2 - original.box.minY) < 8, "\(block.fullText)")
        }
    }

    @Test("37. messages of a chat stay apart, or together, whatever comes and goes around them")
    func steadyBlocks() async {
        func line(_ words: String, _ y: CGFloat, height: CGFloat = 20) -> TextLine {
            TextLine(text: words, box: CGRect(x: 20, y: y, width: CGFloat(words.count) * 10, height: height))
        }
        let grouper = BlockGrouper()
        let first = line("the quick brown fox jumps over", 20), second = line("a very lazy dog in the garden", 46)
        let together = await grouper.group([first, second])
        #expect(together.count == 1)
        let apart = [BlockGrouper.Known(lines: [first], isOpen: false), .init(lines: [second], isOpen: false)]
        #expect(await grouper.group([first, second], known: apart).map(\.lines) == [[first], [second]])
        // A message that comes much later is none of theirs, a line that was only missed is.
        let third = line("and then it runs far away home", 72)
        #expect(await grouper.group([first, second, third], known: [.init(lines: [first, second], isOpen: false)]).map(\.lines) == [[first, second], [third]])
        #expect(await grouper.group([first, second, third], known: [.init(lines: [first, second], isOpen: true)]).map(\.lines) == [[first, second, third]])
        #expect(await grouper.group([first, second, third], known: [.init(lines: [second, third], isOpen: true)]).map(\.lines) == [[first, second, third]])
        // Too far apart for the rules, but they were one block.
        let far = line("which nobody would have expected", 120)
        #expect(await grouper.group([first, far], known: [.init(lines: [first, far], isOpen: false)]).map(\.lines) == [[first, far]])
    }

    @Test("38. text of an app that is never translated reaches no engine, also when its window moves in")
    func excludedApp() async throws {
        let preferences = LanguagePreferences(target: tag("ko"), appRules: [AppRule(app: "bank", isNeverTranslated: true)])
        let stage = LiveStage(preferences: preferences)
        let chat = AppArea(frame: CGRect(x: 0, y: 0, width: 480, height: 160), app: "chat")
        let bank = AppArea(frame: CGRect(x: 0, y: 80, width: 480, height: 80), app: "bank")
        for _ in 0..<4 { await stage.show([text(1, "Nothing secret here", y: 20)], windows: [chat]) }
        #expect(stage.layout.plan.count == 1)
        for _ in 0..<4 {
            await stage.show([text(1, "Nothing secret here", y: 20), text(2, "Your balance is low", y: 110)], windows: [bank, chat])
        }
        #expect(await stage.engine.jobs.flatMap(\.segments).map(\.text) == ["Nothing secret here"])
        let covering = AppArea(frame: chat.frame, app: "bank")
        for _ in 0..<4 { await stage.show([text(3, "Your balance is low", y: 20)], windows: [covering, chat]) }
        #expect(await stage.engine.jobs.count == 1)
        #expect(stage.layout.plan.isEmpty)
        #expect(await stage.session.snapshot.problem == .appExcluded)
    }

    // MARK: - Another window

    private func window(_ id: UInt32, _ frame: CGRect = CGRect(x: 0, y: 0, width: 480, height: 160), app: String = "film") -> AppArea {
        AppArea(frame: frame, app: app, id: id)
    }

    @Test("121. when another window comes to the front, the translations go with the next frame, before anything is read",
          arguments: ["notes", "film"])
    func otherWindow(app: String) async {
        // The second one can be of the same app, in exactly the same place.
        let stage = LiveStage(), film = window(1), other = window(2, app: app)
        for _ in 0..<4 { await stage.show([text(1, "Where are you going", y: 60)], windows: [film]) }
        #expect(stage.layout.plan.count == 1)
        let readings = await stage.session.done.readings
        await stage.show([text(2, "Notes for tomorrow", y: 64)], windows: [other, film])
        await stage.update()
        #expect(stage.layout.plan.isEmpty)
        #expect(await stage.session.done.readings == readings)
        for _ in 0..<4 { await stage.show([text(2, "Notes for tomorrow", y: 64)], windows: [other, film]) }
        #expect(stage.layout.plan.count == 1)
        // And back. The first text is known, so no engine is asked again.
        await stage.show([text(1, "Where are you going", y: 60)], windows: [film, other])
        await stage.update()
        #expect(stage.layout.plan.isEmpty)
        for _ in 0..<4 { await stage.show([text(1, "Where are you going", y: 60)], windows: [film, other]) }
        #expect(stage.layout.plan.count == 1)
        #expect(await stage.engine.jobs.flatMap(\.segments).map(\.text) == ["Where are you going", "Notes for tomorrow"])
        #expect(await stage.session.due == nil)
    }

    @Test("121. a window over one text leaves the translation of the other as it is")
    func partlyCovered() async {
        let stage = LiveStage(), film = window(1), small = window(2, CGRect(x: 0, y: 90, width: 480, height: 70), app: "chat")
        let first = text(1, "Nothing covers this", y: 20)
        for _ in 0..<4 { await stage.show([first, text(2, "Something covers this", y: 120)], windows: [film]) }
        #expect(stage.layout.plan.count == 2 && stage.draws.count == 2)
        let kept = stage.layout.plan.first
        await stage.show([first], windows: [small, film])
        await stage.update()
        #expect(stage.layout.plan.first == kept && stage.layout.plan.count == 1)
        for _ in 0..<6 { await stage.show([first], windows: [small, film]) }
        #expect(stage.layout.plan.first == kept && stage.draws.count == 2)
        // Icons in the menu bar and the like come and go all the time.
        let icon = AppArea(frame: CGRect(x: 0, y: 0, width: 480, height: 60), app: nil, isSystem: true, id: 9)
        await stage.show([first], windows: [icon, small, film])
        await stage.update()
        #expect(stage.layout.plan.first == kept)
    }

    @Test("122. while the letters of a text stay where they are, its translation stays: the window gets larger, or nobody sees the new one")
    func samePicture() async {
        let stage = LiveStage(), film = window(1), ghost = window(2, app: "ghost"), words = [text(1, "Where are you going", y: 60)]
        for _ in 0..<4 { await stage.show(words, windows: [film]) }
        let shown = stage.layout.plan, readings = await stage.session.done.readings
        for step in 0..<20 {
            let larger = window(1, CGRect(x: 0, y: 0, width: 480 + step * 8, height: 160))
            await stage.show(words, windows: step % 2 == 0 ? [ghost, larger] : [larger])
            await stage.update()
            #expect(stage.layout.plan == shown, "step \(step)")
        }
        #expect(shown.count == 1 && stage.draws.count == 1)
        // What changes below a sheet of glass is seen all the same.
        for _ in 0..<6 { await stage.show(words, windows: [ghost, film]) }
        await stage.update()
        #expect(stage.layout.plan == shown)
        await stage.show([text(2, "Notes for tomorrow", y: 64)], windows: [ghost, window(3, app: "notes"), film])
        await stage.update()
        #expect(stage.layout.plan.isEmpty)
        #expect(await stage.session.done.readings == readings)
    }

    @Test("123. text that was still being read when its window went away is never shown", arguments: [false, true])
    func readingTooLate(isCovered: Bool) async {
        let reader = SlowReader(), engine = FakeEngine()
        let session = LiveStage.session(reader, engine, LanguagePreferences(target: tag("ko")))
        let film = window(1), other = window(2, app: "notes"), size = CGSize(width: 480, height: 160)
        await session.receive(LiveStage.frame([text(1, "Where are you going", y: 60)], size, windows: [film]), at: .zero)
        let working = Task { await session.work(at: .seconds(1)) }
        await reader.waitUntilReading()
        if isCovered {
            await session.receive(LiveStage.frame([text(2, "Notes for tomorrow", y: 64)], size, windows: [other, film]), at: .seconds(1))
        }
        await reader.goOn()
        await working.value
        await session.settleTranslations()
        #expect(await session.snapshot.blocks.map(\.block.text) == (isCovered ? [] : ["Where are you going"]))
        #expect(await engine.jobs.count == (isCovered ? 0 : 1))
        guard isCovered else { return }
        await session.work(at: .seconds(3))
        #expect(await session.snapshot.blocks.map(\.block.text) == ["Notes for tomorrow"])
        #expect(await session.due == nil)
    }

    @Test("124. where the text of the other window was says nothing about the middle of this one")
    func newScene() throws {
        let canvas = CGRect(x: 0, y: 0, width: 1000, height: 800)
        func plan(_ scene: Int) throws -> PlannedBlock {
            var layout = LiveLayout(measurer: FakeMeasurer())
            _ = layout.update(snapshot([(1, [CGRect(x: 180, y: 60, width: 160, height: 22)])]), canvas: canvas)
            var next = snapshot([(2, [CGRect(x: 111, y: 60, width: 300, height: 22)])])
            next.scene = scene
            _ = layout.update(next, canvas: canvas)
            return try #require(layout.plan.last)
        }
        #expect(try plan(0).alignment == .center)
        #expect(try plan(1).alignment == .left)
    }

    @Test("125. the list of windows can be a moment ahead of the picture: the translation goes with the first picture of the new window")
    func pictureBehind() async {
        let stage = LiveStage(), film = window(1), other = window(2, app: "notes")
        let old = [text(1, "Where are you going", y: 60)], new = [text(2, "Notes for tomorrow", y: 64)]
        for _ in 0..<4 { await stage.show(old, windows: [film]) }
        await stage.show(old, windows: [other, film])
        await stage.update()
        #expect(stage.layout.plan.count == 1)
        let readings = await stage.session.done.readings
        await stage.show(new, windows: [other, film])
        await stage.update()
        #expect(stage.layout.plan.isEmpty)
        #expect(await stage.session.done.readings == readings)
        // The same when just that picture is the one that is read.
        let size = CGSize(width: 480, height: 160), session = LiveStage.session(ClipReader(), FakeEngine(), LanguagePreferences(target: tag("ko")))
        await session.receive(LiveStage.frame([], size, windows: [film]), at: .zero)
        await session.receive(LiveStage.frame(old, size, windows: [other, film]), at: .milliseconds(250))
        await session.work(at: .milliseconds(600))
        #expect(await session.snapshot.blocks.count == 1)
        await session.receive(LiveStage.frame(new, size, windows: [other, film]), at: .milliseconds(650))
        #expect(await session.snapshot.blocks.isEmpty)
    }

    @Test("126. when an app that is never translated goes, what was below it is translated, and nothing of its own is")
    func excludedAppLeaves() async {
        let preferences = LanguagePreferences(target: tag("ko"), appRules: [AppRule(app: "bank", isNeverTranslated: true)])
        let bank = window(2, app: "bank"), notes = window(1, app: "notes"), secret = [text(1, "Your balance is low", y: 60)]
        let stage = LiveStage(preferences: preferences), below = [text(2, "Notes for tomorrow", y: 64)]
        for _ in 0..<4 { await stage.show(secret, windows: [bank, notes]) }
        #expect(await stage.session.snapshot.problem == .appExcluded)
        for _ in 0..<8 { await stage.show(below, windows: [notes]) }
        #expect(stage.layout.plan.count == 1)
        #expect(await stage.session.snapshot.problem == nil)
        #expect(await stage.session.due == nil)
        #expect(await stage.engine.jobs.flatMap(\.segments).map(\.text) == ["Notes for tomorrow"])
        // Nor does it matter that the picture stays the same, as below a transparent window.
        let clear = LiveStage(preferences: preferences)
        for _ in 0..<4 { await clear.show(below, windows: [bank, notes]) }
        #expect(await clear.engine.jobs.isEmpty)
        for _ in 0..<8 { await clear.show(below, windows: [notes]) }
        #expect(clear.layout.plan.count == 1)
        #expect(await clear.session.due == nil)
        // It came and went between two readings, and the last picture of it came with the list without it.
        let engine = FakeEngine(), session = LiveStage.session(ClipReader(), engine, preferences), size = CGSize(width: 480, height: 160)
        await session.receive(LiveStage.frame([], size, windows: [notes]), at: .zero)
        await session.work(at: .milliseconds(400))
        await session.receive(LiveStage.frame(secret, size, windows: [bank, notes]), at: .milliseconds(500))
        await session.receive(LiveStage.frame(secret, size, windows: [notes]), at: .milliseconds(750))
        await session.work(at: .milliseconds(900))
        await session.settleTranslations()
        #expect(await session.snapshot.blocks.isEmpty)
        #expect(await engine.jobs.isEmpty)
        #expect(await session.due != nil, "it has to look again")
    }

    @Test("127. text comes back after a window without any text was over it, and after a picture that couldn't be made")
    func emptyWindow() async {
        let stage = LiveStage(), film = window(1), empty = window(2, app: "empty"), words = [text(1, "Where are you going", y: 60)]
        for round in 0..<3 {
            for _ in 0..<5 { await stage.show(words, windows: [film]) }
            #expect(stage.layout.plan.count == 1, "round \(round)")
            for _ in 0..<5 { await stage.show([], windows: [empty, film]) { _, _ in 60 } }
            #expect(stage.layout.plan.isEmpty, "round \(round)")
        }
        let size = CGSize(width: 480, height: 160), session = LiveStage.session(ClipReader(), FakeEngine(), LanguagePreferences(target: tag("ko")))
        func show(_ texts: [ClipText], _ windows: [AppArea], fails: Bool = false, _ second: Int) async {
            let frame = LiveStage.frame(texts, size, windows: windows)
            await session.receive(LiveFrame(luma: frame.luma, windows: windows) { fails ? nil : frame.image() }, at: .seconds(second))
            await session.work(at: .milliseconds(second * 1000 + 500))
            await session.settleTranslations()
        }
        await show(words, [film], 0)
        // A window comes and goes, and by then the picture is the one that was read already.
        await session.receive(LiveStage.frame([], size, windows: [empty, film]), at: .seconds(2))
        await show(words, [film], fails: true, 3)
        #expect(await session.snapshot.blocks.isEmpty)
        for second in 5..<8 { await show(words, [film], second) }
        #expect(await session.snapshot.blocks.count == 1)
    }

    @Test("128. a plain grey window over a text holds none of its letters")
    func greyWindow() async throws {
        let line = text(1, "Where are you going", y: 60), colors = TextColors(text: PixelColor(red: 0.94, green: 0.94, blue: 0.94), background: PixelColor(red: 0.08, green: 0.08, blue: 0.08))
        let mask = try #require(InkMask(of: line.box, colors: colors, in: plane([line])))
        for shade in UInt8(20)...220 { #expect(mask.verdict(plane(shade: shade)) != .same, "\(shade)") }
        // Half faded it is still the same text.
        #expect(mask.verdict(plane([text(1, line.text, y: 60, strength: 0.7)])) == .same)
        let stage = LiveStage(), film = window(1), grey = window(2, app: "grey")
        for _ in 0..<4 { await stage.show([line], windows: [film]) }
        #expect(stage.layout.plan.count == 1)
        await stage.show([], windows: [grey, film]) { _, _ in 130 }
        await stage.update()
        #expect(stage.layout.plan.isEmpty)
    }

    @Test("124. the middle of a film's subtitles is forgotten also when the next window comes between two of them")
    func newSceneInPause() async throws {
        func alignment(_ next: AppArea) async throws -> TextAlignmentSide {
            let stage = LiveStage(), film = window(1)
            for _ in 0..<4 { await stage.show([text(1, "Where are you going to", x: 100, y: 60)], windows: [film]) }
            for _ in 0..<4 { await stage.show([], windows: [film]) }
            for _ in 0..<6 { await stage.show([text(2, "Notes for tomorrow and the day", x: 60, y: 60)], windows: [next, film]) }
            return try #require(stage.layout.plan.last).alignment
        }
        #expect(try await alignment(window(1)) == .center)
        #expect(try await alignment(window(2, app: "notes")) == .left)
    }

    @Test("130. a line that got a few letters longer is another text")
    func longerLine() async {
        let stage = LiveStage()
        for _ in 0..<4 { await stage.show([text(1, "The captain repaired a bridge", y: 60)]) }
        for _ in 0..<6 { await stage.show([text(2, "The captain repaired a bridge again", y: 60)]) }
        #expect(stage.layout.plan.map(\.fullText) == ["[ko] The captain repaired a bridge again"])
    }

    @Test("121. words that come back with their window are written as they were read first")
    func sameWords() {
        var text = LiveText()
        let plane = plane(), box = CGRect(x: 40, y: 60, width: 190, height: 20)
        _ = text.merge([TextLine(text: "Is Olive with you", box: box)], in: plane.bounds, of: plane)
        let hasLost = text.forget { _, _ in true }
        #expect(hasLost && text.lines.isEmpty)
        _ = text.merge([TextLine(text: "ls Olive with you", box: box)], in: plane.bounds, of: plane)
        #expect(text.lines.map(\.text) == ["Is Olive with you"])
    }

    @Test("39. a capture that shows our own overlay by mistake translates none of it")
    func echo() async throws {
        let stage = LiveStage(isOverlayCaptured: true)
        for round in 0..<3 {
            for _ in 0..<12 { await stage.show([text(round, "Subtitle of round \(["one", "two", "three"][round])", y: 60)]) }
        }
        let sent = await stage.engine.jobs.flatMap(\.segments).map(\.text)
        #expect(sent.first == "Subtitle of round one")
        #expect(!sent.contains { $0.contains("[ko]") || $0.contains("ko") })
        #expect(await stage.session.done.echoes > 0)
        #expect(stage.draws.count == 1)
    }

    /// Lines of one snapshot, each a block, in an area of 300 by 80 points on a display at 2x.
    private func snapshot(_ blocks: [(id: Int, lines: [CGRect])]) -> LiveSnapshot {
        var snapshot = LiveSnapshot(target: tag("ko"))
        snapshot.placement = ImagePlacement(
            display: DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2), origin: CGPoint(x: 200, y: 200))
        snapshot.size = CGSize(width: 600, height: 160)
        snapshot.blocks = blocks.map { id, boxes in
            let lines = boxes.map { TextLine(text: String(repeating: "a", count: Int($0.width / 10)), box: $0) }
            let box = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
            let block = TextBlock(id: id, lines: lines, text: lines.map(\.text).joined(separator: " "), box: box)
            return BlockState(block: block, status: .translated("Translation with some words more", .apple))
        }
        return snapshot
    }

    @Test("45. a subtitle that was centred gets a centred translation; messages of a chat start at their edge")
    func centred() throws {
        func line(_ middle: CGFloat, _ width: CGFloat, y: CGFloat = 60) -> CGRect { CGRect(x: middle - width / 2, y: y, width: width, height: 22) }
        let canvas = CGRect(x: 0, y: 0, width: 1000, height: 800)
        func layout(_ snapshots: [[(id: Int, lines: [CGRect])]]) throws -> PlannedBlock {
            var layout = LiveLayout(measurer: FakeMeasurer())
            for blocks in snapshots { _ = layout.update(snapshot(blocks), canvas: canvas) }
            return try #require(layout.plan.last)
        }
        /// The middle of the translation in the picture's pixels.
        func middle(_ block: PlannedBlock) -> CGFloat { block.frame.midX * 2 - 200 }

        // In the middle of the area, from the first subtitle on. The translation grows to both sides.
        let first = try layout([[(1, [line(300, 160)])]])
        #expect(first.alignment == .center && abs(middle(first) - 300) < 3 && first.frame.width > 85)
        // Something bright right beside it, as in a moving picture, leaves plain room on one side only.
        for plain in [CGRect(x: 214, y: 50, width: 380, height: 42), CGRect(x: 6, y: 50, width: 380, height: 42)] {
            var layout = LiveLayout(measurer: FakeMeasurer()), one = snapshot([(1, [line(300, 160)])])
            let old = one.blocks[0].block
            var words = old.lines[0]
            words.appearance = TextAppearance(strokeWidth: nil, plain: plain)
            one.blocks[0].block = TextBlock(id: old.id, lines: [words], text: old.text, box: old.box)
            _ = layout.update(one, canvas: canvas)
            let block = try #require(layout.plan.first)
            #expect(block.alignment == .center && abs(middle(block) - 300) < 3, "\(middle(block))")
        }
        // Two lines of nearly the same width say little by themselves.
        #expect(try layout([[(1, [line(301, 260, y: 40), line(300, 268, y: 68)])]]).alignment == .center)
        // The area was drawn by hand, so its middle is elsewhere. The subtitle before tells.
        #expect(try layout([[(1, [line(260, 160)])]]).alignment == .left)
        let second = try layout([[(1, [line(260, 160)])], [(2, [line(261, 300)])]])
        #expect(second.alignment == .center && abs(middle(second) - 261) < 3)
        // One edge in common: a chat, also when a message happens to end up in the middle.
        #expect(try layout([[(1, [CGRect(x: 100, y: 10, width: 160, height: 22)])], [(2, [CGRect(x: 100, y: 60, width: 400, height: 22)])]]).alignment == .left)
        // Two people talking, each on a line that starts at the left.
        #expect(try layout([[(1, [CGRect(x: 180, y: 40, width: 240, height: 22), CGRect(x: 180, y: 68, width: 120, height: 22)])]]).alignment == .left)
    }

    @Test("40. words still being written aren't drawn, and work for text that is gone is stopped")
    func slowEngine() async throws {
        let started = Gate(), ended = Gate()
        let engine = FakeEngine { job, output in
            for segment in job.segments {
                output.yield(TranslatedBlock(id: segment.id, text: "half", isFinal: false))
                if segment.text.contains("slow") {
                    await started.open()
                    do { try await Task.sleep(for: .seconds(60)) } catch {
                        await ended.open()
                        throw error
                    }
                }
                output.yield(TranslatedBlock(id: segment.id, text: "whole \(segment.id)"))
            }
        }
        let stage = LiveStage(engine: engine, waitsForEngine: false)
        let slow = text(1, "A slow line", y: 20)
        for _ in 0..<4 { await stage.show([slow]) }
        await started.wait()
        // A counter beside it changes all the time and must not start the slow one over.
        for step in 0..<20 { await stage.show([slow, text(step + 2, "Step \(step) of many", y: 100)]) }
        await stage.update { $0.contains { $0.translation?.hasPrefix("whole") == true } }
        #expect(await engine.jobs.flatMap(\.segments).count { $0.text.contains("slow") } == 1)
        #expect(!stage.draws.contains { $0.fullText == "half" })
        for _ in 0..<4 { await stage.show([]) }
        await ended.wait()
        #expect(await stage.session.snapshot.blocks.isEmpty)
    }

    @Test("41. with nothing changing, nothing is due; after a pause nothing is left")
    func pause() async throws {
        let stage = LiveStage()
        for _ in 0..<4 { await stage.show([text(1, "Something to read", y: 40)]) }
        #expect(await stage.session.due == nil)
        let before = await stage.session.done
        for _ in 0..<100 { await stage.show([text(1, "Something to read", y: 40)]) }
        #expect(await stage.session.done == before)
        await stage.session.forget()
        await stage.update()
        #expect(stage.layout.plan.isEmpty)
        #expect(await stage.session.snapshot.blocks.isEmpty)
        for _ in 0..<4 { await stage.show([text(1, "Something to read", y: 40)]) }
        #expect(stage.layout.plan.count == 1)
        #expect(await stage.engine.jobs.count == 1, "the cache still knows it")
    }

    @Test("92. a live area uses the glossary: for a whole text, inside a sentence, and for a name to keep")
    func glossary() async throws {
        let words = Glossary([
            GlossaryEntry(term: "settings", translation: "환경설정"), GlossaryEntry(term: "invoice", translation: "인보이스"), GlossaryEntry(term: "Lumora", isKept: true),
        ])
        let engine = FakeEngine(usesTerms: true, support: { _, _ in .ready })
        let stage = LiveStage(engine: engine, preferences: LanguagePreferences(target: tag("ko"), glossary: words))
        let shown = [text(1, "Settings", y: 10), text(2, "Open the invoice now", y: 60), text(3, "Lumora", y: 110)]
        for _ in 0..<6 { await stage.show(shown) }
        let blocks = await stage.session.snapshot.blocks
        #expect(blocks.map(\.status) == [.translated("환경설정", .glossary), .translated("[ko] Open the invoice now", .apple), .original])
        let sent = await engine.jobs.flatMap(\.segments)
        #expect(sent.map(\.text) == ["Open the invoice now"])
        #expect(sent.first?.terms == [GlossaryTerm(term: "invoice", translation: "인보이스")])
        #expect(stage.draws.count == 2, "each is drawn once")
    }

    @Test("92. an entry that changes counts at once, also for what was translated before")
    func changedGlossary() async throws {
        let engine = FakeEngine(usesTerms: true, support: { _, _ in .ready }) { job, output in
            for segment in job.segments { output.yield(TranslatedBlock(id: segment.id, text: "ko: \(segment.terms.map(\.translation))")) }
        }
        let stage = LiveStage(engine: engine), shown = [text(1, "Settings", y: 10), text(2, "Open the invoice now", y: 60)]
        func use(_ entries: [GlossaryEntry]) async -> [String?] {
            await stage.session.use(LanguagePreferences(target: tag("ko"), glossary: Glossary(entries)))
            for _ in 0..<6 { await stage.show(shown) }
            return await stage.session.snapshot.blocks.map(\.translation)
        }
        #expect(await use([]) == ["ko: []", "ko: []"])
        #expect(await use([GlossaryEntry(term: "invoice", translation: "인보이스")]) == ["ko: []", "ko: [\"인보이스\"]"])
        #expect(await use([GlossaryEntry(term: "invoice", translation: "송장"), GlossaryEntry(term: "settings", translation: "설정")]) == ["설정", "ko: [\"송장\"]"])
        #expect(await use([]) == ["ko: []", "ko: []"])
    }

    @Test("93. nothing but a one-shot translation is given to the history")
    func neverInHistory() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        var users: Set<String> = []
        for file in try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap({ $0 as? URL })
        where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8)
            if code.contains("HistoryEntry(") || code.contains("history.record") { users.insert(file.lastPathComponent) }
        }
        #expect(users == ["TranslationController.swift"])
        // The self-test has settings of its own. With the user's file, those would decide what is too old in it.
        let test = try String(contentsOf: sources.appendingPathComponent("OverglossApp/LiveSelfTest.swift"), encoding: .utf8)
        #expect(test.contains("historyFolder:"))
    }

    @Test("a missing download is reported, and what failed is tried again afterwards")
    func missingDownload() async throws {
        let isThere = Switch()
        let engine = FakeEngine(support: { _, _ in isThere.isOn ? .ready : .needsDownload })
        let stage = LiveStage(engine: engine)
        for _ in 0..<4 { await stage.show([text(1, "Something to read", y: 40)]) }
        #expect(await stage.session.snapshot.problem == .pairNotDownloaded(from: .english, to: tag("ko")))
        #expect(await engine.jobs.isEmpty)
        isThere.isOn = true
        await stage.session.retry()
        await stage.session.settleTranslations()
        await stage.update()
        #expect(stage.layout.plan.count == 1)
        #expect(await stage.session.snapshot.problem == nil)
    }

    @Test("another engine gets a try at what the first one couldn't do")
    func otherEngine() async {
        let stage = LiveStage(engine: FakeEngine(support: .unsupported))
        for _ in 0..<4 { await stage.show([text(1, "Something to read", y: 40)]) }
        #expect(await stage.session.snapshot.problem == .unsupportedPair(from: .english, to: tag("ko")))
        await stage.session.use(EngineRouter(order: [FakeEngine(id: .hyMT3)]))
        await stage.session.settleTranslations()
        await stage.update()
        #expect(stage.layout.plan.count == 1)
        #expect(await stage.session.snapshot.problem == nil)
    }

    @Test("33. a number that changed by one digit is shown, whatever else is misread, over a still and a moving picture", arguments: [false, true])
    func counting(isMoving: Bool) async {
        let stage = LiveStage(reader: ClipReader(.many, seed: 8))
        var numbers = SeededNumbers(seed: 9), price = 1289, wrong: [String] = []
        for _ in 0..<60 {
            price += [1, -1, 10, 100, 1000].randomElement(using: &numbers) ?? 1
            for _ in 0..<12 {
                await stage.show([text(price, "The price is \(price) dollars now", y: 60)]) { _, _ in
                    isMoving ? UInt8.random(in: 10...100, using: &numbers) : 20
                }
            }
            let shown = stage.layout.plan.flatMap { TextLikeness.numbers(in: $0.fullText) }
            // The reader may have missed the whole line. Then nothing is shown, but never an old number.
            if !shown.allSatisfy({ $0 == String(price) }) { wrong.append("\(price): \(shown)") }
        }
        #expect(wrong.isEmpty, "\(wrong)")
        #expect(stage.draws.count > 50)
    }

    /// Letters wide enough for the finder of lines.
    private func bengaliText(_ id: Int, y: CGFloat) -> ClipText {
        ClipText(id: id, text: "নতুন ফাইল খুলুন", box: CGRect(x: 40, y: y, width: 154, height: 22))
    }

    /// Vision for somebody who also reads Bengali: it sees nothing there. The other reader misreads now and then.
    private func bengali(
        _ state: LineReaderState, line: String = "নতুন ফাইল খুলুন"
    ) -> (stage: LiveStage, reader: FakeLineReader) {
        let reader = FakeLineReader(["bn": state]) { image, _ in
            let isOdd = image.pixels.reduce(0) { $0 &+ Int($1) } % 2 == 1
            return (isOdd ? String(line.dropLast()) : line).split(separator: " ").enumerated()
                .map { ReadWord(String($1), confidence: 92, left: $0 * 50, right: $0 * 50 + 45) }
        }
        let stage = LiveStage(
            preferences: LanguagePreferences(target: tag("ko"), reads: [tag("en"), tag("bn")]),
            recognizer: OCRRouter(first: LatinOnly(), reader: reader))
        return (stage, reader)
    }

    @Test("44. a line only the other reader can read is translated and drawn once, and read again only when it changes")
    func otherScripts() async {
        let (stage, reader) = bengali(.ready)
        let lines = [bengaliText(1, y: 40), text(2, "Something to read", y: 100)]
        // The light behind them never stands still.
        for frame in 0..<40 { await stage.show(lines) { _, _ in UInt8(15 + frame * 7 % 30) } }
        #expect(stage.layout.plan.count == 2)
        #expect(stage.draws.count == 2, "\(stage.draws.map(\.fullText))")
        for _ in 0..<8 { await stage.show(lines) }
        let calls = await reader.calls.count, readings = await stage.session.done.readings
        #expect(calls > 0)
        for _ in 0..<40 { await stage.show(lines) }
        #expect(await reader.calls.count == calls)
        #expect(await stage.session.done.readings == readings)
        #expect(await stage.session.due == nil)
        #expect(stage.draws.count == 2)
    }

    @Test("44. lines nobody can read don't stop the others; missing data is mentioned when there is nothing else")
    func unreadable() async {
        let (stage, _) = bengali(.missing(bytes: 11_000_000))
        let unread = (1...3).map { bengaliText($0, y: CGFloat($0) * 36 - 20) }
        for _ in 0..<6 { await stage.show(unread) }
        #expect(await stage.session.snapshot.problem == .readingDataMissing(tag("bn"), bytes: 11_000_000))
        #expect(await stage.session.due == nil, "nothing changes, so nothing is read again")
        for _ in 0..<6 { await stage.show(unread + [text(4, "Something to read", y: 124)]) }
        #expect(stage.layout.plan.count == 1)
        #expect(await stage.session.snapshot.problem == nil)

        // Without the language ticked this can be anything, also a pattern in a video.
        let (other, _) = bengali(.unsupported)
        for _ in 0..<6 { await other.show(unread) }
        #expect(await other.session.snapshot.problem == nil)
        #expect(await other.session.due == nil)
    }

    @Test("follows a stream of frames by the real clock, and forgets everything when it ends")
    func byTheClock() async throws {
        var rules = LiveSettler.Rules()
        rules.quiet = .milliseconds(20)
        let engine = FakeEngine()
        let session = LiveStage.session(ClipReader(), engine, LanguagePreferences(target: tag("ko")), rules: rules)
        let (frames, input) = AsyncThrowingStream.makeStream(of: LiveFrame.self)
        let running = Task { try await session.run(frames) }
        input.yield(LiveStage.frame([text(1, "Something to read", y: 40)], CGSize(width: 480, height: 160)))
        for await snapshot in session.snapshots where snapshot.blocks.first?.translation != nil { break }
        input.finish()
        try await running.value
        #expect(await session.snapshot.blocks.isEmpty)
    }
}

private final class Switch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isOn: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// Waits before its first answer until the test lets it go on.
private actor SlowReader: TextRecognizing {
    private var isReading = false, isFree = false

    func waitUntilReading() async { while !isReading { try? await Task.sleep(for: .milliseconds(1)) } }
    func goOn() { isFree = true }
    private func arrived() async {
        isReading = true
        while !isFree { try? await Task.sleep(for: .milliseconds(1)) }
    }

    nonisolated func supportedLanguages() async -> [LanguageTag] { await ClipReader().supportedLanguages() }
    nonisolated func recognize(_ image: CapturedImage, hint: [LanguageTag]) -> AsyncThrowingStream<RecognitionBatch, any Error> {
        AsyncThrowingStream { output in
            Task {
                await arrived()
                for try await batch in ClipReader().recognize(image, hint: hint) { output.yield(batch) }
                output.finish()
            }
        }
    }
}

/// A reader that sees nothing in other scripts.
private struct LatinOnly: TextRecognizing {
    private let reader = ClipReader()
    func supportedLanguages() async -> [LanguageTag] { await reader.supportedLanguages() }
    func recognize(_ image: CapturedImage, hint: [LanguageTag]) -> AsyncThrowingStream<RecognitionBatch, any Error> {
        AsyncThrowingStream { output in
            let task = Task {
                for try await batch in reader.recognize(image, hint: hint) {
                    output.yield(RecognitionBatch(added: batch.added.filter { $0.text.allSatisfy(\.isASCII) }))
                }
                output.finish()
            }
            output.onTermination = { _ in task.cancel() }
        }
    }
}

/// A session, its layout and a clock that a test moves: four frames a second.
final class LiveStage {
    let session: LiveSession
    let engine: FakeEngine
    let reader: ClipReader
    private(set) var layout = LiveLayout(measurer: FakeMeasurer())
    private(set) var now = Duration.zero
    private(set) var draws: [PlannedBlock] = []
    private(set) var moves: [PlannedBlock] = []
    /// What the newest frame shows.
    private(set) var texts: [ClipText] = []
    /// Called for everything that changes on the screen.
    var onChange: (LiveLayout.Change) -> Void = { _ in }
    private let size: CGSize
    private let isOverlayCaptured: Bool
    private let waitsForEngine: Bool

    init(
        size: CGSize = CGSize(width: 480, height: 160), reader: ClipReader = ClipReader(), engine: FakeEngine = FakeEngine(),
        preferences: LanguagePreferences = LanguagePreferences(target: LanguageTag(bcp47: "ko")),
        isOverlayCaptured: Bool = false, waitsForEngine: Bool = true, recognizer: (any TextRecognizing)? = nil
    ) {
        self.size = size
        self.reader = reader
        self.engine = engine
        self.isOverlayCaptured = isOverlayCaptured
        self.waitsForEngine = waitsForEngine
        session = Self.session(recognizer ?? reader, engine, preferences)
    }

    static func session(
        _ reader: any TextRecognizing, _ engine: FakeEngine, _ preferences: LanguagePreferences, rules: LiveSettler.Rules = .init()
    ) -> LiveSession {
        LiveSession(
            recognizer: reader, grouper: BlockGrouper(),
            resolver: LanguageResolver(detector: FakeDetector(answers: [("e", "en", 0.95), ("i", "en", 0.95), ("o", "en", 0.95)])),
            router: EngineRouter(order: [engine]), cache: TranslationCache(), preferences: preferences, rules: rules)
    }

    static func frame(
        _ texts: [ClipText], _ size: CGSize, windows: [AppArea] = [], shade: (Int, Int) -> UInt8 = { _, _ in 20 }
    ) -> LiveFrame {
        let pixels = ClipPixels(size: size, texts: texts, background: shade)
        let placement = ImagePlacement(display: DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2))
        return LiveFrame(luma: pixels.plane, windows: windows) { CapturedImage(source: pixels, placement: placement, windows: windows) }
    }

    /// One frame, a quarter of a second after the one before.
    func show(
        _ texts: [ClipText], size: CGSize? = nil, windows: [AppArea] = [], shade: (Int, Int) -> UInt8 = { _, _ in 20 }
    ) async {
        let next = now + .milliseconds(250)
        // What is due before this frame comes first.
        while let due = await session.due, due < next {
            await session.work(at: max(due, now))
            if waitsForEngine { await session.settleTranslations() }
            now = max(due, now)
            await update()
        }
        now = next
        var texts = texts
        self.texts = texts
        if isOverlayCaptured {
            let covers = layout.plan.map { block in
                let box = CGRect(x: block.frame.minX * 2, y: block.frame.minY * 2, width: block.frame.width * 2, height: block.frame.height * 2)
                return ClipText(id: -block.id, text: block.fullText, box: box)
            }
            texts = texts.filter { text in !covers.contains { $0.box.intersection(text.box).width > text.box.width * 0.5 } } + covers
        }
        await session.receive(Self.frame(texts, size ?? self.size, windows: windows, shade: shade), at: now)
    }

    func update() async {
        for change in layout.update(await session.snapshot, canvas: CGRect(x: 0, y: 0, width: 1000, height: 800)) {
            onChange(change)
            switch change {
            case .draw(let block): draws.append(block)
            case .move(let block): moves.append(block)
            case .remove: break
            }
        }
    }

    /// Waits, in real time, until the engine is as far as `isDone` wants.
    func update(until isDone: ([BlockState]) -> Bool) async {
        for _ in 0..<500 {
            if isDone(await session.snapshot.blocks) { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        await update()
    }
}
