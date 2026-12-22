import AppKit
import OverglossCore
import OverglossMac

/// Draws fixture text with the Mac's own fonts, so nothing has to be stored.
struct Page {
    struct Line {
        let text: String
        let origin: CGPoint
        var font = NSFont.systemFont(ofSize: 13)
    }

    var size: CGSize
    var lines: [Line]
    var isDark = false
    /// 2 is a Retina display, 1 an ordinary one.
    var scale: CGFloat = 2

    /// One line below the other, far enough apart to be separate.
    static func list(_ texts: [String], spacing: CGFloat = 34, fontSize: CGFloat = 13, isDark: Bool = false, scale: CGFloat = 2)
        -> Page
    {
        Page(
            size: CGSize(width: 520, height: CGFloat(texts.count) * spacing + 20),
            lines: texts.enumerated().map {
                Line(
                    text: $0.element, origin: CGPoint(x: 20, y: 12 + CGFloat($0.offset) * spacing),
                    font: .systemFont(ofSize: fontSize))
            }, isDark: isDark, scale: scale)
    }

    func image() -> CapturedImage {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        (isDark ? NSColor(white: 0.12, alpha: 1) : .white).setFill()
        NSRect(origin: .zero, size: size).fill()
        let color = isDark ? NSColor(white: 0.92, alpha: 1) : NSColor.black
        for line in lines {
            NSAttributedString(string: line.text, attributes: [.font: line.font, .foregroundColor: color])
                .draw(at: line.origin)
        }
        NSGraphicsContext.restoreGraphicsState()
        let display = DisplayGeometry(id: 0, frame: CGRect(origin: .zero, size: size), scale: scale)
        return CapturedImage(
            source: CGImagePixels(context.makeImage()!), placement: ImagePlacement(display: display))
    }

    /// What was read in the row of each drawn line, in the order of the lines.
    func match(_ read: [TextLine]) -> [String] {
        lines.map { line in
            let top = line.origin.y * scale, bottom = top + line.font.pointSize * 1.5 * scale
            return read.filter { $0.box.midY > top && $0.box.midY < bottom }
                .sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
        }
    }
}

/// Share of characters read wrongly.
func errorRate(_ expected: [String], _ actual: [String]) -> Double {
    var wrong = 0, total = 0
    for (one, other) in zip(expected, actual) {
        wrong += distance(tidy(one), tidy(other))
        total += tidy(one).count
    }
    return Double(wrong) / Double(max(1, total))
}

/// Curly and straight quotes are the same reading.
private func tidy(_ text: String) -> [Character] {
    Array(
        text.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: \.isWhitespace).joined(separator: " "))
}

private func distance(_ a: [Character], _ b: [Character]) -> Int {
    var row = Array(0...b.count)
    for i in 0..<a.count {
        var diagonal = row[0]
        row[0] = i + 1
        for j in 0..<b.count {
            let next = min(row[j + 1] + 1, row[j] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
            diagonal = row[j + 1]
            row[j + 1] = next
        }
    }
    return row[b.count]
}

extension CGRect {
    /// Short, for printing.
    var rounded: String { "x \(Int(minX)) y \(Int(minY)) w \(Int(width)) h \(Int(height))" }
}

/// What Vision reads in a picture we drew, so that a test can check what a person would see.
func readBack(_ picture: CGImage, scale: CGFloat = 2, hint: [LanguageTag] = [.english]) async throws -> [TextLine] {
    let size = CGSize(width: CGFloat(picture.width) / scale, height: CGFloat(picture.height) / scale)
    let display = DisplayGeometry(id: 0, frame: CGRect(origin: .zero, size: size), scale: scale)
    let image = CapturedImage(source: CGImagePixels(picture), placement: ImagePlacement(display: display))
    var lines: [TextLine] = []
    for try await batch in VisionTextRecognizer().recognize(image, hint: hint) { lines += batch.added }
    return lines
}
