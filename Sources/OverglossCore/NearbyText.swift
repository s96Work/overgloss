import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The text around a short label, so that an engine can tell what "Open" or "Run" means there.
///
/// Only text from the same window counts: an advert must not steer the translation of the dialog
/// next to it. When nobody knows where the windows are, there is no context.
public enum NearbyText {
    /// Start values.
    static let maxBlocks = 6
    static let maxCharacters = 240

    public static func around(_ block: TextBlock, in blocks: [TextBlock], windows: [CGRect]) -> [String] {
        guard let home = window(of: block, windows) else { return [] }
        func distance(_ other: TextBlock) -> CGFloat {
            let x = max(0, other.box.minX - block.box.maxX, block.box.minX - other.box.maxX)
            let y = max(0, other.box.minY - block.box.maxY, block.box.minY - other.box.maxY)
            return x + y
        }
        let near = blocks.enumerated().filter { _, other in
            other.id != block.id && other.image == block.image && window(of: other, windows) == home
                && Translatable.isWorthTranslating(other.text)
        }.sorted { (distance($0.element), $0.offset) < (distance($1.element), $1.offset) }

        var chosen: [(offset: Int, text: String)] = [], length = 0
        for (offset, other) in near where chosen.count < maxBlocks {
            guard length + other.text.count <= maxCharacters else { continue }
            length += other.text.count
            chosen.append((offset, other.text))
        }
        return chosen.sorted { $0.offset < $1.offset }.map(\.text)
    }

    /// The front window under the middle of a block, by its place in the list.
    private static func window(of block: TextBlock, _ windows: [CGRect]) -> Int? {
        windows.firstIndex { $0.contains(CGPoint(x: block.box.midX, y: block.box.midY)) }
    }
}
