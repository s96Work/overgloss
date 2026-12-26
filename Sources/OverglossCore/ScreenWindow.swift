import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A window of some app. Never its title.
public struct ScreenWindow: Sendable, Equatable, Identifiable {
    public let id: UInt32
    /// In global points, origin bottom left.
    public let frame: CGRect
    /// The bundle identifier, when the app has one.
    public let app: String?
    /// A document or dialog, rather than a menu or a floating bar.
    public let isNormal: Bool
    /// Not the menu bar and the like, whose text can be read but which nobody would call a window.
    public let canBePicked: Bool
    /// The menu bar, an icon in it, or something macOS itself draws. It holds no app's content.
    public let isSystem: Bool

    public init(id: UInt32, frame: CGRect, app: String?, isNormal: Bool = true, canBePicked: Bool = true, isSystem: Bool = false) {
        self.id = id
        self.frame = frame
        self.app = app
        self.isNormal = isNormal
        self.canBePicked = canBePicked
        self.isSystem = isSystem
    }
}

/// Finds the window the user means. All lists are ordered front first.
public enum WindowPicker {
    /// Smaller ones are shadows, handles and the like.
    static let smallest = CGSize(width: 40, height: 24)

    /// The windows worth offering on these displays.
    public static func choices(_ windows: [ScreenWindow], on displays: [DisplayGeometry]) -> [ScreenWindow] {
        windows.filter { window in
            window.canBePicked && window.frame.width >= smallest.width && window.frame.height >= smallest.height
                && displays.contains { display in
                    let seen = window.frame.intersection(display.frame)
                    return !seen.isNull && seen.width >= smallest.width && seen.height >= smallest.height
                }
        }
    }

    public static func window(at point: CGPoint, in windows: [ScreenWindow]) -> ScreenWindow? {
        windows.first { $0.frame.minX <= point.x && point.x < $0.frame.maxX && $0.frame.minY <= point.y && point.y < $0.frame.maxY }
    }

    /// The next one behind the current one, or the frontmost again after the last.
    public static func next(
        after current: UInt32?, forward: Bool = true, in windows: [ScreenWindow]
    ) -> ScreenWindow? {
        guard !windows.isEmpty else { return nil }
        guard let index = windows.firstIndex(where: { $0.id == current }) else {
            return forward ? windows.first : windows.last
        }
        return windows[(index + (forward ? 1 : windows.count - 1)) % windows.count]
    }

    /// The window the user is working in: the first normal one of the active app, or simply the first.
    public static func front(of app: String?, in windows: [ScreenWindow]) -> ScreenWindow? {
        let normal = windows.filter(\.isNormal)
        return normal.first { app != nil && $0.app == app } ?? normal.first
    }

    /// True when another window hides a part, so that a crop of the screen would show both.
    public static func isCovered(_ window: ScreenWindow, in windows: [ScreenWindow]) -> Bool {
        windows.prefix { $0.id != window.id }.contains { $0.frame.overlaps(window.frame) }
    }

    /// True when a part lies outside all displays.
    public static func isCutOff(_ window: ScreenWindow, on displays: [DisplayGeometry]) -> Bool {
        let seen = displays.reduce(0) { $0 + $1.frame.intersection(window.frame).area }
        return seen < window.frame.area - 1
    }
}

/// The part of a picture that belongs to one app.
public struct AppArea: Sendable, Equatable {
    /// In the picture's pixels.
    public let frame: CGRect
    public let app: String?
    /// See `ScreenWindow.isSystem`.
    public let isSystem: Bool
    /// The window's number, when it is known. Two windows of one app can be in the same place.
    public let id: UInt32?

    public init(frame: CGRect, app: String?, isSystem: Bool = false, id: UInt32? = nil) {
        self.frame = frame
        self.app = app
        self.isSystem = isSystem
        self.id = id
    }

    /// The windows at `box`, front first. What macOS draws itself doesn't count. While this stays the same, no
    /// window came, went or moved there.
    static func all(at box: CGRect, in areas: [AppArea]) -> [AppArea] {
        areas.filter { !$0.isSystem && $0.frame.overlaps(box) }
    }

    /// Those a reader sees: down to the one that fills all of `box`, as long as it isn't a transparent one. macOS
    /// doesn't say which are.
    static func seen(at box: CGRect, in areas: [AppArea]) -> [AppArea] {
        let all = all(at: box, in: areas)
        return Array(all.prefix((all.firstIndex { $0.frame.encloses(box) } ?? all.count - 1) + 1))
    }

    /// Whether a window in front hides the rest of one of these lines. Half a sentence makes no sense in another
    /// language, and its translation would grow over that window.
    static func cuts(_ block: TextBlock, in areas: [AppArea]) -> Bool { block.lines.contains { cuts($0, in: areas) } }

    static func cuts(_ line: TextLine, in areas: [AppArea]) -> Bool {
        let box = line.box, middle = CGPoint(x: box.midX, y: box.midY)
        guard let own = areas.firstIndex(where: { !$0.isSystem && $0.frame.contains(middle) }) else { return false }
        // The reader leaves out a letter that it sees less than half of, so the line can end that far from the window.
        let letter = min(box.width, box.height), near = letter * 0.5, behind = areas[own].frame
        return areas[..<own].contains { front in
            guard !front.isSystem else { return false }
            let frame = front.frame
            if line.isVertical {
                guard frame.minX < box.midX, box.midX < frame.maxX else { return false }
                return abs(frame.minY - box.maxY) < near && behind.maxY > frame.minY + letter
                    || abs(frame.maxY - box.minY) < near && behind.minY < frame.maxY - letter
            }
            guard frame.minY < box.midY, box.midY < frame.maxY else { return false }
            return abs(frame.minX - box.maxX) < near && behind.maxX > frame.minX + letter
                || abs(frame.maxX - box.minX) < near && behind.minX < frame.maxX - letter
        }
    }
}

extension CapturedImage {
    /// The app under the middle of `box`, which is in the picture's pixels.
    public func app(at box: CGRect) -> String? {
        let point = CGPoint(x: box.midX, y: box.midY)
        return windows.first {
            $0.frame.minX <= point.x && point.x < $0.frame.maxX && $0.frame.minY <= point.y && point.y < $0.frame.maxY
        }?.app
    }

    /// The app that takes more than half of the picture.
    public var mainApp: String? {
        guard !windows.isEmpty else { return nil }
        var counts: [String: Int] = [:]
        let steps = 7
        for index in 0..<(steps * steps) {
            let point = CGRect(
                x: size.width * (CGFloat(index % steps) + 0.5) / CGFloat(steps),
                y: size.height * (CGFloat(index / steps) + 0.5) / CGFloat(steps), width: 0, height: 0)
            if let app = app(at: point) { counts[app, default: 0] += 1 }
        }
        return counts.first { $0.value * 2 > steps * steps }?.key
    }
}
