import Foundation
import Testing

#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import OverglossCore
import OverglossTestSupport

/// Ten minutes of subtitles and chat in a few seconds, with a clock of our own and a reader that makes far
/// more mistakes than a real one. This is what phase 5 has to pass.
@Suite("Live mode, ten minutes")
struct LiveClipTests {
    /// What stands on the picture, and from when to when.
    private struct Shown {
        let text: ClipText
        let start: Double
        let end: Double
        var fade = 0.0

        func at(_ time: Double) -> ClipText? {
            guard time >= start, time < end else { return nil }
            var text = text
            if fade > 0 { text.strength = min(1, (time - start) / fade, (end - time) / fade) }
            return text.strength > 0 ? text : nil
        }
    }

    private struct Clip {
        let size: CGSize
        var shown: [Shown] = []
        /// How bright the tiles behind are allowed to get. Nil where the picture stands still.
        var movement: (Double) -> ClosedRange<Int>? = { _ in nil }

        func texts(_ time: Double) -> [ClipText] { shown.compactMap { $0.at(time) } }
    }

    private static let length = 600.0

    /// Sentences that are all different.
    private static func sentences(_ seed: UInt64) -> () -> String {
        var numbers = SeededNumbers(seed: seed), used: Set<String> = []
        let first = ["My brother", "The teacher", "Your neighbour", "Nobody here", "The captain", "Her sister", "That stranger", "The driver"]
        let second = ["forgot", "carried", "painted", "wanted", "described", "followed", "remembered", "repaired", "borrowed", "noticed"]
        let third = ["the old bridge", "a yellow umbrella", "our secret garden", "the broken radio", "another letter", "the last ticket", "some warm bread", "a quiet village"]
        let fourth = ["", " yesterday", " before sunrise", " again.", " without a word.", ", I think.", "!", " for me?"]
        return {
            while true {
                let next = [first, second, third].map { $0.randomElement(using: &numbers) ?? "" }.joined(separator: " ")
                    + (fourth.randomElement(using: &numbers) ?? "")
                if used.insert(next).inserted { return next }
            }
        }
    }

    /// Subtitles of one or two lines that fade in and out, with and without a pause between them. The picture
    /// behind them is black, then moves, then moves and is bright in places.
    private static var subtitles: Clip {
        var numbers = SeededNumbers(seed: 11), clip = Clip(size: CGSize(width: 560, height: 96)), time = 1.0, id = 0
        let sentence = sentences(12)
        while time < length - 6 {
            let end = time + Double.random(in: 2...5.5, using: &numbers), fade = Bool.random(using: &numbers) ? 0.4 : 0
            let lines = Int.random(in: 0..<3, using: &numbers) == 0 ? [sentence(), sentence()] : [sentence()]
            for (index, line) in lines.enumerated() {
                let box = CGRect(x: 280 - CGFloat(line.count) * 5, y: lines.count == 2 ? 18 + CGFloat(index) * 28 : 46, width: CGFloat(line.count) * 10, height: 22)
                clip.shown.append(Shown(text: ClipText(id: id, text: line, box: box), start: time, end: end, fade: fade))
                id += 1
            }
            time = end + (Bool.random(using: &numbers) ? 0 : Double.random(in: 0.3...2, using: &numbers))
        }
        clip.movement = { $0 < 200 ? nil : $0 < 400 ? 10...90 : 10...170 }
        return clip
    }

    /// Messages that push the others up in small steps, with the time beside some of them, and a counter on top.
    /// With 36 pixels from one to the next they are so close that some look like one paragraph.
    private static func chat(step: CGFloat) -> Clip {
        var numbers = SeededNumbers(seed: 21), clip = Clip(size: CGSize(width: 672, height: 232))
        let sentence = sentences(22), bottom: CGFloat = 196
        var arrivals: [(time: Double, text: String)] = [], time = 1.0
        while time < length - 4 {
            arrivals.append((time, sentence() + (Int.random(in: 0..<3, using: &numbers) == 0 ? " at \(Int.random(in: 1...12, using: &numbers)):\(Int.random(in: 10...59, using: &numbers))" : "")))
            time += Double.random(in: 2.5...9, using: &numbers)
        }
        for (index, arrival) in arrivals.enumerated() {
            // Each later message moves this one up by a row, in three steps.
            var y = bottom, since = arrival.time
            func stay(until end: Double) {
                let box = CGRect(x: 24, y: y, width: CGFloat(arrival.text.count) * 10, height: 22)
                if y > 60 { clip.shown.append(Shown(text: ClipText(id: index, text: arrival.text, box: box), start: since, end: end)) }
                since = end
            }
            for later in arrivals[(index + 1)...].prefix(6) {
                for part in 1...3 {
                    stay(until: later.time + Double(part - 1) * 0.12)
                    y -= step / 3
                }
                y = y.rounded()
            }
            stay(until: length)
        }
        for minute in 0..<20 {
            let text = "Viewers online now \(1200 + minute * 7)"
            let box = CGRect(x: 300, y: 6, width: CGFloat(text.count) * 10, height: 22)
            clip.shown.append(Shown(text: ClipText(id: 10_000 + minute, text: text, box: box), start: Double(minute) * 30, end: Double(minute) * 30 + 30))
        }
        return clip
    }

    @Test("42. ten minutes: nothing is drawn twice while its text is the same, and nothing of ours is translated",
        arguments: ["subtitles", "chat", "close chat"], ["many mistakes", "some, 1", "some, 2"])
    func tenMinutes(name: String, reading: String) async throws {
        let clip = name == "subtitles" ? Self.subtitles : Self.chat(step: name == "chat" ? 40 : 36)
        let isHarsh = reading == "many mistakes"
        let reader = isHarsh ? ClipReader(.many, seed: 5) : ClipReader(.some, seed: UInt64(reading.dropFirst(6)) ?? 0)
        let stage = LiveStage(size: clip.size, reader: reader, isOverlayCaptured: false)
        var draws: [Int: [(time: Double, text: String, with: [Int])]] = [:], nonsense: [String] = [], drawn: Set<Int> = [], gaveWay: [String] = [], waits: [Double] = [], time = 0.0
        stage.onChange = { change in
            guard case .draw(let block) = change else { return }
            // The one exception, see docs/05: a translation that had grown over a free place gives way to text
            // that appears there. Its words stay, so the same block is laid out again.
            guard drawn.insert(block.id).inserted else {
                gaveWay.append("\(time) s \(block.fullText)")
                return
            }
            let frame = CGRect(x: block.frame.minX * 2, y: block.frame.minY * 2, width: block.frame.width * 2, height: block.frame.height * 2)
            let under = stage.texts.filter { text in
                let shared = text.box.intersection(frame)
                return text.strength > 0.45 && !shared.isNull && shared.width > 10 && shared.height > text.box.height * 0.4
            }
            if under.isEmpty { nonsense.append(block.fullText) }
            for text in under {
                draws[text.id, default: []].append((time, block.fullText, under.map(\.id)))
                if draws[text.id]?.count == 1 { waits.append(time - (clip.shown.first { $0.text.id == text.id }?.start ?? 0)) }
            }
        }
        var numbers = SeededNumbers(seed: 6)
        while time < Self.length {
            let range = clip.movement(time)
            await stage.show(clip.texts(time)) { _, _ in range.map { UInt8(Int.random(in: $0, using: &numbers)) } ?? 20 }
            time += 0.25
        }

        let done = await stage.session.done
        let ids = Set(clip.shown.map(\.text.id)), missing = ids.subtracting(draws.keys)
        waits.sort()
        print("CLIP \(name), \(reading): \(ids.count) texts, \(draws.values.reduce(0) { $0 + $1.count }) drawn, \(missing.count) never, \(gaveWay.count) gave way, "
            + "\(stage.moves.count) moves, \(reader.counts.wrong) of \(reader.counts.read) lines misread, \(done), "
            + "wait \(waits[waits.count / 2]) s, longest \(waits.last ?? 0) s")
        // A line can be read in two pieces, each drawn once, at the same moment. And when the reader misses one
        // line of two at first, the sentence is another one once that line is found. That has to stay rare.
        let again = draws.values.filter { $0.contains { [first = $0[0]] in $0.time != first.time } }.sorted { $0[0].time < $1[0].time }
        func isLonger(_ draws: [(time: Double, text: String, with: [Int])]) -> Bool {
            draws[0].with != draws[1].with || draws[1].text.hasPrefix(draws[0].text + " ")
        }
        let (longer, twice) = (again.filter(isLonger), again.filter { !isLonger($0) })
        #expect(twice.isEmpty, "\(twice.count): \(twice.prefix(5))")
        #expect(longer.count <= ids.count / 50, "\(longer.count): \(longer.prefix(5))")
        // The harsh reader overlooks whole messages, and a translation grows over them until they are found.
        #expect(gaveWay.count <= ids.count / (isHarsh && name == "close chat" ? 40 : 100), "\(gaveWay)")
        #expect(nonsense.isEmpty, "\(nonsense.prefix(5))")
        #expect(missing.count <= ids.count / 50)
        #expect(reader.counts.wrong > (isHarsh ? 50 : 20))
        #expect(done.echoes == 0)
        let sent = await stage.engine.jobs.flatMap(\.segments).map(\.text)
        #expect(!sent.contains { $0.contains("[ko]") })
    }
}
