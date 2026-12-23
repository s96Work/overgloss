import Testing

@testable import OverglossCore

@Suite("Problem report")
struct ProblemReportTests {
    @Test("96: the report has the versions, the Mac and the events, and nothing else")
    func text() {
        let events: [DiagnosticEvent] = [
            .captured(images: 1, milliseconds: 80), .problem(code: "ocr.empty"),
            .request(host: "huggingface.co", status: 200, milliseconds: 900, bytes: 12),
        ]
        let report = ProblemReport(version: "0.9.0 (412)", system: "Version 26.1", chip: "Apple M2", memory: 16, events: events.map(\.line))
        #expect(
            report.text == """
                Overgloss 0.9.0 (412)
                macOS Version 26.1
                Apple M2, 16 GB

                captured images=1 ms=80
                problem code=ocr.empty
                request host=huggingface.co status=200 ms=900 bytes=12
                """)
        let empty = ProblemReport(version: "0.9.0", system: "Version 26.1", chip: "Apple M2", memory: 16, events: [])
        #expect(empty.text.hasSuffix("No events since Overgloss was opened."))
    }
}
