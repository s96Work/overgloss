import CoreGraphics
import Foundation

/// Where other apps' windows are, so that text is only seen together with text of its own window.
/// Only positions and the owning program are read, never titles.
enum WindowList {
    /// Front first, in the display's pixels.
    static func frames(on display: CGDirectDisplayID, scale: CGFloat) -> [CGRect] {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return frames(
            all, bounds: CGDisplayBounds(display), scale: scale, ourselves: ProcessInfo.processInfo.processIdentifier)
    }

    static func frames(_ info: [[String: Any]], bounds: CGRect, scale: CGFloat, ourselves: Int32) -> [CGRect] {
        info.compactMap { window in
            guard (window[kCGWindowOwnerPID as String] as? Int32) != ourselves,
                (window[kCGWindowOwnerName as String] as? String) != "Dock",
                let layer = window[kCGWindowLayer as String] as? Int, layer >= 0,
                (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                let place = window[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: place as CFDictionary), frame.intersects(bounds)
            else { return nil }
            // Invisible sheets of glass over the whole display, such as the Dock's.
            if layer > 0, frame.contains(bounds.insetBy(dx: 1, dy: 1)) { return nil }
            return CGRect(
                x: (frame.minX - bounds.minX) * scale, y: (frame.minY - bounds.minY) * scale,
                width: frame.width * scale, height: frame.height * scale)
        }
    }
}
