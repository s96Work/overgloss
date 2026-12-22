// Draws lines with the macOS system font, the way an app would show them.
import AppKit
import CoreText

struct Page {
    let image: CGImage
    let rows: [CGRect]      // drawn text of each line, pixels, origin top left
    let fonts: [String]     // fonts Core Text really used
}

/// `scale` is 1 or 2, like a display. Each line gets its own row.
nonisolated func draw(_ lines: [String], points: CGFloat = 13, scale: CGFloat, dark: Bool, rowHeight: CGFloat = 30) -> Page {
    let background = dark ? CGColor(gray: 0.118, alpha: 1) : CGColor(gray: 1, alpha: 1)
    let ink = dark ? CGColor(gray: 1, alpha: 0.85) : CGColor(gray: 0, alpha: 0.85)
    let font = NSFont.systemFont(ofSize: points * scale)
    var fonts: Set<String> = []
    let laid = lines.map { text -> CTLine in
        // A right-to-left app lays the whole line out from the right, even when
        // it starts with an English word. The mark makes Core Text do the same.
        let rightToLeft = text.unicodeScalars.contains { (0x590...0x8FF).contains($0.value) }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: (rightToLeft ? "\u{200F}" : "") + text, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
        ]))
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            fonts.insert(CTFontCopyPostScriptName(attributes[kCTFontAttributeName] as! CTFont) as String)
        }
        return line
    }
    let margin = 20 * scale, row = rowHeight * scale
    let widest = laid.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
    let width = Int(widest + margin * 2), height = Int(row * CGFloat(lines.count) + margin)
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(background)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    var rows: [CGRect] = []
    for (i, line) in laid.enumerated() {
        let baseline = CGFloat(height) - margin / 2 - row * CGFloat(i) - row * 0.65
        context.textPosition = CGPoint(x: margin, y: baseline)
        let ink = CTLineGetImageBounds(line, context)
        CTLineDraw(line, context)
        rows.append(CGRect(x: ink.minX, y: CGFloat(height) - ink.maxY, width: ink.width, height: ink.height))
    }
    return Page(image: context.makeImage()!, rows: rows, fonts: fonts.sorted())
}

nonisolated func enlarged(_ image: CGImage, by factor: Int) -> CGImage {
    let context = CGContext(data: nil, width: image.width * factor, height: image.height * factor, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
    return context.makeImage()!
}

/// 8-bit grey pixels, row by row, with no padding.
nonisolated func grey(_ image: CGImage, invert: Bool = false) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: image.width * image.height)
    pixels.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return invert ? pixels.map { 255 - $0 } : pixels
}

/// Prints a small picture into the log, since the log is all we get back.
nonisolated func printPicture(_ name: String, _ image: CGImage) {
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
    print("PNG \(name) \(png.base64EncodedString())")
}

/// One paragraph, wrapped by the system at `width` points.
nonisolated func drawParagraph(_ text: String, width: CGFloat, points: CGFloat = 13, scale: CGFloat = 2) -> CGImage {
    let string = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: points * scale),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 0.85),
    ])
    let setter = CTFramesetterCreateWithAttributedString(string)
    let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: width * scale, height: 4000), nil)
    let margin = 20 * scale
    let context = CGContext(data: nil, width: Int(width * scale + margin * 2), height: Int(size.height + margin * 2),
                            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    let path = CGPath(rect: CGRect(x: margin, y: margin, width: width * scale, height: size.height + 2), transform: nil)
    CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), path, nil), context)
    return context.makeImage()!
}
