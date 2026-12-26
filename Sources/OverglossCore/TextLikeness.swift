import Foundation

/// How much two readings of a line have in common. A reader gets a letter wrong now and then, and gets it
/// right in the next frame. That is no new text. Another number always is.
enum TextLikeness: Equatable {
    /// Equal, apart from letters that look alike, small marks and spaces.
    case same
    /// This many letters differ, and few enough that it could be one text read twice.
    case close(Int)
    /// Other numbers, whatever the rest says.
    case otherNumbers
    case different

    static func of(_ a: String, _ b: String) -> TextLikeness {
        if a == b { return .same }
        guard numbers(in: a) == numbers(in: b) else { return .otherNumbers }
        let first = Folded(a), second = Folded(b)
        let letters = max(first.shapes.count, second.shapes.count)
        guard letters > 0 else { return .different }
        if first.shapes == second.shapes {
            // One "O" for "o" is a misreading. "US" for "us" is another word.
            let swapped = zip(first.letters, second.letters).count { $0 != $1 }
            return swapped <= max(1, letters / 8) ? .same : .close(swapped)
        }
        let limit = max(1, letters / 5)
        guard letters >= 4, let distance = distance(first.shapes, second.shapes, upTo: limit) else { return .different }
        return .close(distance)
    }

    /// The numbers, with what stands inside them: "12:30", "-5", "1,000".
    static func numbers(in text: String) -> [String] {
        let characters = Array(text)
        var found: [String] = [], current = ""
        for (index, character) in characters.enumerated() {
            if character.isNumber {
                if current.isEmpty, index > 0, "-−–".contains(characters[index - 1]),
                    index == 1 || characters[index - 2].isWhitespace
                {
                    current = "-"
                }
                current.append(character)
            } else if !current.isEmpty, ".,:/-".contains(character), index + 1 < characters.count,
                characters[index + 1].isNumber
            {
                // Which of the two it is, is hard to see, and says the same in one place.
                current.append(character == "," ? "." : character)
            } else if !current.isEmpty {
                found.append(current)
                current = ""
            }
        }
        if !current.isEmpty { found.append(current) }
        return found
    }

    private struct Folded {
        var letters: [Character] = []
        var shapes: [Character] = []

        init(_ text: String) {
            for character in text.precomposedStringWithCanonicalMapping {
                if character.isWhitespace || character.isNumber || Self.marks.contains(character) { continue }
                letters.append(character)
                shapes.append(Self.shape(of: character))
            }
        }

        /// Too small to be read well. Question and exclamation marks say something, so they count.
        private static let marks = Set(".,;:'\"`´’‘“”…·•-–—_~、。，．・")
        private static let lookAlikes: [Character: Character] = [
            "I": "l", "|": "l", "C": "c", "K": "k", "O": "o", "P": "p", "S": "s", "U": "u", "V": "v", "W": "w", "X": "x",
            "Y": "y", "Z": "z", "О": "о", "С": "с",
        ]

        private static func shape(of character: Character) -> Character {
            var character = character
            // Accents are easily missed on Latin letters. In other scripts such marks make another letter.
            if let scalar = character.unicodeScalars.first?.value, (0xC0..<0x250).contains(scalar) || (0x1E00..<0x1F00).contains(scalar),
                let plain = String(character).folding(options: .diacriticInsensitive, locale: nil).first
            {
                character = plain
            }
            return lookAlikes[character] ?? character
        }
    }

    /// Letters to change, add or drop, or nil when it takes more than `limit`.
    private static func distance(_ a: [Character], _ b: [Character], upTo limit: Int) -> Int? {
        guard abs(a.count - b.count) <= limit else { return nil }
        var row = Array(0...b.count)
        for i in a.indices {
            var corner = row[0]
            row[0] = i + 1
            var best = row[0]
            for j in b.indices {
                let cost = min(corner + (a[i] == b[j] ? 0 : 1), row[j] + 1, row[j + 1] + 1)
                corner = row[j + 1]
                row[j + 1] = cost
                best = min(best, cost)
            }
            if best > limit { return nil }
        }
        return row[b.count] <= limit ? row[b.count] : nil
    }
}

/// The shape of a line's letters. It tells whether the same letters are still there, also when the picture
/// behind them moves and whatever the reader makes of them this time.
struct InkMask: Sendable, Equatable {
    private enum Kind { static let between: UInt8 = 0, ink: UInt8 = 1, clear: UInt8 = 2 }

    let box: CGRect
    private let width: Int
    private let height: Int
    private let kinds: [UInt8]
    private var text: Int
    private var contrast: Int

    /// Nil when text and background are too much alike to tell.
    init?(of box: CGRect, colors: TextColors?, in plane: LumaPlane) {
        guard let colors, let part = plane.pixels(box) else { return nil }
        text = LumaPlane.luma(colors.text)
        contrast = abs(text - LumaPlane.luma(colors.background))
        guard contrast >= 40 else { return nil }
        self.box = CGRect(x: part.x.lowerBound, y: part.y.lowerBound, width: part.x.count, height: part.y.count)
        width = part.x.count
        height = part.y.count
        var kinds: [UInt8] = []
        kinds.reserveCapacity(width * height)
        for y in part.y {
            for x in part.x { kinds.append(Self.kind(Int(plane.bytes[y * plane.width + x]), text, contrast)) }
        }
        self.kinds = kinds
    }

    /// Blurred edges belong to neither side.
    private static func kind(_ value: Int, _ text: Int, _ contrast: Int) -> UInt8 {
        let distance = abs(value - text) * 100
        return distance < contrast * 35 ? Kind.ink : distance > contrast * 65 ? Kind.clear : Kind.between
    }

    /// What a look at the picture says about the line.
    enum Verdict: Equatable {
        /// The same letters and nothing else.
        case same
        /// The letters are there. Something as bright as they are is behind or beside them, so there could be more.
        case covered
        /// Most of the place is as bright as the letters. Nobody could read them there, so nothing says that they stayed.
        case hidden
        /// Other letters, or a few parts of these are gone.
        case unsure
        /// Much of it is gone.
        case gone
    }

    /// True when the same letters stand at `origin`, in pixels, or up to `reach` pixels beside it.
    func matches(_ plane: LumaPlane, at origin: CGPoint? = nil, reach: Int = 0) -> Bool {
        find(plane, near: origin.map { CGPoint(x: $0.x - box.minX, y: $0.y - box.minY) } ?? .zero, reach: reach) != nil
    }

    /// How far the same letters moved, if they are found up to `reach` pixels from `step`.
    func find(_ plane: LumaPlane, near step: CGPoint, reach: Int) -> CGPoint? {
        let near = (-reach...reach).sorted { abs($0) < abs($1) }
        for y in near {
            for x in near {
                let dx = Int(step.x.rounded()) + x, dy = Int(step.y.rounded()) + y
                if verdict(plane, Int(box.minX) + dx, Int(box.minY) + dy, stopsEarly: true) == .same { return CGPoint(x: dx, y: dy) }
            }
        }
        return nil
    }

    /// Whether about the same letters are `step` pixels further down. Text that is scrolling is often between two pixels.
    func isRoughly(_ plane: LumaPlane, below step: Int) -> Bool {
        verdict(plane, Int(box.minX), Int(box.minY) + step, stopsEarly: true, slack: 6) == .same
    }

    /// The same letters in other colours: the line was still fading in when its shape was taken.
    func matches(_ plane: LumaPlane, in colors: TextColors?) -> Bool {
        guard let colors else { return false }
        var other = self
        other.text = LumaPlane.luma(colors.text)
        other.contrast = abs(other.text - LumaPlane.luma(colors.background))
        return other.contrast >= 40 && other.verdict(plane) == .same
    }

    /// How bright the letters are now, or whatever is in their place.
    func level(in plane: LumaPlane) -> Int? {
        let left = Int(box.minX), top = Int(box.minY)
        guard left + width <= plane.width, top + height <= plane.height else { return nil }
        var values: [UInt8] = []
        for index in kinds.indices where kinds[index] == Kind.ink {
            values.append(plane.bytes[(top + index / width) * plane.width + left + index % width])
        }
        return values.isEmpty ? nil : Int(values.sorted()[values.count / 2])
    }

    /// Looks at the line's own place.
    func verdict(_ plane: LumaPlane) -> Verdict { verdict(plane, Int(box.minX), Int(box.minY), stopsEarly: false) }

    private func verdict(_ plane: LumaPlane, _ left: Int, _ top: Int, stopsEarly: Bool, slack: Int = 1) -> Verdict {
        guard left >= 0, top >= 0, left + width <= plane.width, top + height <= plane.height else { return .gone }
        // Counted in strips half a line high wide, about one letter: a whole line could hide one other letter.
        // The strips of a column lie one below the other.
        let isColumn = height > width, across = min(width, height)
        let strip = max(6, across / 2), limit = max(2, strip * across * 15 * slack / 1000)
        var lost = [Int](repeating: 0, count: max(width, height) / strip + 1), added = lost, inks = lost, clears = lost, inkSum = lost, clearSum = lost
        plane.bytes.withUnsafeBufferPointer { bytes in
            for y in 0..<height {
                let row = (top + y) * plane.width + left
                for x in 0..<width {
                    let old = kinds[y * width + x]
                    if old == Kind.between { continue }
                    let index = (isColumn ? y : x) / strip
                    let value = Int(bytes[row + x])
                    if old == Kind.ink {
                        inks[index] += 1
                        inkSum[index] += value
                    } else {
                        clears[index] += 1
                        clearSum[index] += value
                    }
                    let new = Self.kind(value, text, contrast)
                    if new == Kind.between || new == old { continue }
                    if old == Kind.ink { lost[index] += 1 } else { added[index] += 1 }
                    if stopsEarly, lost[index] > limit || added[index] > limit { return }
                }
            }
        }
        // A plain grey between the two shades is like neither, but there are no letters in it.
        for index in lost.indices where inks[index] > limit && clears[index] > limit
            && abs(inkSum[index] / inks[index] - clearSum[index] / clears[index]) * 5 < contrast && added[index] <= limit
        {
            lost[index] = inks[index]
        }
        let isLost = lost.contains { $0 > limit }, isMore = added.contains { $0 > limit }
        if !isLost {
            guard isMore else { return .same }
            return added.reduce(0, +) * 4 > clears.reduce(0, +) * 3 ? .hidden : .covered
        }
        // Another text in the same place hits about half of the old letters by chance.
        return lost.reduce(0, +) * 4 > inks.reduce(0, +) ? .gone : .unsure
    }
}
