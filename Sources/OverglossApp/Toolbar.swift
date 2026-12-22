import Observation
import OverglossCore
import SwiftUI

/// What the overlay's toolbar says.
@MainActor
@Observable
final class ToolbarModel {
    private(set) var title = "Reading…"
    private(set) var detail = ""
    private(set) var problem: OverglossError?
    private(set) var isWorking = true
    private(set) var canCopy = false
    private(set) var justCopied = false
    private(set) var source: LanguageTag?
    private(set) var target: LanguageTag?
    private var translatedCount = 0
    var sourceChoices: [LanguageTag] = []
    var targetChoices: [LanguageTag] = []

    func reset() {
        title = "Reading…"
        detail = ""
        problem = nil
        isWorking = true
        canCopy = false
        source = nil
        target = nil
        translatedCount = 0
    }

    func show(_ problem: OverglossError) {
        reset()
        self.problem = problem
        isWorking = false
        title = ""
    }

    func show(_ snapshot: JobSnapshot) {
        isWorking = !snapshot.phase.isFinished
        problem = snapshot.problem
        target = snapshot.target
        source = snapshot.sources.first
        translatedCount = snapshot.blocks.count { $0.translation != nil }
        canCopy = translatedCount > 0
        detail = snapshot.engines.isEmpty ? "" : "On-device"
        switch snapshot.phase {
        case .capturing, .recognising: title = "Reading…"
        case .translating, .showing, .complete, .partial:
            let names = snapshot.sources.prefix(2).map { $0.displayName() }
            title =
                names.isEmpty
                ? "Translating…" : "\(names.joined(separator: ", ")) to \(snapshot.target.displayName())"
        case .empty, .failed: title = ""
        }
    }

    func confirmCopy() {
        justCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            justCopied = false
        }
    }

    /// Read out when a job ends.
    var spokenResult: String {
        let blocks = translatedCount == 1 ? "1 block translated." : "\(translatedCount) blocks translated."
        guard let problem else { return "\(title). \(blocks)" }
        return translatedCount == 0 ? problem.userMessage : "\(blocks) \(problem.userMessage)"
    }
}

struct ToolbarView: View {
    enum Action {
        case close, copyTranslation, copyOriginal, retry, openPermission
        case changeTarget(LanguageTag)
        case correctSource(SourceCorrection)
        case download(LanguagePair)
    }

    let model: ToolbarModel
    let perform: (Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = model.problem { problemRow(problem) }
            HStack(spacing: 10) {
                status
                if model.canCopy { copyMenu }
                if model.target != nil { languageMenu }
                Button { perform(.close) } label: { Image(systemName: "xmark") }
                    .keyboardShortcut(.cancelAction)
                    .help("Close (Esc)")
                    .accessibilityLabel("Close")
            }
        }
        .buttonStyle(.borderless)
        .menuStyle(.borderlessButton)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Translation")
    }

    @ViewBuilder private var status: some View {
        if model.isWorking { ProgressView().controlSize(.small) }
        if !model.title.isEmpty {
            Text(model.title).fontWeight(.medium)
        }
        if !model.detail.isEmpty {
            Label(model.detail, systemImage: "lock.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
                .help("Translated by Apple Translation on this Mac")
        }
    }

    private func problemRow(_ problem: OverglossError) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(problem.userMessage)
                .frame(maxWidth: 360, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let action = problem.suggestedAction { button(for: action) }
        }
    }

    @ViewBuilder private func button(for action: OverglossError.Action) -> some View {
        switch action {
        case .openPermissionSettings:
            Button(action.title) { perform(.openPermission) }.buttonStyle(.borderedProminent)
        case .tryAgain:
            Button(action.title) { perform(.retry) }.buttonStyle(.bordered)
        case .download(let source, let target):
            Button(action.title) { perform(.download(LanguagePair(source: source, target: target))) }
                .buttonStyle(.borderedProminent)
        case .changeTarget:
            Menu(action.title) { targetItems }.menuStyle(.button).fixedSize()
        case .chooseSource:
            Menu(action.title) {
                ForEach(model.sourceChoices, id: \.self) { language in
                    Button(language.displayName()) {
                        perform(.correctSource(SourceCorrection(from: nil, to: language)))
                    }
                }
            }.menuStyle(.button).fixedSize()
        }
    }

    private var copyMenu: some View {
        Menu {
            Button("Copy Translation") { perform(.copyTranslation) }.keyboardShortcut("c")
            Button("Copy Original") { perform(.copyOriginal) }.keyboardShortcut("c", modifiers: [.command, .shift])
        } label: {
            Label("Copy", systemImage: model.justCopied ? "checkmark" : "doc.on.doc").labelStyle(.iconOnly)
        } primaryAction: {
            perform(.copyTranslation)
        }
        .fixedSize()
        .help("Copy the translation (⌘C)")
        .accessibilityLabel("Copy")
    }

    private var languageMenu: some View {
        Menu {
            Menu("Translate into") { targetItems }
            if let source = model.source {
                Menu("\(source.displayName()) is wrong") {
                    ForEach(model.sourceChoices.filter { !$0.isSameLanguage(as: source) }, id: \.self) { language in
                        Button("It is \(language.displayName())") {
                            perform(.correctSource(SourceCorrection(from: source, to: language)))
                        }
                    }
                }
            }
        } label: {
            Label("Languages", systemImage: "globe").labelStyle(.iconOnly)
        }
        .fixedSize()
        .help("Change the languages")
        .accessibilityLabel("Languages")
    }

    private var targetItems: some View {
        ForEach(model.targetChoices, id: \.self) { language in
            Button {
                perform(.changeTarget(language))
            } label: {
                if model.target?.isSameLanguage(as: language) == true {
                    Label(language.displayName(), systemImage: "checkmark")
                } else {
                    Text(language.displayName())
                }
            }
        }
    }
}
