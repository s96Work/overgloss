import AppKit
import CoreMedia
import CoreVideo
import OverglossCore
import ScreenCaptureKit

/// Follows one area of a display with ScreenCaptureKit. Our own windows are left out, or nothing is captured at all.
public struct LiveCapture: FrameStreaming {
    /// What ScreenCaptureKit says about one frame. Counts only.
    struct Report: Sendable {
        /// macOS sent a picture. It does so also while nothing changes.
        let hasPicture: Bool
        /// The share of the area that was redrawn, whether it looks different or not.
        let dirty: Double
        /// Only the redrawn part was looked at, and it was the same picture again.
        var isSame = false
        var redrawn: [CGRect] = []
    }

    private let observe: @Sendable (Report) -> Void

    public init() { observe = { _ in } }

    /// For tests.
    init(observe: @escaping @Sendable (Report) -> Void) { self.observe = observe }

    public func frames(of region: DisplayRegion, maxFPS: Int) -> AsyncThrowingStream<LiveFrame, any Error> {
        // Only the newest frame matters.
        let (frames, output) = AsyncThrowingStream.makeStream(
            of: LiveFrame.self, throwing: (any Error).self, bufferingPolicy: .bufferingNewest(1))
        let feed = LiveFeed(region: region, maxFPS: maxFPS, output: output, observe: observe)
        let starting = Task {
            do {
                try await feed.start()
            } catch {
                output.finish(throwing: LiveFeed.problem(error))
            }
        }
        output.onTermination = { _ in
            Task {
                await starting.value
                await feed.stop()
            }
        }
        return frames
    }
}

/// One running stream. Everything but the frames happens in order: `stop` is only called after `start` ended.
private final class LiveFeed: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// Pixel buffers are never written again while somebody holds them.
    private struct Held: @unchecked Sendable { let buffer: CVPixelBuffer }

    private let region: DisplayRegion
    private let output: AsyncThrowingStream<LiveFrame, any Error>.Continuation
    private let observe: @Sendable (LiveCapture.Report) -> Void
    private let queue = DispatchQueue(label: "app.overgloss.mac.live", qos: .userInitiated)
    private var stream: SCStream?
    /// Used on `queue` only.
    private var apps: [Int32: String] = [:]
    private var lastLook: ContinuousClock.Instant?
    /// The whole picture as it was last.
    private var plane: LumaPlane?
    private var pace: FramePace
    /// The newest frame, when it came too soon after the last look. `redrawn` counts from the last look: nil is everything.
    private var waiting: (held: Held, redrawn: [CGRect]?, windows: [AppArea])?
    private var isLookPlanned = false
    private let start = ContinuousClock.now
    /// So many frames a second are asked for, to see at once that another window came. Start value.
    private static let windowFPS = 15
    /// Should macOS ever forget to report a change, we see it after this time.
    private static let longestTrust = Duration.seconds(2)

    init(
        region: DisplayRegion, maxFPS: Int, output: AsyncThrowingStream<LiveFrame, any Error>.Continuation,
        observe: @escaping @Sendable (LiveCapture.Report) -> Void
    ) {
        pace = FramePace(maxFPS: maxFPS, area: CGRect(origin: .zero, size: region.pixels.size))
        self.region = region
        self.output = output
        self.observe = observe
    }

    static func problem(_ error: any Error) -> OverglossError {
        if let error = error as? SCStreamError {
            switch error.code {
            case .userDeclined: return .permissionMissing
            // The user clicked "Stop sharing" in the menu bar.
            case .userStopped: return .cancelled
            default: break
            }
        }
        return .wrapping(error, as: .captureFailed)
    }

    func start() async throws {
        guard ScreenPermission.isGranted else { throw OverglossError.permissionMissing }
        let (display, ourselves) = try await find()
        let filter = SCContentFilter(display: display, excludingApplications: ourselves, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        let scale = region.display.scale, area = region.pixels
        configuration.sourceRect = CGRect(
            x: area.minX / scale, y: area.minY / scale, width: area.width / scale, height: area.height / scale)
        configuration.width = Int(area.width)
        configuration.height = Int(area.height)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(Self.windowFPS))
        // We hold the newest one or two for reading and one that waits, and the system needs some to draw in.
        configuration.queueDepth = 6
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.showsCursor = false
        configuration.capturesAudio = false
        try Task.checkCancellation()
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
    }

    /// The display, and our own app. The overlay is on the screen by now, so macOS knows us; when it doesn't, the
    /// overlay couldn't be left out and would be translated.
    private func find() async throws -> (SCDisplay, [SCRunningApplication]) {
        for attempt in 0..<20 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(100)) }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first(where: { $0.displayID == region.display.id }) else { break }
            let ourselves = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            if !ourselves.isEmpty { return (display, ourselves) }
        }
        throw OverglossError.captureFailed
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        // Fails when it had stopped by itself.
        try? await stream.stopCapture()
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        output.finish(throwing: Self.problem(error))
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        let info = attachments?.first, status = (info?[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:))
        guard status == .complete, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return observe(LiveCapture.Report(hasPicture: false, dirty: 0))
        }
        var rects = (info?[.dirtyRects] as? [NSDictionary])?.compactMap { CGRect(dictionaryRepresentation: $0) }
        if let waiting { rects = waiting.redrawn.flatMap { before in rects.map { before + $0 } } }
        // Looked up now, so that the picture and the windows show the same moment.
        let windows = ScreenWindowList.areas(ScreenWindowList.windows(knownApps: &apps), on: region.display)
            .map {
                AppArea(
                    frame: $0.frame.offsetBy(dx: -region.pixels.minX, dy: -region.pixels.minY), app: $0.app, isSystem: $0.isSystem, id: $0.id)
            }
        waiting = (Held(buffer: buffer), rects, windows)
        lookInTime()
    }

    /// Now, or as soon as the last look is long enough ago.
    private func lookInTime() {
        guard let waiting else { return }
        let wait = pace.wait(at: ContinuousClock.now - start, windows: waiting.windows)
        if wait == .zero { return look() }
        guard !isLookPlanned else { return }
        isLookPlanned = true
        queue.asyncAfter(deadline: .now() + wait / .seconds(1)) { [weak self] in
            self?.isLookPlanned = false
            self?.lookInTime()
        }
    }

    /// Compares the newest frame with the one before, and passes it on when it looks different.
    private func look() {
        guard let (held, rects, windows) = waiting else { return }
        waiting = nil
        let buffer = held.buffer
        let size = region.pixels.size, all = max(1, size.width * size.height)
        let redrawn = min(1, (rects?.reduce(0) { $0 + $1.width * $1.height } ?? all) / all)
        // Reading every pixel is most of the work while nothing happens. macOS redraws small parts all the time.
        let now = ContinuousClock.now, isRecent = lastLook.map { now - $0 < Self.longestTrust } ?? false
        var isSame = false
        if let rects, isRecent, redrawn < 0.5, plane != nil {
            isSame = !refresh(rects, from: buffer)
        } else {
            lastLook = now
            plane = Self.luma(buffer)
        }
        observe(LiveCapture.Report(hasPicture: true, dirty: Double(redrawn), isSame: isSame, redrawn: rects ?? []))
        guard !isSame, let luma = plane else { return }
        let placement = ImagePlacement(display: region.display, origin: region.pixels.origin)
        output.yield(
            LiveFrame(luma: luma, windows: windows) {
                Self.image(held.buffer).map { CapturedImage(source: CGImagePixels($0), placement: placement, windows: windows) }
            })
    }

    /// False when the picture is the same there.
    private func refresh(_ rects: [CGRect], from buffer: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let start = CVPixelBufferGetBaseAddress(buffer) else { return false }
        // Apple doesn't say whether these are points or pixels, so on a Retina display both are looked at.
        let scale = region.display.scale
        let points = scale == 1 ? [] : rects.map { $0.applying(CGAffineTransform(scaleX: scale, y: scale)) }
        let row = CVPixelBufferGetBytesPerRow(buffer), count = row * CVPixelBufferGetHeight(buffer)
        return plane?.refresh(rects + points, bgra: UnsafeRawBufferPointer(start: start, count: count), bytesPerRow: row) ?? false
    }

    private static func luma(_ buffer: CVPixelBuffer) -> LumaPlane? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let start = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(buffer), height = CVPixelBufferGetHeight(buffer)
        return LumaPlane(
            bgra: UnsafeRawBufferPointer(start: start, count: row * height), width: CVPixelBufferGetWidth(buffer),
            height: height, bytesPerRow: row)
    }

    /// A copy, so that the system gets its buffer back.
    static func image(_ buffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let start = CVPixelBufferGetBaseAddress(buffer), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(buffer), height = CVPixelBufferGetHeight(buffer)
        guard let provider = CGDataProvider(data: Data(bytes: start, count: row * height) as CFData) else { return nil }
        return CGImage(
            width: CVPixelBufferGetWidth(buffer), height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
