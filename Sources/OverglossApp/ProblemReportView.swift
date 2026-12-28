import OverglossCore
import OverglossMac
import SwiftUI

/// Shows the whole report before anything is copied. Overgloss itself sends nothing: the person copies the text
/// and opens the page in the browser.
struct ProblemReportView: View {
    let text: String
    @State private var isCopied = false
    @Environment(\.dismiss) private var dismiss

    /// The page for a new issue. Fixed, and without any part of the report in the address.
    static let page = "https://github.com/s96Work/overgloss/issues/new/choose"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Report a Problem")).font(.headline)
            Text(tr("Copy this report and paste it into a new issue on GitHub. Add what you did, what happened, and what you expected. Issues are public, so leave out private text and pictures of it."))
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel(tr("The report"))
            Text(tr("Versions, times, counts and error codes. No text from your screen. Overgloss sends nothing by itself."))
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                if let page = URL(string: Self.page) {
                    Link(tr("New Issue on GitHub"), destination: page)
                }
                Spacer()
                Button(tr("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isCopied ? tr("Copied") : tr("Copy")) { isCopied = LocalPasteboard.copy(text) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }
}
