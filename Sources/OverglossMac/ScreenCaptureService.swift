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
            // Looked up right before the picture, so that both show the same moment.
            let windows = WindowList.frames(on: display.displayID, scale: scale)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            let geometry = DisplayGeometry(id: display.displayID, frame: frame, scale: scale)
            let dock = visible[display.displayID].flatMap { geometry.dock(visible: $0) }
            images.append(
                CapturedImage(
                    source: CGImagePixels(image), placement: ImagePlacement(display: geometry), windows: windows, dock: dock))
        }
        guard !images.isEmpty else { throw OverglossError.captureFailed }
        return images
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
