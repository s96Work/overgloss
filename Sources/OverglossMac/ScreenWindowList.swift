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

    /// What was on the screen at one moment.
    struct Moment: Sendable {
        var windows: [ScreenWindow]
        /// See `CapturedImage.others`.
        var others: [ScreenWindow]

        /// With everything that is new or somewhere else in `later`, for a picture that was taken in between.
        func until(_ later: Moment) -> Moment {
            let known = windows + others
            return Moment(windows: windows, others: others + (later.windows + later.others).filter { !known.contains($0) })
        }
    }

    /// With the windows that only the cloud guard has to know about.
    @MainActor
    static func moment() -> Moment {
        // Unlike the list for picking, this one has what lies on the desktop.
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return Moment(windows: windows(), others: others(info, displays: displays(), mainHeight: mainHeight, ourselves: ourselves, app: bundle))
    }

    private static func displays() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
        CGGetActiveDisplayList(32, &ids, &count)
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
    private static var mainHeight: CGFloat { CGDisplayBounds(CGMainDisplayID()).height }
    private static var ourselves: Int32 { ProcessInfo.processInfo.processIdentifier }
    private static func bundle(_ process: Int32) -> String? { NSRunningApplication(processIdentifier: process)?.bundleIdentifier }

    /// Works on any thread. `apps` remembers whose process is whose, for callers that ask again and again.
    static func windows(knownApps apps: inout [Int32: String]) -> [ScreenWindow] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let list = info as? [[String: Any]] ?? []
        // macOS gives the number of a process that ended to a new one, which can be another app with another rule.
        let running = Set(list.compactMap { $0[kCGWindowOwnerPID as String] as? Int32 })
        apps = apps.filter { running.contains($0.key) }
        return parse(
            list, displays: displays(), mainHeight: mainHeight, ourselves: ourselves
        ) { process in
            if let known = apps[process] { return known }
            let app = bundle(process)
            // An app that is just starting has no name yet, so ask again next time.
            if let app { apps[process] = app }
            return app
        }
    }

    /// The parts of one display's picture that belong to these windows.
    static func areas(_ windows: [ScreenWindow], on display: DisplayGeometry) -> [AppArea] {
        windows.filter { $0.frame.intersects(display.frame) }
            .map { AppArea(frame: display.pixels(fromGlobal: $0.frame), app: $0.app, isSystem: $0.isSystem, id: $0.id) }
    }

    /// `displays` and the windows count from the top left of the main display, as Quartz does.
    static func parse(
        _ info: [[String: Any]], displays: [CGRect], mainHeight: CGFloat, ourselves: Int32, app: (Int32) -> String?
    ) -> [ScreenWindow] {
        info.compactMap { window in
            guard let raw = Raw(window, ourselves: ourselves), raw.layer >= 0, !raw.isGlass(displays) else { return nil }
            return ScreenWindow(
                id: raw.id, frame: flipped(raw.frame, mainHeight: mainHeight), app: app(raw.process), isNormal: raw.layer == 0,
                canBePicked: canBePicked(raw.layer), isSystem: isInMenuBar(raw.frame, raw.layer, displays) || raw.isWindowServer)
        }
    }

    /// What `parse` leaves out although it can show an app's text: sheets over a whole display, for example with a
    /// notification in a corner, and Notification Center's widgets on the desktop.
    static func others(
        _ info: [[String: Any]], displays: [CGRect], mainHeight: CGFloat, ourselves: Int32, app: (Int32) -> String?
    ) -> [ScreenWindow] {
        let all = info.compactMap { Raw($0, ourselves: ourselves) }
        let normal = all.filter { $0.layer == 0 }
        return all.compactMap { raw in
            guard !raw.isWindowServer else { return nil }
            if raw.layer < 0 {
                // Everything else down there is the desktop itself. A widget behind a window can't be read.
                guard app(raw.process) == CloudGuard.notifications, !normal.contains(where: { $0.frame.contains(raw.frame) }) else { return nil }
            } else if !raw.isGlass(displays) {
                return nil
            }
            return ScreenWindow(id: raw.id, frame: flipped(raw.frame, mainHeight: mainHeight), app: app(raw.process), isNormal: false, canBePicked: false)
        }
    }

    /// A window as macOS describes it. Nil for our own, the Dock's and invisible ones.
    private struct Raw {
        let id: UInt32
        let process: Int32
        let layer: Int
        let frame: CGRect
        let isWindowServer: Bool

        init?(_ window: [String: Any], ourselves: Int32) {
            guard let id = window[kCGWindowNumber as String] as? UInt32,
                let process = window[kCGWindowOwnerPID as String] as? Int32, process != ourselves,
                let layer = window[kCGWindowLayer as String] as? Int,
                (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                let place = window[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: place as CFDictionary)
            else { return nil }
            let owner = window[kCGWindowOwnerName as String] as? String
            guard owner != "Dock" else { return nil }
            self.id = id
            self.process = process
            self.layer = layer
            self.frame = frame
            isWindowServer = owner == "Window Server"
        }

        /// A sheet over a whole display, mostly an invisible one.
        func isGlass(_ displays: [CGRect]) -> Bool { layer > 0 && displays.contains { frame.contains($0.insetBy(dx: 1, dy: 1)) } }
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
