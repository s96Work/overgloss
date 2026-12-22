import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore
import OverglossTestSupport

func tag(_ code: String) -> LanguageTag { LanguageTag(bcp47: code) }

/// A line `width` wide. Lines are 20 pixels high unless a test says otherwise.
func line(
    _ text: String, x: CGFloat = 0, y: CGFloat, width: CGFloat, height: CGFloat = 20,
    hint: String? = nil, continues: Bool? = nil, vertical: Bool = false, colors: TextColors? = nil
) -> TextLine {
    TextLine(
        text: text, box: CGRect(x: x, y: y, width: width, height: height), languageHint: hint.map(tag),
        isVertical: vertical, continuesOnNextLine: continues, colors: colors)
}

func block(_ id: Int, _ text: String, hint: String? = nil) -> TextBlock {
    let one = line(text, y: CGFloat(id) * 100, width: 200, hint: hint)
    return TextBlock(id: id, lines: [one], text: text, box: one.box)
}

let retina = DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)

func picture(width: CGFloat = 800, height: CGFloat = 600, color: PixelColor = .white) -> CapturedImage {
    CapturedImage(
        source: FakePixels(width: width, height: height, color: color),
        placement: ImagePlacement(display: retina))
}
