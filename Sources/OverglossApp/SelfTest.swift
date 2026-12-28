import EngineApple
import Foundation
import OverglossCore
import OverglossMac

/// Runs the whole path on our own sample pictures, without a window or a permission:
/// `Overgloss.app/Contents/MacOS/Overgloss --self-test`. It prints only counts and codes.
@MainActor
enum SelfTest {
    static func run() async -> Bool {
        let engine = AppleEngine()
        let log = DiagnosticsLog()
        print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        print("sandboxed: \(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil)")
        print("interface: \(InterfaceLanguage.current.rawValue)")
        print("screen recording: \(ScreenPermission.isGranted)")
        var passed = true
        for (sample, target) in [(SampleText.all[0], LanguageTag.english), (SampleText.all[1], .korean)] {
            guard let image = SampleImage.make(sample) else { return false }
            let coordinator = AppModel.makeCoordinator(engine: engine, recognizer: VisionTextRecognizer(), log: log)
            let preferences = LanguagePreferences(target: target, reads: [sample.language])
            var last: JobSnapshot?
            for await snapshot in await coordinator.start(preferences: preferences, capture: { [image] }) {
                last = snapshot
            }
            let blocks = last?.blocks ?? []
            let isRightLanguage = blocks.contains { $0.block.source.language?.isSameLanguage(as: sample.language) == true }
            let read = blocks.flatMap(\.block.lines).count
            passed = passed && isRightLanguage && read >= sample.lines.count - 1
            print(
                "\(sample.language.bcp47) to \(target.bcp47): lines \(read) of \(sample.lines.count), blocks \(blocks.count), "
                    + "translated \(blocks.count { $0.translation != nil }), problem \(last?.problem?.logCode ?? "none")")
        }
        if await !keychain() { passed = false }
        print(passed ? "self-test passed" : "self-test FAILED")
        return passed
    }

    /// Whether the signed, sandboxed app may keep a key: a throwaway one, under a name of its own. macOS never asks
    /// about an item the app has just made; if it did, nobody would answer here, so there is a time limit.
    private static func keychain() async -> Bool {
        let store = KeychainStore(service: "app.overgloss.mac.self-test")
        let letters = "sk-" + "ant-" + "self-test-" + String(repeating: "x", count: 20)
        let (results, output) = AsyncStream.makeStream(of: String.self)
        Task.detached {
            do {
                try store.save(CloudKey(pasted: letters))
                let isSame = try store.read()?.use { $0 == letters } == true
                try store.remove()
                output.yield(isSame && !store.hasKey() ? "works" : "lost the key")
            } catch { output.yield("refused") }
        }
        Task.detached {
            try? await Task.sleep(for: .seconds(20))
            output.yield("no answer")
        }
        var result = "no answer"
        for await first in results {
            result = first
            break
        }
        print("keychain: \(result)")
        return result == "works"
    }
}
