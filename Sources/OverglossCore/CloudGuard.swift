import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Why a capture stays on the Mac although the user chose a cloud engine.
public enum CloudSkip: Sendable, Equatable {
    /// A window of this app is in the picture, and its text is never sent.
    case app(String)
    /// Nobody knows whose windows are in the picture.
    case unknownWindows

    public var logCode: String {
        switch self {
        case .app: "cloud.app"
        case .unknownWindows: "cloud.windows"
        }
    }
}

/// Decides whether a capture may go to a cloud engine. When in doubt, it may not.
public enum CloudGuard {
    /// Nil when it may. Looks at every window in the picture, also at covered ones: nobody knows whether
    /// the one in front can be seen through.
    public static func reasonToStay(_ images: [CapturedImage], neverSend: [String]) -> CloudSkip? {
        guard !images.isEmpty else { return .unknownWindows }
        var isUnknown = false
        for image in images {
            // The list also has the windows next to a selected area. Without any, it isn't known at all.
            if image.windows.isEmpty { isUnknown = true }
            let bounds = CGRect(origin: .zero, size: image.size)
            for window in image.windows where !window.isSystem && window.frame.overlaps(bounds) {
                guard let app = window.app else {
                    isUnknown = true
                    continue
                }
                if neverSend.contains(app) || isPasswordManager(app) { return .app(app) }
            }
        }
        return isUnknown ? .unknownWindows : nil
    }

    /// By the app's identifier. These can't be taken off the list. Names instead of a list of identifiers,
    /// because makers change those with new versions.
    public static func isPasswordManager(_ app: String) -> Bool {
        let app = app.lowercased()
        return names.contains { app.contains($0) }
    }

    private static let names = [
        // macOS: Passwords, Keychain Access, and the window that asks for a password.
        "com.apple.passwords", "com.apple.keychainaccess", "com.apple.securityagent", "com.apple.localauthentication",
        "1password", "onepassword", "bitwarden", "keepass", "macpass", "strongbox", "lastpass", "dashlane", "enpass", "nordpass",
        "proton.pass", "protonpass", "keepermac", "keepersecurity", "roboform", "outercorner", "buttercup",
        "password-manager", "passwordmanager", "authenticator",
    ]
}
