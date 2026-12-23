#if os(macOS)
import AppKit
import OverglossCore
import OverglossMac

/// The same kind of screens as tools/reading/draw_screens.py makes, drawn with the Mac's own fonts.
struct MacScreens {
    /// `code`, kind, text.
    static let fixture: [(language: String, kind: String, text: String)] = {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(round < 3 ? "scripts" : "scripts-check").tsv")
        let content = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return content.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { row in
            let cells = row.split(separator: "\t").map(String.init)
            return cells.count == 3 ? (cells[0], cells[1], cells[2]) : nil
        }
    }()

    /// A second typeface, where macOS has one for the script. Headings and every fifth line use it.
    static let otherFonts = [
        "bn": "BanglaMN", "as": "BanglaMN", "hi": "KohinoorDevanagari-Regular", "mr": "DevanagariMT", "ne": "DevanagariMT",
        "ta": "TamilMN", "te": "TeluguMN", "kn": "KannadaMN", "ml": "MalayalamMN", "gu": "GujaratiMT", "pa": "GurmukhiMN",
        "si": "SinhalaMN", "he": "ArialHebrew", "ur": "NotoNastaliqUrdu", "fa": "GeezaPro", "km": "KhmerMN", "my": "MyanmarMN",
        "lo": "LaoMN", "hy": "ArialMT", "el": "TimesNewRomanPSMT", "am": "KefaIII-Regular",
    ]

    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// The one to measure now. 0 to 2 have the same sentences in other places, sizes and orders. From 3 on they are
    /// sentences no rule was tuned on, which is what the numbers in docs/09 need.
    static let round = ProcessInfo.processInfo.environment["OVERGLOSS_ROUND"].flatMap(Int.init) ?? 0

    static func all(round: Int) -> [DrawnScreen] {
        var codes: [String] = []
        for row in fixture where !codes.contains(row.language) { codes.append(row.language) }
        codes.append("en")
        return codes.flatMap { code in
            [(2.0, false), (2.0, true), (1.0, false), (1.0, true)].enumerated().compactMap { index, look in
                screen(code, texts(code), look.0, look.1, seed: UInt64(index + 7 + 100 * round))
            }
        }
    }

    private static func texts(_ code: String) -> [(kind: String, text: String)] {
        if code != "en" { return fixture.filter { $0.language == code }.map { ($0.kind, $0.text) } }
        return [
            "Keep the changes", "Open the last report", "Nobody has answered yet", "Send a copy to the office", "Water the plants on Monday",
            "The printer is out of paper", "Choose another colour", "Three files were moved", "Please try again later", "Turn off the lamp",
        ].map { ("plain", $0) }
    }

    static func screen(
        _ code: String, _ texts: [(kind: String, text: String)], _ scale: CGFloat, _ isDark: Bool, seed: UInt64
    ) -> DrawnScreen? {
        var dice = Dice(state: seed &* 977 &+ UInt64(code.utf8.reduce(0) { $0 + Int($1) }))
        let isRightToLeft = LanguageTag(bcp47: code).scripts.contains(where: \.isRightToLeft)
        let row: CGFloat = code == "ur" ? 40 : 28, size = CGSize(width: 760, height: 230 + 15 * row)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        // Points from the top left.
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        func color(_ hex: UInt32) -> CGColor {
            CGColor(
                srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        func fill(_ rect: CGRect, _ hex: UInt32, radius: CGFloat = 0) {
            context.setFillColor(color(hex))
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
        var lines: [DrawnScreen.Line] = []
        func put(
            _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ item: (kind: String, text: String),
            size wanted: CGFloat = 13, isBold: Bool = false, isOther: Bool = false, ink: UInt32? = nil
        ) {
            let ink = color(ink ?? (isDark ? 0xe8e8e8 : 0x1d1d1f))
            var text = item.text, points = wanted
            var line: CTLine
            repeat {
                var font = isBold ? NSFont.boldSystemFont(ofSize: points) : NSFont.systemFont(ofSize: points)
                if isOther, let name = otherFonts[code], let named = NSFont(name: name, size: points) { font = named }
                let style = NSMutableParagraphStyle()
                style.baseWritingDirection = isRightToLeft ? .rightToLeft : .leftToRight
                line = CTLineCreateWithAttributedString(
                    NSAttributedString(string: text, attributes: [
                            .font: font, .paragraphStyle: style,
                            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
                        ]))
                if CTLineGetTypographicBounds(line, nil, nil, nil) <= width { break }
                // Drop the last word; one that is too long by itself gets smaller.
                if let space = text.lastIndex(of: " ") { text = String(text[..<space]) } else { points -= 1 }
            } while points > 7
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let length = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            let start = CGPoint(x: isRightToLeft ? x + width - length : x, y: y + (height + ascent - descent) / 2)
            context.saveGState()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = start
            CTLineDraw(line, context)
            let inkBox = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            context.restoreGState()
            lines.append(
                DrawnScreen.Line(
                    box: CGRect(
                        x: (start.x + inkBox.minX) * scale, y: (start.y - inkBox.maxY) * scale, width: inkBox.width * scale,
                        height: inkBox.height * scale), kind: item.kind, text: text))
        }
        func icon(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ name: String, _ hex: UInt32) {
            let look = NSImage.SymbolConfiguration(pointSize: side, weight: .regular)
                .applying(.init(paletteColors: [NSColor(cgColor: color(hex)) ?? .gray]))
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
            let old = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            image.draw(in: CGRect(x: x, y: y, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.current = old
        }

        var todo = texts.shuffled(using: &dice)
        let plain = texts.filter { $0.kind == "plain" }, words = plain.flatMap { $0.text.split(separator: " ").map(String.init) }
        func another() -> (kind: String, text: String) {
            ("plain", words.shuffled(using: &dice).prefix(Int.random(in: 2...4, using: &dice)).joined(separator: " "))
        }
        func take() -> (kind: String, text: String) { todo.popLast() ?? another() }
        let symbols = ["gearshape", "folder", "star", "trash", "magnifyingglass", "bell", "person", "lock", "wifi"]
        let gray: UInt32 = isDark ? 0x9a9a9a : 0x6e6e73

        fill(CGRect(origin: .zero, size: size), isDark ? 0x1e1e1e : 0xffffff)
        fill(CGRect(x: 0, y: 0, width: 760, height: 31), isDark ? 0x2d2d2d : 0xececec)
        for (index, hex) in [UInt32(0xff5f57), 0xfebc2e, 0x28c840].enumerated() {
            fill(CGRect(x: 12 + 20 * CGFloat(index), y: 9, width: 12, height: 12), hex, radius: 6)
        }
        put(300, 0, 300, 30, another(), isBold: true)
        for index in 0..<6 { icon(620 + 23 * CGFloat(index), 8, 14, symbols[index], gray) }
        fill(CGRect(x: 0, y: 31, width: 200, height: size.height), isDark ? 0x262626 : 0xf3f3f5)
        for index in 0..<9 {
            let y = 40 + CGFloat(index) * (row + 4)
            if index == 2 { fill(CGRect(x: 8, y: y, width: 184, height: row), 0x0a64d8, radius: 6) }
            icon(isRightToLeft ? 174 : 14, y + (row - 15) / 2, 15, symbols[index], index == 2 ? 0xffffff : gray)
            let short = plain.min { $0.text.count < $1.text.count } ?? another()
            put(isRightToLeft ? 14 : 36, y, 154, row, index % 3 == 0 ? short : another(), size: 12, ink: index == 2 ? 0xffffff : nil)
        }
        put(224, 34, 500, 40, take(), size: 17, isBold: true)
        for index in 0..<9 {
            let isGray = index % 4 == 3
            put(224, 74 + CGFloat(index) * row, 330, row, take(), size: isGray ? 11 : 13, isOther: index % 5 == 4, ink: isGray ? gray : nil)
        }
        var y = 80 + 9 * row
        for _ in 0..<5 {
            fill(CGRect(x: 216, y: y, width: 330, height: 1), isDark ? 0x3a3a3a : 0xe0e0e0)
            put(224, y + 1, 310, row + 1, take())
            y += row + 2
        }
        for (index, look) in [(UInt32(0x0a64d8), UInt32(0xffffff)), (isDark ? 0x4a4a4a : 0xe5e5ea, isDark ? 0xe8e8e8 : 0x1d1d1f), (0xc0392b, 0xffffff)].enumerated() {
            let x = 224 + CGFloat(index) * 172
            fill(CGRect(x: x, y: y + 6, width: 160, height: row + 2), look.0, radius: 7)
            put(x + 10, y + 6, 140, row + 2, another(), size: 12, ink: look.1)
        }
        // Something like a photo, and a chart.
        for index in 0..<160 {
            let side = CGFloat.random(in: 8...60, using: &dice)
            context.saveGState()
            context.clip(to: CGRect(x: 568, y: 90, width: 180, height: 130))
            fill(
                CGRect(x: 560 + CGFloat.random(in: 0...180, using: &dice), y: 80 + CGFloat.random(in: 0...130, using: &dice), width: side, height: side),
                UInt32.random(in: 0...0xffffff, using: &dice), radius: index % 2 == 0 ? side / 2 : 3)
            context.restoreGState()
        }
        for index in 0..<12 {
            let high = CGFloat.random(in: 10...110, using: &dice)
            fill(CGRect(x: 572 + CGFloat(index) * 15, y: 370 - high, width: 9, height: high), 0x5aa469)
        }
        fill(CGRect(x: 216, y: y + row + 16, width: 530, height: row + 8), isDark ? 0x5b3a00 : 0xfff3cd, radius: 5)
        icon(isRightToLeft ? 724 : 222, y + row + 20 + (row - 16) / 2, 16, "exclamationmark.triangle", gray)
        put(248, y + row + 16, 470, row + 8, take())

        guard let image = context.makeImage(), let grays = CGImagePixels(image).gray() else { return nil }
        let look = "\(Int(scale))x-\(isDark ? "dark" : "light")"
        if let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"], ["bn", "he", "hi", "ur"].contains(code), look != "1x-light" {
            let folder = URL(fileURLWithPath: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("live-reading-\(code)-\(look).png"))
        }
        return DrawnScreen(language: code, look: look, image: grays, lines: lines, pixels: CGImagePixels(image))
    }
}
#endif
