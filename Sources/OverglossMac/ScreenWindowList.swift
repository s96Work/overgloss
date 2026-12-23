import AppKit
import OverglossCore

/// Other apps' windows: where they are and whose they are. Titles are never read.
public enum ScreenWindowList {
    /// Front first, without our own windows, the Dock and the desktop.
    @MainActor
    public static func windows() -> [ScreenWindow] {
        var apps: [Int32: String] = [:]
        return windows(knownApps: &apps)
    }

    /// Works on any thread. `apps` remembers whose process is whose, for callers that ask again and again.
    static func windows(knownApps apps: inout [Int32: String]) -> [ScreenWindow] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
        CGGetActiveDisplayList(32, &ids, &count)
        let displays = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
        let list = info as? [[String: Any]] ?? []
        // macOS gives the number of a process that ended to a new one, which can be another app with another rule.
        let running = Set(list.compactMap { $0[kCGWindowOwnerPID as String] as? Int32 })
        apps = apps.filter { running.contains($0.key) }
        return parse(
            list, displays: displays, mainHeight: CGDisplayBounds(CGMainDisplayID()).height,
            ourselves: ProcessInfo.processInfo.processIdentifier
        ) { process in
            if let known = apps[process] { return known }
            let app = NSRunningApplication(processIdentifier: process)?.bundleIdentifier
            // An app that is just starting has no name yet, so ask again next time.
            if let app { apps[process] = app }
            return app
        }
    }

    /// The parts of one display's picture that belong to these windows.
    static func areas(_ windows: [ScreenWindow], on display: DisplayGeometry) -> [AppArea] {
        windows.filter { $0.frame.intersects(display.frame) }
            .map { AppArea(frame: display.pixels(fromGlobal: $0.frame), app: $0.app, isSystem: $0.isSystem) }
    }

    /// `displays` and the windows count from the top left of the main display, as Quartz does.
    static func parse(
        _ info: [[String: Any]], displays: [CGRect], mainHeight: CGFloat, ourselves: Int32, app: (Int32) -> String?
    ) -> [ScreenWindow] {
        info.compactMap { window in
            guard let id = window[kCGWindowNumber as String] as? UInt32,
                let process = window[kCGWindowOwnerPID as String] as? Int32, process != ourselves,
                (window[kCGWindowOwnerName as String] as? String) != "Dock",
                let layer = window[kCGWindowLayer as String] as? Int, layer >= 0,
                (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                let place = window[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: place as CFDictionary)
            else { return nil }
            // Invisible sheets of glass over a whole display.
            if layer > 0, displays.contains(where: { frame.contains($0.insetBy(dx: 1, dy: 1)) }) { return nil }
            return ScreenWindow(
                id: id, frame: flipped(frame, mainHeight: mainHeight), app: app(process), isNormal: layer == 0,
                canBePicked: canBePicked(layer),
                isSystem: isInMenuBar(frame, layer, displays) || (window[kCGWindowOwnerName as String] as? String) == "Window Server")
        }
    }

    /// The menu bar itself and the icons in it: a thin strip at the top of a display. A menu bar app's own little
    /// window can be on the same level, but it hangs below.
    private static func isInMenuBar(_ frame: CGRect, _ layer: Int, _ displays: [CGRect]) -> Bool {
        guard [CGWindowLevelKey.mainMenuWindow, .statusWindow].contains(where: { Int(CGWindowLevelForKey($0)) == layer }) else { return false }
        return frame.height <= 50 && displays.contains { abs(frame.minY - $0.minY) < 6 && $0.intersects(frame) }
    }

    /// Windows, floating panels, dialogs and open menus. Not the menu bar, its icons and tooltips.
    private static func canBePicked(_ layer: Int) -> Bool {
        layer <= Int(CGWindowLevelForKey(.popUpMenuWindow))
            && ![.dockWindow, .mainMenuWindow, .statusWindow].map({ Int(CGWindowLevelForKey($0)) }).contains(layer)
    }

    /// From Quartz's top left origin to AppKit's bottom left one. Works both ways.
    static func flipped(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
