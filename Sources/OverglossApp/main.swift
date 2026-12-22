import AppKit

if CommandLine.arguments.contains("--self-test") {
    // Reads our own sample picture and exits. Used by the build script and by `make test-mac`.
    Task {
        let passed = await SelfTest.run()
        exit(passed ? 0 : 1)
    }
    RunLoop.main.run()
} else {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
