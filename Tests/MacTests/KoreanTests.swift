import AppKit
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp
@testable import OverglossCore
@testable import OverglossMac

/// The lines drawn in a picture, from the top: how wide the ink of each one is, in points. `pitch` is the height of
/// a line. Without it all ink is one line.
/// The empty rows between two lines don't show where a line ends: under a bracket there are as few as inside 을.
private func lineWidths(_ picture: CGImage, scale: CGFloat, pitch: CGFloat? = nil, top: CGFloat = 0) throws -> [CGFloat] {
    let pixels = CGImagePixels(picture)
    let patch = try #require(
        pixels.patch(in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height), maxSide: max(picture.width, picture.height)))
    var parts: [(left: Int, right: Int, top: Int, bottom: Int)] = []
    for y in 0..<patch.height {
        let ink = (0..<patch.width).filter { patch[$0, y].luminance < 0.5 }
        guard let first = ink.first, let last = ink.last else { continue }
        if let part = parts.last, part.bottom == y - 1 {
            parts[parts.count - 1] = (min(part.left, first), max(part.right, last), part.top, y)
        } else {
            parts.append((first, last, y, y))
        }
    }
    var edges: [Int: (left: Int, right: Int)] = [:]
    for part in parts {
        let middle = CGFloat(part.top + part.bottom + 1) / (2 * scale)
        var line = 0
        if let pitch { line = Int(((middle - top) / pitch).rounded(.down)) }
        let known = edges[line] ?? (part.left, part.right)
        edges[line] = (min(known.left, part.left), max(known.right, part.right))
    }
    var widths: [CGFloat] = []
    for line in edges.keys.sorted() {
        guard let edge = edges[line] else { continue }
        widths.append(CGFloat(edge.right - edge.left + 1) / scale)
    }
    return widths
}

/// Black text on white, drawn by `draw` in a view that counts from the top.
private func picture(_ size: CGSize, scale: CGFloat = 2, draw: () -> Void) throws -> CGImage {
    let context = try #require(
        CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.translateBy(x: 0, y: size.height * scale)
    context.scaleBy(x: scale, y: -scale)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    NSColor.white.setFill()
    NSRect(origin: .zero, size: size).fill()
    draw()
    return try #require(context.makeImage())
}

extension WindowTests {
    @Suite("Korean lines", .serialized)
    @MainActor
    struct KoreanTests {
        private static let sentence = "누군가 길을 잃었을 때만 울린다. 가서 확인해 봐야겠어."
        private static let mixed = "Mac에서 파일 3개의 이름(원본)을 바꾸고 Overgloss를 다시 여세요."

        /// The lines that a reader of Korean expects: as many whole words as fit.
        private func wholeWords(_ text: String, _ width: CGFloat, _ attributes: [NSAttributedString.Key: Any]) -> [String] {
            var lines: [String] = []
            for word in text.split(separator: " ") {
                let longer = (lines.last.map { "\($0) " } ?? "") + word
                if !lines.isEmpty, NSAttributedString(string: longer, attributes: attributes).size().width <= width {
                    lines[lines.count - 1] = longer
                } else {
                    lines.append(String(word))
                }
            }
            return lines
        }

        private func inkWidth(_ line: String, _ attributes: [NSAttributedString.Key: Any]) throws -> CGFloat {
            var attributes = attributes
            attributes[.foregroundColor] = NSColor.black
            let image = try picture(CGSize(width: 700, height: 60)) {
                NSAttributedString(string: line, attributes: attributes).draw(at: CGPoint(x: 10, y: 10))
            }
            return try lineWidths(image, scale: 2).first ?? 0
        }

        private func isSame(_ drawn: [CGFloat], _ expected: [CGFloat]) -> Bool {
            drawn.count == expected.count && zip(drawn, expected).allSatisfy { abs($0 - $1) < 1.6 }
        }

        private func block(_ text: String, _ size: CGSize, _ style: TextStyle) -> PlannedBlock {
            PlannedBlock(
                id: 0, frame: CGRect(origin: .zero, size: size), text: text, fullText: text, style: style,
                direction: WritingDirection(of: text), alignment: .left, startsAtTop: true,
                colors: TextColors(text: .black, background: .white), isCut: false)
        }

        @Test("95: the overlay breaks Korean at spaces, at every width, and measures the lines it draws")
        func overlay() throws {
            let style = TextStyle(fontSize: 16), measurer = SystemTextMeasurer()
            var brokenBefore = 0, brokenBySettingAlone = 0
            for text in [Self.sentence, Self.mixed] {
                let attributes = OverlayText.attributes(for: text, style: style)
                let oneLine = measurer.size(of: text, style: style, width: 2000).height
                let longest = try #require(
                    text.split(separator: " ").map { NSAttributedString(string: String($0), attributes: attributes).size().width }.max())
                for width in stride(from: longest.rounded(.up) + 1, to: 340, by: 7) {
                    let expected = try wholeWords(text, width, attributes).map { try inkWidth($0, attributes) }
                    let measured = measurer.size(of: text, style: style, width: width)
                    // Drawn by the app's own code, which keeps 2 and 1 points free at the edges.
                    let size = CGSize(width: width + 4, height: measured.height + 2)
                    let lines = Int((measured.height / oneLine).rounded()), pitch = measured.height / CGFloat(max(1, lines))
                    let drawn = try lineWidths(
                        picture(size) { OverlayText.draw(block(text, size, style), in: size) }, scale: 2, pitch: pitch, top: 1)
                    #expect(drawn.count == lines, "\(Int(width)): measured \(lines) lines, drew \(drawn.count)")
                    #expect(isSame(drawn, expected), "\(Int(width)): drew \(drawn), expected \(expected)")
                    // The controls: the same drawing without the marks, and then without the setting too, as it was before.
                    func rows(_ attributes: [NSAttributedString.Key: Any]) throws -> [CGFloat] {
                        try lineWidths(
                            picture(CGSize(width: width, height: 400)) {
                                NSAttributedString(string: text, attributes: attributes).draw(
                                    with: CGRect(x: 0, y: 0, width: width, height: 400), options: OverlayText.drawingOptions, context: nil)
                            }, scale: 2, pitch: pitch)
                    }
                    if !isSame(try rows(attributes), expected) { brokenBySettingAlone += 1 }
                    var plain = attributes
                    let paragraph = try #require((attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle)
                    paragraph.lineBreakStrategy = []
                    plain[.paragraphStyle] = paragraph
                    if !isSame(try rows(plain), expected) { brokenBefore += 1 }
                }
            }
            print("KOREAN overlay: widths broken before \(brokenBefore), with the setting alone \(brokenBySettingAlone)")
            #expect(brokenBefore > 0, "without the setting nothing breaks, so this test proves nothing")
        }

        @Test("95: a word wider than the line is still broken, and other languages stay as they were")
        func exceptions() throws {
            let style = TextStyle(fontSize: 16), word = "개인정보보호정책위원회운영규정"
            let size = CGSize(width: 84, height: 200)
            let pitch = SystemTextMeasurer().size(of: word, style: style, width: 2000).height
            let drawn = try lineWidths(
                picture(size) { OverlayText.draw(block(word, size, style), in: size) }, scale: 2, pitch: pitch, top: 1)
            #expect(drawn.count > 1 && drawn.allSatisfy { $0 <= 82 })
            // The planner hears that it doesn't fit, so it tries a wider box and smaller letters first.
            #expect(SystemTextMeasurer().size(of: word, style: style, width: 80).width > 150)

            for text in ["変更を保存しますか？保存しないと失われます。", "要保存您所做的更改吗？如果不保存，更改将会丢失。", "คุณต้องการบันทึกการเปลี่ยนแปลงหรือไม่", "Save the file to the disk"] {
                let paragraph = OverlayText.attributes(for: text, style: style)[.paragraphStyle] as? NSParagraphStyle
                #expect(paragraph?.lineBreakStrategy == NSMutableParagraphStyle().lineBreakStrategy, "\(text)")
            }
        }

        private func host(_ view: some View, width: CGFloat) throws -> CGImage {
            let host = NSHostingView(rootView: view.frame(width: width).fixedSize().background(.white).environment(\.colorScheme, .light))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            return try render(host)
        }

        @Test("95: the side panel and the history break Korean at spaces too")
        func lists() throws {
            let font = NSFont.systemFont(ofSize: 13), attributes: [NSAttributedString.Key: Any] = [.font: font]
            var broken: [String: [Int]] = [:]
            for text in [Self.sentence, Self.mixed] {
                let oneLine = CGFloat(try host(Text(text).font(.system(size: 13)), width: 900).height) / 2
                func widths(_ view: some View, _ width: CGFloat) throws -> [CGFloat] {
                    let image = try host(view, width: width), height = CGFloat(image.height) / 2
                    return try lineWidths(image, scale: 2, pitch: height / max(1, (height / oneLine).rounded()))
                }
                for width in stride(from: CGFloat(110), to: 300, by: 7) {
                    let lines = wholeWords(text, width, attributes)
                    let expected = try lines.map { try inkWidth($0, attributes) }
                    let kind = text == Self.sentence ? "Korean" : "mixed"
                    let ours = try widths(DirectedText(text).font(.system(size: 13)), width)
                    if !isSame(ours, expected) {
                        broken["ours, \(kind)", default: []].append(Int(width))
                        print("KOREAN list at \(Int(width)): \(ours), expected \(expected)")
                    }
                    let plain = try widths(
                        Text(text).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading), width)
                    if !isSame(plain, expected) { broken["plain, \(kind)", default: []].append(Int(width)) }
                }
            }
            print("KOREAN lists: \(broken)")
            #expect(broken["ours, Korean"] == nil && broken["ours, mixed"] == nil)
        }

        @Test("95: pictures of Korean in the overlay and in the side panel")
        func pictures() throws {
            guard let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            func save(_ image: CGImage, _ name: String) throws {
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
            }
            let style = TextStyle(fontSize: 18), widths: [CGFloat] = [150, 185, 230, 290]
            let page = CGSize(width: widths.reduce(20) { $0 + $1 + 24 }, height: 250)
            try save(
                picture(page) {
                    var x: CGFloat = 20
                    for width in widths {
                        for (index, text) in [Self.sentence, Self.mixed].enumerated() {
                            let box = CGRect(x: x, y: 14 + CGFloat(index) * 118, width: width, height: 110)
                            NSColor(white: 0.94, alpha: 1).setFill()
                            box.fill()
                            OverlayText.string(text, style: style, color: .black)
                                .draw(with: box, options: OverlayText.drawingOptions, context: nil)
                        }
                        x += width + 24
                    }
                }, "overlay-korean-lines")
            let rows = [
                ("Somebody rings only when they are lost. I should go and check.", Self.sentence),
                ("Rename three files on the Mac and open Overgloss again.", Self.mixed),
            ]
            try save(
                host(
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(rows, id: \.0) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                DirectedText(row.1)
                                DirectedText(row.0).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }.padding(14), width: 230), "window-korean-list")
        }
    }
}
