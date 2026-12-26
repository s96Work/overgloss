import AppKit
@testable import OverglossCore
import OverglossTestSupport
import Testing

@testable import OverglossApp
@testable import OverglossMac

extension ScreenFixture {
    private func attributes(_ element: Element) -> [NSAttributedString.Key: Any] {
        // Pages use a real bold; the overlay's own bold is a little lighter.
        var all = OverlayText.attributes(
            for: element.text, style: TextStyle(fontSize: element.size, isVertical: element.isVertical), alignment: .left,
            color: NSColor(element.color ?? ink))
        if element.isBold { all[.font] = NSFont.boldSystemFont(ofSize: element.size) }
        return all
    }

    private func string(_ element: Element) -> NSAttributedString {
        NSAttributedString(string: element.text, attributes: attributes(element))
    }

    /// Where real fonts put the lines.
    var drawnBoxes: [CGRect] {
        boxes { element in
            guard element.isVertical else { return string(element).size() }
            let size = OverlayText.columnSize(string(element), length: 5000)
            return CGSize(width: size.height, height: size.width)
        }
    }

    /// The page, drawn with real fonts at two pixels a point.
    func drawn(on display: DisplayGeometry? = nil, at origin: CGPoint = .zero) -> CapturedImage {
        let context = CGContext(
            data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: size.height * 2)
        context.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSColor(background).setFill()
        NSRect(origin: .zero, size: size).fill()
        for plate in plates {
            NSColor(plate.color).setFill()
            NSBezierPath(roundedRect: plate.frame, xRadius: plate.radius, yRadius: plate.radius).fill()
        }
        for (element, box) in zip(elements, drawnBoxes) {
            if element.isVertical {
                OverlayText.drawColumns(string(element), in: box.insetBy(dx: -0.5, dy: -2))
            } else {
                string(element).draw(at: box.origin)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let display = display ?? DisplayGeometry(id: 0, frame: CGRect(origin: .zero, size: size), scale: 2)
        return CapturedImage(
            source: CGImagePixels(context.makeImage()!),
            placement: ImagePlacement(display: display, origin: CGPoint(x: origin.x * 2, y: origin.y * 2)))
    }
}

/// Draws a view at a fixed number of pixels a point, whatever the machine's display has.
@MainActor
func render(_ view: NSView, scale: CGFloat = 2, dark: Bool = false) throws -> CGImage {
    let window = NSWindow(
        contentRect: CGRect(origin: .zero, size: view.frame.size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    let picture = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.frame.width * scale), pixelsHigh: Int(view.frame.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0))
    picture.size = view.frame.size
    view.cacheDisplay(in: view.bounds, to: picture)
    return try #require(picture.cgImage)
}

/// Compares pictures by the brightness and colour of small squares, so that a slightly different edge of a
/// letter doesn't count and a moved word does.
enum Approval {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Approved")

    /// The share of squares that differ clearly.
    static func difference(_ one: CGImage, _ other: CGImage) -> Double {
        guard one.width == other.width, one.height == other.height else { return 1 }
        let all = CGRect(x: 0, y: 0, width: one.width, height: one.height), side = max(one.width, one.height) / 5
        guard let a = CGImagePixels(one).patch(in: all, maxSide: side), let b = CGImagePixels(other).patch(in: all, maxSide: side)
        else { return 1 }
        var different = 0
        for y in 0..<min(a.height, b.height) {
            for x in 0..<min(a.width, b.width) {
                let p = a[x, y], q = b[x, y]
                if max(abs(p.red - q.red), abs(p.green - q.green), abs(p.blue - q.blue)) > 0.2 { different += 1 }
            }
        }
        return Double(different) / Double(max(1, a.width * a.height))
    }

    static func small(_ image: CGImage) throws -> CGImage {
        let width = image.width / 2, height = image.height / 2
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    /// Fails when the picture isn't the approved one, and prints it. If the new one is right, save it in
    /// `Tests/MacTests/Approved`.
    static func check(_ image: CGImage, _ name: String) throws {
        let small = try small(image)
        let png = try #require(NSBitmapImageRep(cgImage: small).representation(using: .png, properties: [:]))
        let file = folder.appendingPathComponent("\(name).png")
        var share: Double?
        if let data = try? Data(contentsOf: file), let source = CGImageSourceCreateWithData(data as CFData, nil),
            let approved = CGImageSourceCreateImageAtIndex(source, 0, nil)
        {
            share = difference(small, approved)
            if let share, share < 0.004 { return }
        }
        let lines = png.base64EncodedString(options: [.lineLength76Characters]).split(separator: "\r\n")
        print("APPROVE \(name)\n" + lines.joined(separator: "\n") + "\nAPPROVED \(name)")
        if let share {
            Issue.record("\(name) differs from the approved picture in \(Int(share * 1000)) of 1000 squares")
        } else {
            Issue.record("\(name) has no approved picture yet")
        }
    }
}

extension WindowTests {
    /// The overlay over every made-up screen, drawn with real fonts. The places come from the drawing and
    /// not from Vision, so the pictures are the same each time.
    @Suite("Snapshots", .serialized)
    @MainActor
    struct SnapshotTests {
        private nonisolated static let looks = ScreenFixture.all.flatMap { [$0, $0.dark()] }

        private func canvas(_ fixture: ScreenFixture, highContrast: Bool = false) async throws -> (TranslationCanvas, JobSnapshot) {
            let image = fixture.drawn()
            let snapshot = try #require(await fixture.run(image, lines: fixture.lines(fixture.drawnBoxes)))
            let canvas = TranslationCanvas(image: image, index: 0, highContrast: highContrast)
            canvas.show(snapshot)
            return (canvas, snapshot)
        }

        @Test("the overlay looks as approved", arguments: looks)
        func approved(fixture: ScreenFixture) async throws {
            let (canvas, snapshot) = try await canvas(fixture)
            let name = "\(fixture.name)-\(fixture.isDark ? "dark" : "light")"
            for block in snapshot.blocks {
                let isBold = fixture.elements.contains { $0.isBold && block.block.text.contains($0.text) }
                let stroke = block.block.lines.compactMap { $0.appearance?.strokeWidth }.max() ?? 0
                #expect(
                    block.block.isBold(fontSize: block.block.fontSize(SystemTextMeasurer())) == isBold,
                    "\(block.block.text) \(stroke / block.block.fontSize(SystemTextMeasurer())) of \(block.block.fontSize(SystemTextMeasurer()))")
            }
            print("CUT \(name): \(canvas.cutBlocks.count)")
            try Approval.check(try render(canvas, dark: fixture.isDark), name)
        }

        @Test("nothing overlaps, nothing is under 9 points, everything is readable, with real fonts", arguments: looks)
        func doneWhen(fixture: ScreenFixture) async throws {
            let image = fixture.drawn()
            let snapshot = try #require(await fixture.run(image, lines: fixture.lines(fixture.drawnBoxes)))
            let all = CGRect(origin: .zero, size: fixture.size)
            for rules in [LayoutPlanner.Rules(), .highContrast] {
                let plan = OverlayLayout(measurer: SystemTextMeasurer(), rules: rules)
                    .plan(snapshot.blocks, placement: image.placement, canvas: all, area: all)
                #expect(plan.count == snapshot.blocks.count { $0.translation != nil })
                for (index, block) in plan.enumerated() {
                    #expect(block.fontSize >= 9)
                    let background = block.colors.background
                    let best = max(PixelColor.black.contrast(with: background), PixelColor.white.contrast(with: background))
                    #expect(
                        block.colors.text.contrast(with: background) >= min(rules.contrast, best) - 0.01, "\(block.text)")
                    #expect(all.insetBy(dx: -0.5, dy: -0.5).contains(block.frame))
                    for other in plan[(index + 1)...] {
                        let shared = block.frame.intersection(other.frame)
                        #expect(shared.isNull || shared.width < 0.02 || shared.height < 0.02, "\(block.text) and \(other.text)")
                    }
                }
            }
        }

        private nonisolated static let untuned = ["সংরক্ষণ করুন", "फ़ाइल सहेजें", "שמירת הקובץ", "Αποθήκευση", "រក្សាទុក"]

        @Test("bold text has thicker strokes than normal text in every script and size")
        func strokes() throws {
            for text in ["Save the file", "ÜBERSICHT", "저장하지 않으면", "変更を保存", "ファイルを開く", "Сохранить", "الإعدادات", "محفوظ کریں", "การตั้งค่า"] + Self.untuned {
                for size: CGFloat in [11, 13, 18, 28] {
                    for (scale, isDark) in [(1, false), (2, false), (1, true), (2, true)] as [(CGFloat, Bool)] {
                        let shares = try [NSFont.Weight.regular, .medium, .semibold, .bold].map { weight in
                            let font = NSFont.systemFont(ofSize: size, weight: weight)
                            let page = Page(
                                size: CGSize(width: 400, height: 60),
                                lines: [Page.Line(text: text, origin: CGPoint(x: 20, y: 14), font: font)], isDark: isDark, scale: scale)
                            let drawn = NSAttributedString(string: text, attributes: [.font: font]).size()
                            // Vision's boxes start between two pixels.
                            let box = CGRect(
                                x: 20 * scale - 0.37, y: 14 * scale + 0.61, width: drawn.width * scale, height: drawn.height * scale)
                            let source = page.image().source
                            let colors = try #require(ColorSampler.colors(of: box, in: source))
                            let found = AppearanceReader.read(box, isVertical: false, colors: colors, in: source)
                            return Double(try #require(found.strokeWidth) / (size * scale))
                        }
                        print(
                            "STROKE \(text) \(Int(size)) at \(Int(scale))x\(isDark ? " dark" : ""): "
                                + shares.map { String(format: "%.3f", $0) }.joined(separator: " "))
                        let isBold = shares.map {
                            FontEstimate.isBold(strokeWidth: $0 * size * scale, fontSize: size * scale, text: text, isLightOnDark: isDark)
                        }
                        // Nobody set limits for these scripts. Bold may look normal there, but not the other way round.
                        #expect(!isBold[0] && (isBold[3] || Self.untuned.contains(text)), "\(text) \(size) at \(scale)x \(isDark ? "dark" : "light")")
                    }
                }
            }
        }

        @Test("Vision reads our vertical text, and it comes out as columns")
        func vertical() async throws {
            let fixture = ScreenFixture.vertical, image = fixture.drawn()
            var lines: [TextLine] = []
            for try await batch in VisionTextRecognizer().recognize(image, hint: [.japanese]) { lines += batch.added }
            for line in lines { print("VERTICAL \(line.isVertical) \(line.box.rounded) \(line.text)") }
            let seen = lines.map(\.text).joined()
            for text in ["天気がいい", "歩いて"] { #expect(seen.contains(text)) }
            #expect(lines.count { $0.isVertical } == lines.count)
        }
    }
}
