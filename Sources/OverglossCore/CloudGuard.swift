import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Why a capture stays on the Mac although the user chose a cloud engine.
public enum CloudSkip: Sendable, Equatable {
    /// A window of this app is in the picture, and its text is never sent.
    case app(String)
    /// A notification or a widget is in the picture, and nobody knows what it shows.
    case notification
    /// Nobody knows whose windows are in the picture.
    case unknownWindows

    public var logCode: String {
        switch self {
        case .app: "cloud.app"
        case .notification: "cloud.notification"
        case .unknownWindows: "cloud.windows"
        }
    }
}

/// Whose windows are in the pictures of a capture: all a cloud engine has to know to decide whether text from them may go.
public struct ScreenApps: Sendable, Equatable {
    /// Bundle identifiers, front first.
    let known: [String]
    let hasUnknown: Bool

    /// Looks at every window in the picture, also at covered ones: nobody knows whether the one in front can be seen through.
    public init(_ images: [CapturedImage]) {
        var known: [String] = [], hasUnknown = images.isEmpty
        for image in images {
            // The list also has the windows next to a selected area. Without any, it isn't known at all.
            if image.windows.isEmpty { hasUnknown = true }
            let bounds = CGRect(origin: .zero, size: image.size)
            for window in image.windows + image.others where !window.isSystem && window.frame.overlaps(bounds) {
                // macOS gives an empty name for a program that has none.
                if let app = window.app, !app.isEmpty { known.append(app) } else { hasUnknown = true }
            }
        }
        self.known = known
        self.hasUnknown = hasUnknown
    }
}

/// Decides whether a capture may go to a cloud engine. When in doubt, it may not.
public enum CloudGuard {
    /// Nil when it may.
    public static func reasonToStay(_ apps: ScreenApps, neverSend: [String]) -> CloudSkip? {
        if let app = apps.known.first(where: { isListed($0, in: neverSend) || isPasswordManager($0) }) { return .app(app) }
        // It can show a message, a code or a mail of any app, also of a listed one.
        if apps.known.contains(where: { $0.lowercased() == notifications }) { return .notification }
        return apps.hasUnknown ? .unknownWindows : nil
    }

    public static func reasonToStay(_ images: [CapturedImage], neverSend: [String]) -> CloudSkip? {
        reasonToStay(ScreenApps(images), neverSend: neverSend)
    }

    /// Notification Center: banners, the list that slides in, and widgets, also those on the desktop.
    public static let notifications = "com.apple.notificationcenterui"

    /// Also the app's own helpers and web apps: "com.google.Chrome.app.…" goes with "com.google.Chrome".
    public static func isListed(_ app: String, in list: [String]) -> Bool {
        let app = app.lowercased()
        return list.contains { !$0.isEmpty && (app == $0.lowercased() || app.hasPrefix($0.lowercased() + ".")) }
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
