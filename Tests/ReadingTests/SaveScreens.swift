#if os(macOS)
import Foundation
import OverglossCore
import OverglossMac
import Testing

/// Saves the screens as the Mac draws them, with Vision's answers. With them, everything but Vision can be
/// tuned and measured on Linux: OVERGLOSS_SCREENS=folder/0 swift test --filter ReadingTests.
@Suite("Saving screens", .enabled(if: ProcessInfo.processInfo.environment["OVERGLOSS_SAVE_SCREENS"] != nil))
struct SaveScreens {
    @Test("save this round")
    func save() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["OVERGLOSS_SAVE_SCREENS"]))
        for round in [MacScreens.round] {
            let folder = folder.appendingPathComponent("\(round)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for screen in MacScreens.all(round: round) {
                let source = try #require(screen.pixels)
                let display = DisplayGeometry(id: 1, frame: CGRect(origin: .zero, size: screen.image.size), scale: 1)
                var lines: [TextLine] = []
                let image = CapturedImage(source: source, placement: ImagePlacement(display: display))
                for try await batch in VisionTextRecognizer().recognize(image, hint: [LanguageTag(bcp47: screen.language)]) { lines += batch.added }
                try screen.save(to: folder, vision: lines)
            }
        }
    }
}
#endif
