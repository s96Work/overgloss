import AppKit
import OverglossCore

/// Other apps' windows: where they are and whose they are. Titles are never read.
public enum ScreenWindowList {
    /// Front first, without our own windows, the Dock, the menu bar and the desktop.
    @MainActor
    public static func windows() -> [ScreenWindow] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let displays = DisplayList.frames().keys.map { CGDisplayBounds($0) }
        var apps: [Int32: String?] = [:]
        return parse(
            info as? [[String: Any]] ?? [], displays: displays, mainHeight: CGDisplayBounds(CGMainDisplayID()).height,
            ourselves: ProcessInfo.processInfo.processIdentifier
        ) { process in
            if let known = apps[process] { return known }
            let app = NSRunningApplication(processIdentifier: process)?.bundleIdentifier
            apps[process] = app
            return app
        }
    }

    /// `displays` and the windows count from the top left of the main display, as Quartz does.
    static func parse(
        _ info: [[String: Any]], displays: [CGRect], mainHeight: CGFloat, ourselves: Int32, app: (Int32) -> String?
    ) -> [ScreenWindow] {
        info.compactMap { window in
            guard let id = window[kCGWindowNumber as String] as? UInt32,
                let process = window[kCGWindowOwnerPID as String] as? Int32, process != ourselves,
                let layer = window[kCGWindowLayer as String] as? Int, isUseful(layer),
                (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                let place = window[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: place as CFDictionary)
            else { return nil }
            // Invisible sheets of glass over a whole display.
            if layer > 0, displays.contains(where: { frame.contains($0.insetBy(dx: 1, dy: 1)) }) { return nil }
            return ScreenWindow(
                id: id, frame: flipped(frame, mainHeight: mainHeight), app: app(process), isNormal: layer == 0)
        }
    }

    /// Windows, floating panels, dialogs and open menus. Not the Dock, the menu bar and its icons.
    private static func isUseful(_ layer: Int) -> Bool {
        layer >= 0 && layer <= Int(CGWindowLevelForKey(.popUpMenuWindow))
            && ![.dockWindow, .mainMenuWindow, .statusWindow].map({ Int(CGWindowLevelForKey($0)) }).contains(layer)
    }

    /// From Quartz's top left origin to AppKit's bottom left one. Works both ways.
    static func flipped(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
