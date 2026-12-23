import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore

/// Repeatable random numbers.
public struct SeededNumbers: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// One line of text at one moment of a made-up clip.
public struct ClipText: Sendable, Equatable {
    /// Another number for every new text, also when it says the same as an old one.
    public let id: Int
    public let text: String
    public let box: CGRect
    /// From 0, invisible, to 1.
    public var strength: Double

    public init(id: Int, text: String, box: CGRect, strength: Double = 1) {
        self.id = id
        self.text = text
        self.box = box
        self.strength = strength
    }
}

/// A frame drawn from its texts. Letters are patterns of their own: enough to see whether two are the same.
public struct ClipPixels: PixelSource {
    public let texts: [ClipText]
    /// Where this piece begins in the whole frame.
    public let origin: CGPoint
    public let plane: LumaPlane
    private let area: CGRect

    /// `background` gives the brightness at a tile of 8 by 8 pixels.
    public init(size: CGSize, texts: [ClipText], ink: UInt8 = 240, background: (Int, Int) -> UInt8) {
        let width = Int(size.width), height = Int(size.height), tiles = width / 8 + 1
        var bytes = [UInt8](repeating: 0, count: width * height)
        let shades = (0..<(tiles * (height / 8 + 1))).map { background($0 % tiles, $0 / tiles) }
        bytes.withUnsafeMutableBufferPointer { bytes in
            for y in 0..<height {
                for tile in 0..<tiles {
                    let left = min(width, tile * 8), count = min(8, width - left)
                    if count > 0 { memset(&bytes[y * width + left], Int32(shades[y / 8 * tiles + tile]), count) }
                }
            }
            for item in texts where item.strength > 0 {
                let letters = Array(item.text), step = item.box.width / CGFloat(max(1, letters.count))
                for (index, letter) in letters.enumerated() where !letter.isWhitespace {
                    let pattern = Self.pattern(letter)
                    let left = item.box.minX + CGFloat(index) * step
                    for y in 0..<height where y >= Int(item.box.minY) && y < Int(item.box.maxY) {
                        let row = Int((CGFloat(y) - item.box.minY) / item.box.height * 7)
                        for x in Int(left)..<Int(left + step * 0.8) where x >= 0 && x < width {
                            let column = Int((CGFloat(x) - left) / (step * 0.8) * 4)
                            if pattern >> UInt64(min(6, row) * 4 + min(3, column)) & 1 == 1 {
                                let old = Double(bytes[y * width + x])
                                bytes[y * width + x] = UInt8(old + (Double(ink) - old) * item.strength)
                            }
                        }
                    }
                }
            }
        }
        plane = LumaPlane(width: width, height: height, bytes: bytes)
        self.texts = texts
        origin = .zero
        area = CGRect(origin: .zero, size: size)
    }

    private init(_ whole: ClipPixels, _ area: CGRect) {
        texts = whole.texts
        plane = whole.plane
        origin = area.origin
        self.area = area
    }

    private static func pattern(_ letter: Character) -> UInt64 {
        var numbers = SeededNumbers(seed: letter.unicodeScalars.reduce(0) { $0 &* 31 &+ UInt64($1.value) })
        return numbers.next() | 0x8_0001
    }

    public var size: CGSize { area.size }

    public func cropped(to rect: CGRect) -> (any PixelSource)? {
        let part = rect.offsetBy(dx: area.minX, dy: area.minY).intersection(area)
        return part.isNull || part.isEmpty ? nil : ClipPixels(self, part)
    }

    public func patch(in rect: CGRect, maxSide: Int) -> PixelPatch? {
        let part = rect.offsetBy(dx: area.minX, dy: area.minY).intersection(area).integral
        guard !part.isNull, part.width >= 1, part.height >= 1 else { return nil }
        let shrink = max(1, max(part.width, part.height) / CGFloat(maxSide))
        let width = max(1, Int(part.width / shrink)), height = max(1, Int(part.height / shrink))
        var colors: [PixelColor] = []
        colors.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                let column = min(plane.width - 1, Int(part.minX + CGFloat(x) * shrink))
                let row = min(plane.height - 1, Int(part.minY + CGFloat(y) * shrink))
                let value = Double(plane.bytes[row * plane.width + column]) / 255
                colors.append(PixelColor(red: value, green: value, blue: value))
            }
        }
        return PixelPatch(width: width, height: height, colors: colors)
    }
}

/// Reads a `ClipPixels`, and makes the mistakes a real reader makes.
public final class ClipReader: TextRecognizing, @unchecked Sendable {
    public struct Mistakes: Sendable {
        /// Each a share of the lines read.
        public var lookAlike = 0.0
        public var wrongLetter = 0.0
        public var missedLine = 0.0
        public var splitLine = 0.0
        public var lostMark = 0.0
        /// In pixels.
        public var boxError = 0
        public init() {}

        /// Far more than Vision makes.
        public static var many: Mistakes {
            var mistakes = Mistakes()
            mistakes.lookAlike = 0.12
            mistakes.wrongLetter = 0.06
            mistakes.missedLine = 0.04
            mistakes.splitLine = 0.03
            mistakes.lostMark = 0.08
            mistakes.boxError = 2
            return mistakes
        }

        /// Still more than Vision makes with clear subtitles: about one line in twelve is misread.
        public static var some: Mistakes {
            var mistakes = Mistakes()
            mistakes.lookAlike = 0.04
            mistakes.wrongLetter = 0.02
            mistakes.missedLine = 0.01
            mistakes.splitLine = 0.005
            mistakes.lostMark = 0.03
            mistakes.boxError = 2
            return mistakes
        }
    }

    private let mistakes: Mistakes
    private let lock = NSLock()
    private var numbers: SeededNumbers
    private var made = 0
    private var read = 0

    public init(_ mistakes: Mistakes = Mistakes(), seed: UInt64 = 1) {
        self.mistakes = mistakes
        numbers = SeededNumbers(seed: seed)
    }

    /// Lines read, and how many of them wrongly.
    public var counts: (read: Int, wrong: Int) { lock.withLock { (read, made) } }

    public func supportedLanguages() async -> [LanguageTag] { [.english, .korean] }

    public func recognize(_ image: CapturedImage, hint: [LanguageTag]) -> AsyncThrowingStream<RecognitionBatch, any Error> {
        AsyncThrowingStream { output in
            if let pixels = image.source as? ClipPixels { output.yield(RecognitionBatch(added: lines(pixels))) }
            output.finish()
        }
    }

    private func lines(_ pixels: ClipPixels) -> [TextLine] {
        lock.withLock {
            let seen = CGRect(origin: pixels.origin, size: pixels.size)
            return pixels.texts.filter { $0.strength > 0.45 }.flatMap { item -> [TextLine] in
                let part = item.box.intersection(seen)
                guard !part.isNull, part.width > item.box.width * 0.5, part.height > item.box.height * 0.4 else { return [] }
                read += 1
                func happens(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &numbers) < share }
                if happens(mistakes.missedLine) {
                    made += 1
                    return []
                }
                var letters = Array(item.text)
                if part.height < item.box.height * 0.9 { letters.shuffle(using: &numbers) }  // Half a line is nonsense.
                let places = letters.indices.filter { letters[$0].isLetter }
                if happens(mistakes.lookAlike), let place = places.filter({ Self.twins[letters[$0]] != nil }).randomElement(using: &numbers) {
                    letters[place] = Self.twins[letters[place]] ?? letters[place]
                    made += 1
                }
                if happens(mistakes.wrongLetter), let place = places.randomElement(using: &numbers) {
                    let others = letters[place].isASCII ? "abdefghkmnprtuxyz" : "가너도려무비쇼재카퇴푸혀"
                    letters[place] = others.filter { $0 != letters[place] }.randomElement(using: &numbers) ?? "x"
                    made += 1
                }
                if happens(mistakes.lostMark), let place = letters.lastIndex(where: { ".,'".contains($0) }) {
                    letters.remove(at: place)
                    made += 1
                }
                func off() -> CGFloat { CGFloat(Int.random(in: -mistakes.boxError...mistakes.boxError, using: &numbers)) }
                let box = CGRect(
                    x: part.minX - seen.minX + off(), y: part.minY - seen.minY + off() / 2, width: part.width + off(),
                    height: part.height + off() / 2)
                if happens(mistakes.splitLine), let space = letters.firstIndex(of: " "), space > 0 {
                    made += 1
                    let share = CGFloat(space) / CGFloat(letters.count)
                    return [
                        TextLine(text: String(letters[..<space]), box: CGRect(x: box.minX, y: box.minY, width: box.width * share, height: box.height)),
                        TextLine(
                            text: String(letters[(space + 1)...]),
                            box: CGRect(x: box.minX + box.width * share, y: box.minY, width: box.width * (1 - share), height: box.height)),
                    ]
                }
                return [TextLine(text: String(letters), box: box)]
            }
        }
    }

    private static let twins: [Character: Character] = ["l": "I", "I": "l", "o": "O", "O": "o", "c": "C", "s": "S", "e": "é", "w": "W", "v": "V"]
}
