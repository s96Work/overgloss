// Spike S3, the part a hosted Mac can check. Its image already allows Screen
// Recording. Two processes: a full-screen app in blue, and our overlay in green.
//   overlay fullscreen SECONDS    an ordinary app that goes full screen
//   overlay                       the overlay and the checks, after a wait that
//                                 lets the other app start and take the focus
import AppKit
import ScreenCaptureKit

setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared

final class Panel: NSPanel {
    var keys: [String] = []
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { keys.append("key \(event.keyCode)") }
    override func flagsChanged(with event: NSEvent) { keys.append("flags \(event.keyCode)") }
    override func cancelOperation(_ sender: Any?) { keys.append("cancel") }
}

if CommandLine.arguments.count > 2 {
    app.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 400),
                          styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
    window.backgroundColor = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
    window.collectionBehavior = [.fullScreenPrimary]
    window.makeKeyAndOrderFront(nil)
    app.activate()
    Task { @MainActor in
        try? await Task.sleep(for: .seconds(1))
        window.toggleFullScreen(nil)
        try? await Task.sleep(for: .seconds(3))
        print("full-screen app: full screen \(window.styleMask.contains(.fullScreen)), active \(app.isActive)")
        try? await Task.sleep(for: .seconds(Double(CommandLine.arguments[2]) ?? 20))
        exit(0)
    }
    app.run()
}

/// Colour in the middle of the main display.
@MainActor func middle(excludingUs: Bool) async throws -> String {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let display = content.displays.first else { return "no display" }
    let us = content.applications.filter { $0.processID == getpid() }
    let filter = SCContentFilter(display: display, excludingApplications: excludingUs ? us : [], exceptingWindows: [])
    let configuration = SCStreamConfiguration()
    configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
    configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
    let start = ContinuousClock.now
    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    let took = ContinuousClock.now - start
    let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
    let p = context.data!.assumingMemoryBound(to: UInt8.self)
    let name = p[1] > 180 && p[2] < 100 ? "GREEN (our overlay)" : p[2] > 180 && p[1] < 100 ? "BLUE (the app)" : "other"
    return "\(name) \(p[0]),\(p[1]),\(p[2]), \(image.width)x\(image.height) at \(filter.pointPixelScale)x, \(took)"
}

@MainActor func check() async {
    try? await Task.sleep(for: .seconds(8))
    let before = NSWorkspace.shared.frontmostApplication
    print("before: our app active \(app.isActive), front app is ours \(before?.processIdentifier == getpid())")
    print("displays \(NSScreen.screens.count), Screen Recording \(CGPreflightScreenCaptureAccess()), Accessibility \(AXIsProcessTrusted())")
    let screen = NSScreen.main!.frame
    let panel = Panel(contentRect: screen.insetBy(dx: screen.width / 4, dy: screen.height / 4),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.backgroundColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.hidesOnDeactivate = false
    for (name, level) in [("floating", NSWindow.Level.floating), ("statusBar", .statusBar), ("screenSaver", .screenSaver)] {
        panel.level = level
        panel.orderFrontRegardless()
        panel.makeKey()
        try? await Task.sleep(for: .seconds(1))
        do {
            print("level \(name): seen \(try await middle(excludingUs: false))")
            print("level \(name), our app excluded: seen \(try await middle(excludingUs: true))")
        } catch { print("capture failed: \(error)") }
    }
    print("panel is key \(panel.isKeyWindow), our app active \(app.isActive), front app unchanged \(NSWorkspace.shared.frontmostApplication?.processIdentifier == before?.processIdentifier)")
    // Typing is simulated, which needs a right that this image grants. A person's
    // keys would arrive the same way, but only a real Mac can prove that.
    for (key, flags) in [(CGKeyCode(53), CGEventFlags()), (58, .maskAlternate)] {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
            event?.flags = down ? flags : []
            event?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
    print("keys the panel got from Esc and Option: \(panel.keys), may post events \(CGPreflightPostEventAccess())")
    panel.ignoresMouseEvents = true
    print("click-through set \(panel.ignoresMouseEvents)")
    exit(0)
}
app.setActivationPolicy(.accessory)
Task { @MainActor in await check() }
app.run()
