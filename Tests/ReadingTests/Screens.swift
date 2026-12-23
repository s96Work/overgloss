import Foundation
import OverglossCore

/// Screens drawn by tools/reading/draw_screens.py: a picture, and the place and text of every line on it.
struct DrawnScreen {
    struct Line {
        let box: CGRect
        let kind: String
        let text: String
    }

    let language: String
    /// Such as "2x-dark".
    let look: String
    let image: GrayImage
    let lines: [Line]
    /// What Vision needs. Only on the Mac.
    var pixels: (any PixelSource)?
    /// What Vision answered when the Mac saved this screen.
    var vision: [TextLine] = []

    init(language: String, look: String, image: GrayImage, lines: [Line], pixels: (any PixelSource)? = nil) {
        self.language = language
        self.look = look
        self.image = image
        self.lines = lines
        self.pixels = pixels
    }

    /// Nothing without OVERGLOSS_SCREENS, the folder the script wrote to.
    static let folder = ProcessInfo.processInfo.environment["OVERGLOSS_SCREENS"].map { URL(fileURLWithPath: $0) }

    #if os(macOS)
    /// In a debug build this would take half an hour, so it has to be asked for.
    static let canDraw = ProcessInfo.processInfo.environment["OVERGLOSS_MEASURE"] != nil
    private static let drawn = MacScreens.all(round: ProcessInfo.processInfo.environment["OVERGLOSS_ROUND"].flatMap(Int.init) ?? 0)
    #else
    static var canDraw: Bool { folder != nil }
    #endif

    static func all() throws -> [DrawnScreen] {
        #if os(macOS)
        if folder == nil { return drawn }
        #endif
        guard let folder else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "pgm" }.sorted { $0.path < $1.path }.map(DrawnScreen.init)
    }

    private init(_ file: URL) throws {
        let name = file.deletingPathExtension().lastPathComponent
        language = String(name.prefix { $0 != "-" })
        look = String(name.dropFirst(language.count + 1))
        let data = try Data(contentsOf: file)
        // "P5", width, height, 255, each followed by one white-space character.
        var numbers: [Int] = [], position = 2
        while numbers.count < 3 {
            position += 1
            var value = 0
            while case let digit = Int(data[position]) - 48, (0...9).contains(digit) {
                value = value * 10 + digit
                position += 1
            }
            numbers.append(value)
        }
        image = GrayImage(width: numbers[0], height: numbers[1], pixels: Array(data[(position + 1)...]))
        lines = try String(contentsOf: file.deletingPathExtension().appendingPathExtension("tsv"), encoding: .utf8)
            .split(separator: "\n").map { row in
                let cells = row.split(separator: "\t").map(String.init)
                let n = cells[0..<4].map { Double($0) ?? 0 }
                return Line(box: CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1]), kind: cells[4], text: cells[5])
            }
        let answers = try? String(contentsOf: file.deletingPathExtension().appendingPathExtension("vision"), encoding: .utf8)
        vision = (answers ?? "").split(separator: "\n").map { row in
            let cells = row.split(separator: "\t").map(String.init)
            let n = cells[0..<5].map { Double($0) ?? 0 }
            return TextLine(
                text: cells[5], box: CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1]), confidence: Float(n[4]))
        }
    }

    /// Saves it for reading it again elsewhere.
    func save(to folder: URL, vision: [TextLine]) throws {
        func row(_ box: CGRect, _ rest: String...) -> String {
            ([box.minX, box.minY, box.maxX, box.maxY].map { String(format: "%.1f", $0) } + rest).joined(separator: "\t")
        }
        let file = folder.appendingPathComponent("\(language)-\(look)")
        try (Data("P5\n\(image.width) \(image.height)\n255\n".utf8) + Data(image.pixels)).write(to: file.appendingPathExtension("pgm"))
        try lines.map { row($0.box, $0.kind, $0.text) }.joined(separator: "\n")
            .write(to: file.appendingPathExtension("tsv"), atomically: true, encoding: .utf8)
        try vision.map { row($0.box, "\($0.confidence)", $0.text) }.joined(separator: "\n")
            .write(to: file.appendingPathExtension("vision"), atomically: true, encoding: .utf8)
    }
}

/// How well found boxes fit the lines that were drawn.
struct FindingScore {
    var expected = 0, found = 0, wrong = 0
    /// Lines that weren't found, or not whole, or together with something else.
    var missed: [String] = []
    /// Boxes where there is no text.
    var strays: [CGRect] = []

    mutating func add(_ boxes: [CGRect], for lines: [DrawnScreen.Line]) -> [CGRect?] {
        expected += lines.count
        var matches: [CGRect?] = []
        for line in lines {
            let match = boxes.first { box in
                let part = box.intersection(line.box)
                guard !part.isNull else { return false }
                return part.width >= line.box.width * 0.9 && part.height >= line.box.height * 0.7
                    && box.width <= line.box.width + line.box.height * 1.2 && box.height <= line.box.height * 1.6
            }
            matches.append(match)
            if match != nil { found += 1 } else { missed.append(line.text) }
        }
        let extra = boxes.filter { box in !lines.contains { $0.box.insetBy(dx: -2, dy: -2).intersects(box) } }
        wrong += extra.count
        strays += extra
        return matches
    }

    var share: Double { Double(found) / Double(max(1, expected)) }
}
