import EngineApple
import OverglossCore
import SwiftUI
import Translation

/// Where a pair stands after macOS was asked to download it.
enum DownloadOutcome: Equatable {
    case ready
    /// macOS goes on in the background. Asking returns at once while a download runs.
    case running
    case failed

    /// `wasRefused`: the user said no, closed macOS's progress window, or something went wrong.
    init(support: PairSupport, wasRefused: Bool) {
        switch support {
        case .ready: self = .ready
        case .needsDownload: self = wasRefused ? .failed : .running
        case .unsupported: self = .failed
        }
    }
}

extension View {
    /// Asks the system to download `pair` when it is set. macOS shows its own question and progress.
    func languageDownload(
        _ pair: LanguagePair?, finished: @escaping @MainActor (DownloadOutcome) -> Void
    ) -> some View {
        modifier(LanguageDownloadModifier(pair: pair, finished: finished))
    }
}

private struct LanguageDownloadModifier: ViewModifier {
    let pair: LanguagePair?
    let finished: @MainActor (DownloadOutcome) -> Void
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        let finished = finished, pair = pair
        content
            .task(id: pair) {
                guard let pair else {
                    configuration = nil
                    return
                }
                guard let form = await AppleEngine.downloadPair(from: pair.source, to: pair.target) else {
                    finished(.failed)
                    return
                }
                configuration = TranslationSession.Configuration(source: form.source, target: form.target)
            }
            // The session isn't Sendable, so this closure stays off the main actor.
            .translationTask(configuration) { @Sendable session in
                guard let pair else { return }
                let wasRefused: Bool
                do {
                    try await session.prepareTranslation()
                    wasRefused = false
                } catch {
                    wasRefused = true
                }
                // That it returned doesn't mean that the languages are there.
                let support = await AppleEngine().support(from: pair.source, to: pair.target)
                await finished(DownloadOutcome(support: support, wasRefused: wasRefused))
            }
    }
}

/// One pair with its state and, when needed, a download button.
struct LanguagePairRow: View {
    let model: AppModel
    let pair: LanguagePair
    @State private var request: LanguagePair?
    @State private var outcome: DownloadOutcome?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(pair.title) { status }
            if outcome == .failed, model.support[pair] == .needsDownload, request == nil {
                Text(tr("Not downloaded yet. Check your connection and try again."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .languageDownload(request) { result in
            request = nil
            outcome = result
            Task { await model.refresh() }
        }
        .task(id: outcome) {
            // The system doesn't tell us when a download ends.
            while outcome == .running, model.support[pair] != .ready, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                await model.refresh()
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch model.support[pair] {
        case .ready?:
            Label(tr("Ready"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .needsDownload?:
            if request != nil || outcome == .running {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(tr("Downloading…")).foregroundStyle(.secondary)
                }
            } else {
                Button(tr("Download…")) { request = pair }.accessibilityLabel(tr("Download \(pair.title)"))
            }
        case .unsupported?:
            Text(tr("Not available")).foregroundStyle(.secondary)
        case nil:
            ProgressView().controlSize(.small)
        }
    }
}

/// The small window behind the overlay's Download button.
struct DownloadWindowView: View {
    let pair: LanguagePair
    let finished: (Bool) -> Void
    @State private var request: LanguagePair?
    @State private var outcome: DownloadOutcome?

    init(pair: LanguagePair, outcome: DownloadOutcome? = nil, finished: @escaping (Bool) -> Void) {
        self.pair = pair
        self.finished = finished
        _outcome = State(initialValue: outcome)
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.down.circle").font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
            Text(pair.title).font(.headline)
            Text(message).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if outcome != .failed { ProgressView().controlSize(.small) }
            HStack {
                Button(outcome == .running ? tr("Close") : tr("Cancel"), role: .cancel) { finished(false) }
                    .keyboardShortcut(.cancelAction)
                if outcome == .failed {
                    Button(tr("Try Again")) {
                        outcome = nil
                        request = pair
                    }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear { if outcome == nil { request = pair } }
        .languageDownload(request) { result in
            request = nil
            outcome = result
            if result == .ready { finished(true) }
        }
        .task(id: outcome) {
            guard outcome == .running else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if await AppleEngine().support(from: pair.source, to: pair.target) == .ready { return finished(true) }
            }
        }
    }

    private var message: String {
        switch outcome {
        case .failed: tr("The languages aren’t downloaded yet. Check your connection and try again.")
        case .running: tr("macOS is downloading these languages. The translation appears when they are ready.")
        case .ready, nil:
            tr("macOS asks before it downloads these languages. After that, translating works without a connection.")
        }
    }
}
