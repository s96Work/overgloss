import AppKit
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp
@testable import OverglossCore
@testable import OverglossMac

extension WindowTests {
    @Suite("Report a problem", .serialized)
    @MainActor
    struct ProblemReportTests {
        @Test("96: the report names the chip and the system, but not the Mac, its owner or a folder")
        func contents() {
            let log = DiagnosticsLog()
            log.record(.finished(translated: 3, failed: 0, milliseconds: 412))
            log.record(.problem(code: "ocr.empty"))
            let text = MacInfo.report(version: "0.9.0 (1)", events: log.lines).text
            #expect(text.contains("Overgloss 0.9.0 (1)") && text.contains("macOS Version 26") && text.contains("Apple "))
            #expect(text.contains("finished translated=3 failed=0 ms=412") && text.contains("problem code=ocr.empty"))
            for name in [NSUserName(), NSFullUserName(), ProcessInfo.processInfo.hostName, NSHomeDirectory(), "/Users"] where !name.isEmpty {
                #expect(!text.localizedCaseInsensitiveContains(name))
            }
        }

        @Test("96: the page for a new issue is fixed, and takes nothing along")
        func page() throws {
            let page = try #require(URL(string: ProblemReportView.page))
            #expect(page.host() == "github.com" && page.path() == "/s96Work/overgloss/issues/new/choose" && page.query() == nil)
        }

        @Test("96: picture of the report", arguments: [false, true])
        func picture(isDark: Bool) throws {
            let text = ProblemReport(
                version: "0.9.0 (412)", system: "Version 26.1 (Build 25B78)", chip: "Apple M2", memory: 16,
                events: [
                    "2026-01-05T09:12:41Z captured images=1 ms=84", "2026-01-05T09:12:41Z read lines=14 blocks=6 ms=236",
                    "2026-01-05T09:12:42Z first-translation ms=395", "2026-01-05T09:12:42Z finished translated=6 failed=0 ms=702",
                    "2026-01-05T09:14:03Z problem code=ocr.empty",
                ]
            ).text
            let host = NSHostingView(rootView: ProblemReportView(text: text).background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            let image = try render(host, dark: isDark)
            #expect(image.width == 1120 && image.height == 840)
            guard let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("window-report-\(isDark ? "dark" : "light").png"))
        }
    }
}
