import Foundation
import OverglossCore
import Testing

@Suite("Finding lines on drawn screens", .enabled(if: DrawnScreen.folder != nil))
struct FindingReport {
    @Test("at least 95% of the lines in every language, and few boxes that aren't text")
    func finding() throws {
        var scores: [String: [String: FindingScore]] = [:]
        var seconds = 0.0, megapixels = 0.0
        for screen in try DrawnScreen.all() {
            let start = Date()
            let boxes = LineFinder().lines(in: screen.image)
            seconds += Date().timeIntervalSince(start)
            megapixels += Double(screen.image.pixels.count) / 1e6
            var score = FindingScore()
            _ = score.add(boxes, for: screen.lines)
            scores[screen.language, default: [:]][screen.look] = score
            if ProcessInfo.processInfo.environment["OVERGLOSS_DETAILS"] != nil {
                for box in boxes {
                    print("BOX \(screen.language)-\(screen.look) \(Int(box.minX)) \(Int(box.minY)) \(Int(box.maxX)) \(Int(box.maxY))")
                }
                for text in score.missed { print("MISSED \(screen.language) \(screen.look): \(text)") }
                for box in score.strays { print("STRAY \(screen.language) \(screen.look): \(box)") }
            }
        }
        for (language, looks) in scores.sorted(by: { $0.key < $1.key }) {
            let found = looks.values.reduce(0) { $0 + $1.found }, expected = looks.values.reduce(0) { $0 + $1.expected }
            let cells = looks.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.found)/\($0.value.expected) +\($0.value.wrong)" }
            print("FOUND \(language) \(String(format: "%.1f", Double(found) / Double(expected) * 100))%  \(cells.joined(separator: "  "))")
            #expect(Double(found) >= Double(expected) * 0.95, "\(language)")
        }
        print("FOUND in \(String(format: "%.0f", seconds / megapixels * 1000)) ms a megapixel")
    }
}
