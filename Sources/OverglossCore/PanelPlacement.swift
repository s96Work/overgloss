import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Puts the toolbar next to the translated area without leaving the screen.
public enum ToolbarPlacement {
    public static func frame(size: CGSize, beside region: CGRect, in canvas: CGRect, gap: CGFloat = 10) -> CGRect {
        let usable = canvas.insetBy(dx: gap, dy: gap)
        let x = min(max(region.midX - size.width / 2, usable.minX), max(usable.minX, usable.maxX - size.width))
        let y: CGFloat
        if region.maxY + gap + size.height <= usable.maxY {
            y = region.maxY + gap
        } else if region.minY - gap - size.height >= usable.minY {
            y = region.minY - gap - size.height
        } else {
            y = usable.maxY - size.height
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

/// Puts the side panel beside the translated area, on the side with more room.
public enum SidePanelPlacement {
    public static let size = CGSize(width: 380, height: 520)
    static let smallestHeight: CGFloat = 240

    /// `toolbar` is kept free when the panel would cover it.
    public static func frame(
        beside region: CGRect, toolbar: CGRect? = nil, in canvas: CGRect, gap: CGFloat = 12
    ) -> CGRect {
        let usable = canvas.insetBy(dx: gap, dy: gap)
        let width = min(size.width, usable.width)
        let height = min(max(min(region.height, size.height), min(size.height, 420)), usable.height)
        let right = usable.maxX - region.maxX - gap, left = region.minX - gap - usable.minX
        let x: CGFloat
        if right >= width {
            x = region.maxX + gap
        } else if left >= width {
            x = region.minX - gap - width
        } else {
            x = right >= left ? usable.maxX - width : usable.minX
        }
        let y = min(max(region.minY, usable.minY), usable.maxY - height)
        var frame = CGRect(x: x, y: y, width: width, height: height)
        if let toolbar, frame.overlaps(toolbar) {
            let above = toolbar.minY - gap - usable.minY, below = usable.maxY - toolbar.maxY - gap
            if max(above, below) >= smallestHeight {
                frame.size.height = min(height, max(above, below))
                frame.origin.y = above >= below
                    ? max(usable.minY, min(y, toolbar.minY - gap - frame.height)) : toolbar.maxY + gap
            }
        }
        return frame
    }
}
