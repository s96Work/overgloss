import AppKit
import CoreGraphics
import Foundation
import OverglossCore
import ScreenCaptureKit

/// Takes pictures of the displays with ScreenCaptureKit. Our own windows are left out.
public struct ScreenCaptureService: ScreenCapturing {
    public init() {}

    public func snapshot(_ target: CaptureTarget) async throws -> [CapturedImage] {
        guard ScreenPermission.isGranted else { throw OverglossError.permissionMissing }
        do {
            return try await Self.capture(target)
        } catch let error as SCStreamError where error.code == .userDeclined {
            throw OverglossError.permissionMissing
        } catch {
            throw OverglossError.wrapping(error, as: .captureFailed)
        }
    }

    private static func capture(_ target: CaptureTarget) async throws -> [CapturedImage] {
        if case .window(let window) = target { return [try await picture(of: window)] }
        let (frames, visible) = await MainActor.run { (DisplayList.frames(), DisplayList.visibleFrames()) }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ourselves = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        var images: [CapturedImage] = []
        for display in content.displays {
            if case .display(let wanted) = target, wanted != display.displayID { continue }
            guard let frame = frames[display.displayID] else { continue }
            try Task.checkCancellation()
            let filter = SCContentFilter(display: display, excludingApplications: ourselves, exceptingWindows: [])
            let scale = CGFloat(filter.pointPixelScale)
            let configuration = SCStreamConfiguration()
            configuration.width = Int((frame.width * scale).rounded())
            configuration.height = Int((frame.height * scale).rounded())
            configuration.showsCursor = false
            configuration.captureResolution = .best
            configuration.colorSpaceName = CGColorSpace.sRGB
            // Looked up right before the picture, so that both show the same moment. And once more after it, because a
            // notification can have come in between.
            let before = await MainActor.run { ScreenWindowList.moment() }
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            let seen = before.until(await MainActor.run { ScreenWindowList.moment() })
            let geometry = DisplayGeometry(id: display.displayID, frame: frame, scale: scale)
            let dock = visible[display.displayID].flatMap { geometry.dock(visible: $0) }
            images.append(
                CapturedImage(
                    source: CGImagePixels(image), placement: ImagePlacement(display: geometry),
                    windows: ScreenWindowList.areas(seen.windows, on: geometry), others: ScreenWindowList.areas(seen.others, on: geometry), dock: dock))
        }
        guard !images.isEmpty else { throw OverglossError.captureFailed }
        return images
    }

    // MARK: - One window

    private static func picture(of window: ScreenWindow) async throws -> CapturedImage {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let match = content.windows.first(where: { $0.windowID == window.id }) else { throw OverglossError.noWindow }
        return try await picture(of: SCContentFilter(desktopIndependentWindow: match), at: match.frame, app: window.app)
    }

    /// What the user picked in Apple's own picker.
    static func picture(of picked: PickedContent) async throws -> CapturedImage {
        let filter = picked.filter
        if let window = filter.includedWindows.first {
            return try await picture(of: filter, at: window.frame, app: window.owningApplication?.bundleIdentifier)
        }
        return try await picture(of: filter, at: filter.includedDisplays.first?.frame ?? filter.contentRect, app: nil)
    }

    /// `place` counts from the top left of the main display, as Quartz does. The part of a window
    /// outside its display is left out, since nothing could be shown there.
    private static func picture(of filter: SCContentFilter, at place: CGRect, app: String?) async throws -> CapturedImage {
        let frames = await MainActor.run { DisplayList.frames() }
        let frame = ScreenWindowList.flipped(place, mainHeight: CGDisplayBounds(CGMainDisplayID()).height)
        func shared(_ display: CGRect) -> CGFloat {
            let part = display.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let home = frames.max(by: { shared($0.value) < shared($1.value) }), shared(home.value) > 0 else {
            throw OverglossError.noWindow
        }
        let display = DisplayGeometry(id: home.key, frame: home.value, scale: CGFloat(filter.pointPixelScale))
        let pixels = display.pixels(fromGlobal: frame)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(pixels.width.rounded())
        configuration.height = Int(pixels.height.rounded())
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.ignoreShadowsSingleWindow = true
        let image = CGImagePixels(
            try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration))
        let whole = CapturedImage(
            source: image, placement: ImagePlacement(display: display, origin: pixels.origin),
            windows: [AppArea(frame: CGRect(origin: .zero, size: image.size), app: app)])
        let seen = CGRect(origin: .zero, size: display.pixelSize).offsetBy(dx: -pixels.minX, dy: -pixels.minY)
            .intersection(CGRect(origin: .zero, size: image.size)).integral
        guard let part = whole.cropped(to: seen) else { throw OverglossError.captureFailed }
        return part
    }
}

/// Where the displays are, in global points with the origin at the bottom left.
@MainActor
public enum DisplayList {
    public static func frames() -> [CGDirectDisplayID: CGRect] {
        Dictionary(
            NSScreen.screens.compactMap { screen in screen.displayNumber.map { ($0, screen.frame) } },
            uniquingKeysWith: { first, _ in first })
    }

    /// Without the menu bar and the Dock.
    static func visibleFrames() -> [CGDirectDisplayID: CGRect] {
        Dictionary(
            NSScreen.screens.compactMap { screen in screen.displayNumber.map { ($0, screen.visibleFrame) } },
            uniquingKeysWith: { first, _ in first })
    }

    public static func screen(_ id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayNumber == id }
    }

    public static var underPointer: CGDirectDisplayID? {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        return screen?.displayNumber
    }
}

extension NSScreen {
    public var displayNumber: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

/// The Screen Recording permission, the only one the app asks for.
public enum ScreenPermission {
    public static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system's question the first time. Later calls do nothing visible,
    /// so always offer the way to System Settings as well.
    @discardableResult
    public static func request() -> Bool { CGRequestScreenCaptureAccess() }

    @MainActor
    public static func openSettings() {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
