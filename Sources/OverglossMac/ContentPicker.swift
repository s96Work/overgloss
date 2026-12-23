import AppKit
import OverglossCore
import ScreenCaptureKit

/// ScreenCaptureKit's filters never change once made, but the framework doesn't say so.
struct PickedContent: @unchecked Sendable {
    let filter: SCContentFilter
}

/// Apple's own window picker. The user hands us one window or display there, so it is the way to translate
/// something without the Screen Recording permission.
@MainActor
public final class ContentPicker: NSObject, SCContentSharingPickerObserver {
    public static let shared = ContentPicker()

    private var answer: CheckedContinuation<PickedContent?, any Error>?

    /// Returns nil when the user picked nothing.
    public func pick() async throws -> CapturedImage? {
        finish(.success(nil))
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .singleDisplay]
        configuration.allowsChangingSelectedContent = false
        if let ourselves = Bundle.main.bundleIdentifier { configuration.excludedBundleIDs = [ourselves] }
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        // Inactive again, the picker leaves the menu bar.
        defer {
            picker.remove(self)
            picker.isActive = false
        }
        let picked = try await withCheckedThrowingContinuation { answer in
            self.answer = answer
            picker.present()
        }
        guard let picked else { return nil }
        return try await ScreenCaptureService.picture(of: picked)
    }

    /// Gives up waiting, for example because a shortcut was pressed.
    public func cancel() { finish(.success(nil)) }

    private func finish(_ result: Result<PickedContent?, any Error>) {
        let waiting = answer
        answer = nil
        waiting?.resume(with: result)
    }

    // The system calls these on a thread of its own.

    public nonisolated func contentSharingPicker(
        _ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?
    ) {
        let picked = PickedContent(filter: filter)
        Task { @MainActor in self.finish(.success(picked)) }
    }

    public nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.finish(.success(nil)) }
    }

    public nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor in self.finish(.failure(OverglossError.captureFailed)) }
    }
}
