import EngineApple
import OverglossCore
import SwiftUI
import Translation

extension View {
    /// Asks the system to download `pair` when it is set. macOS shows its own question and progress.
    /// `finished` gets whether the pair is ready now.
    func languageDownload(_ pair: LanguagePair?, finished: @escaping @MainActor (Bool) -> Void) -> some View {
        modifier(LanguageDownloadModifier(pair: pair, finished: finished))
    }
}

private struct LanguageDownloadModifier: ViewModifier {
    let pair: LanguagePair?
    let finished: @MainActor (Bool) -> Void
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        let finished = finished
        content
            .task(id: pair) {
                guard let pair else {
                    configuration = nil
                    return
                }
                guard let form = await AppleEngine.downloadPair(from: pair.source, to: pair.target) else {
                    finished(false)
                    return
                }
                configuration = TranslationSession.Configuration(source: form.source, target: form.target)
            }
            // The session isn't Sendable, so this closure stays off the main actor and returns only a Bool.
            .translationTask(configuration) { @Sendable session in
                let isReady: Bool
                do {
                    try await session.prepareTranslation()
                    isReady = true
                } catch {
                    isReady = false
                }
                await finished(isReady)
            }
    }
}

/// One pair with its state and, when needed, a download button.
struct LanguagePairRow: View {
    let model: AppModel
    let pair: LanguagePair
    @State private var request: LanguagePair?

    var body: some View {
        LabeledContent(pair.title) {
            switch model.support[pair] {
            case .ready?:
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .needsDownload?:
                if request == nil {
                    Button("Download…") { request = pair }.accessibilityLabel("Download \(pair.title)")
                } else {
                    ProgressView().controlSize(.small)
                }
            case .unsupported?:
                Text("Not available").foregroundStyle(.secondary)
            case nil:
                ProgressView().controlSize(.small)
            }
        }
        .languageDownload(request) { _ in
            request = nil
            Task { await model.refresh() }
        }
    }
}

/// The small window behind the overlay's Download button.
struct DownloadWindowView: View {
    let pair: LanguagePair
    let finished: (Bool) -> Void
    @State private var request: LanguagePair?
    @State private var hasFailed = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.down.circle").font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
            Text(pair.title).font(.headline)
            if hasFailed {
                Text("The languages weren’t downloaded. Check your connection and try again.")
                    .multilineTextAlignment(.center)
            } else {
                Text("macOS asks before it downloads these languages. After that, translating works without a connection.")
                    .multilineTextAlignment(.center)
                ProgressView().controlSize(.small)
            }
            HStack {
                Button("Cancel", role: .cancel) { finished(false) }.keyboardShortcut(.cancelAction)
                if hasFailed {
                    Button("Try Again") {
                        hasFailed = false
                        request = pair
                    }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear { request = pair }
        .languageDownload(request) { isReady in
            request = nil
            if isReady { finished(true) } else { hasFailed = true }
        }
    }
}
