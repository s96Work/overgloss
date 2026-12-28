import OCRTesseract
import OverglossCore
import SwiftUI

extension ReadingLevel {
    /// Next to a language's name. Nothing for the ones that work well.
    var badge: String? { self == .beta ? tr("Beta") : nil }
}

/// A language in the list of those to read.
struct ReadingLabel: View {
    let language: LanguageTag
    /// Nil when Vision reads it.
    let level: ReadingLevel?

    var body: some View {
        HStack(spacing: 5) {
            Text(language.displayName())
            if let badge = level?.badge {
                Text(badge).font(.caption2).foregroundStyle(.secondary)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.tertiary))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the badge means, and what is missing.
struct ReadingLevelNote: View {
    private var text: String {
        var parts: [String] = []
        if ReadingCatalog.offered.contains(where: { $0.level == .beta }) { parts.append(tr("Beta: it works, but expect some wrong letters and numbers.")) }
        let missing = ReadingCatalog.measured.filter { $0.level == .notYet }.map { $0.language.displayName() }
        if !missing.isEmpty { parts.append(tr("Not yet: \(missing.formatted(.list(type: .and).locale(InterfaceLanguage.current.locale))).")) }
        return parts.joined(separator: " ")
    }

    var body: some View {
        if !text.isEmpty { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }
}

/// The data for reading one language, with its state and what can be done with it.
struct ReadingRow: View {
    let reading: ReadingLibrary
    let entry: ReadingLanguage

    private var state: DownloadState { reading.state(of: entry) }
    private var name: String { entry.language.displayName() }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Read \(name), \(ByteText.short(reading.bytes(of: entry)))"))
                    Text(state.text).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                buttons
            }
            if case .downloading(let received, let total) = state {
                ProgressView(value: Double(received), total: Double(max(total, received, 1)))
                    .accessibilityLabel(tr("Download for reading \(name)"))
            }
            if let problem {
                Label(problem.message(for: tr("Reading \(name)")), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var problem: DownloadProblem? {
        switch state {
        case .paused(_, _, let problem): problem
        case .failed(let problem): problem
        default: nil
        }
    }

    @ViewBuilder private var buttons: some View {
        switch state {
        case .notDownloaded:
            Button(tr("Download")) { reading.download(entry) }.accessibilityLabel(tr("Download the data for reading \(name)"))
        case .downloading:
            Button(tr("Pause")) { reading.pause(entry) }.accessibilityLabel(tr("Pause the download for reading \(name)"))
        case .checking:
            ProgressView().controlSize(.small).accessibilityLabel(tr("Checking the data for reading \(name)"))
        case .paused:
            Button(tr("Resume")) { reading.download(entry) }.accessibilityLabel(tr("Resume the download for reading \(name)"))
            Button(tr("Delete"), role: .destructive) { Task { await reading.remove(entry) } }
                .accessibilityLabel(tr("Delete the data for reading \(name)"))
        case .failed:
            Button(tr("Try Again")) { reading.download(entry) }.accessibilityLabel(tr("Try the download for reading \(name) again"))
        case .ready:
            Button(tr("Remove")) { Task { await reading.remove(entry) } }.accessibilityLabel(tr("Remove the data for reading \(name)"))
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
        }
    }
}

/// The small window behind the overlay's Download button, when the data for reading is what's missing.
struct ReadingDownloadView: View {
    let reading: ReadingLibrary
    let entry: ReadingLanguage
    let finished: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Read \(entry.language.displayName())")).font(.headline)
            Text(tr("The data is downloaded once, from raw.githubusercontent.com. Reading then works without a connection."))
                .fixedSize(horizontal: false, vertical: true)
            ReadingRow(reading: reading, entry: entry)
            HStack {
                Spacer()
                Button(tr("Close")) { finished(false) }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear { reading.download(entry) }
        .onChange(of: reading.state(of: entry), initial: true) { _, state in
            if state == .ready { finished(true) }
        }
    }
}
