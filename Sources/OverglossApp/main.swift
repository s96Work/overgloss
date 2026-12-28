import AppKit
import OverglossCore

// What macOS chose from the languages of the app: the user's first one, or the one they gave Overgloss in System Settings.
InterfaceLanguage.use(InterfaceLanguage(preferred: Bundle.main.preferredLocalizations))

if CommandLine.arguments.contains("--self-test") {
    // Reads our own sample picture and exits. Used by the build script and by `make test-mac`.
    Task {
        let passed = await SelfTest.run()
        exit(passed ? 0 : 1)
    }
    RunLoop.main.run()
} else if CommandLine.arguments.contains("--self-test-ai") {
    // The same for the local AI, with the real helper. Used by scripts/test-local-ai.sh.
    NSApplication.shared.setActivationPolicy(.accessory)
    Task {
        let passed = await LocalAISelfTest(usesScreen: CommandLine.arguments.contains("--screen")).run()
        exit(passed ? 0 : 1)
    }
    NSApplication.shared.run()
} else if CommandLine.arguments.contains("--self-test-live") {
    // Live mode over the window of another program. Used by scripts/test-live.sh.
    NSApplication.shared.setActivationPolicy(.accessory)
    Task {
        let passed = await LiveSelfTest().run()
        exit(passed ? 0 : 1)
    }
    NSApplication.shared.run()
} else {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
