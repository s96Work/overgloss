import AppKit

/// Copies text for this Mac only, so Universal Clipboard doesn't send it to other devices.
@MainActor
public enum LocalPasteboard {
    @discardableResult
    public static func copy(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        return pasteboard.setString(text, forType: .string)
    }
}
