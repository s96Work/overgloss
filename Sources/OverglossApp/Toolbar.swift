import Observation
import OverglossCore
import SwiftUI

/// What the overlay's toolbar says.
@MainActor
@Observable
final class ToolbarModel {
    private(set) var title = tr("Reading…")
    private(set) var detail = ""
    /// Who got text of this capture. Nil when everything stayed on the Mac.
    private(set) var cloudProvider: String?
    /// Why nothing was sent, although the user chose the cloud engine.
    private(set) var stayedHere: String?
    private(set) var problem: OverglossError?
    /// Could translate now what `problem` says is missing.
    private(set) var readyNow: EngineID?
    /// The user said which language everything is in.
    private(set) var isSourceChosen = false
    private(set) var isWorking = true
    private(set) var canCopy = false
    private(set) var justCopied = false
    private(set) var source: LanguageTag?
    private(set) var target: LanguageTag?
    private var translatedCount = 0
    /// The side panel is open.
    var hasSidePanel = false
    /// The originals show instead of the translations.
    var isPeeking = false
    let appRule = AppRuleModel()
    let speech: ReadAloudModel
    var sourceChoices: [LanguageTag] = []
    var targetChoices: [LanguageTag] = []

    init(speech: ReadAloudModel = ReadAloudModel()) { self.speech = speech }

    func reset() {
        title = tr("Reading…")
        detail = ""
        cloudProvider = nil
        stayedHere = nil
        problem = nil
        readyNow = nil
        isSourceChosen = false
        isWorking = true
        canCopy = false
        hasSidePanel = false
        isPeeking = false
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
        readyNow = problem?.isAboutDownload == true ? snapshot.readyNow : nil
        isSourceChosen = snapshot.blocks.contains { $0.block.source.origin == .user }
        target = snapshot.target
        source = snapshot.sources.first
        translatedCount = snapshot.blocks.count { $0.translation != nil }
        canCopy = translatedCount > 0
        let engines = snapshot.engines.map(\.displayName)
        cloudProvider = snapshot.cloudProvider
        stayedHere = snapshot.cloudSkip.map { Self.reason($0) }
        if let cloudProvider {
            let names = engines.isEmpty ? [EngineID.claude.displayName] : engines
            detail = tr("\(names.joined(separator: ", ")) · Sent to \(cloudProvider)")
        } else {
            detail = engines.isEmpty ? "" : tr("\(engines.joined(separator: ", ")) · On-device")
        }
        switch snapshot.phase {
        case .capturing, .recognising: title = tr("Reading…")
        case .translating, .showing, .complete, .partial:
            let names = snapshot.sources.prefix(2).map { $0.displayName() }
            title =
                names.isEmpty
                ? tr("Translating…") : tr("\(names.joined(separator: ", ")) to \(snapshot.target.displayName())")
        case .empty, .failed: title = ""
        }
    }

    private static func reason(_ skip: CloudSkip) -> String {
        switch skip {
        case .app(let app): tr("\(AppNames.name(of: app)) is in this area, so nothing was sent to the cloud. This was done on your Mac.")
        case .notification: tr("A notification or a widget is in this area, so nothing was sent to the cloud. This was done on your Mac.")
        case .unknownWindows: tr("Overgloss couldn’t tell which apps are in this area, so nothing was sent to the cloud. This was done on your Mac.")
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
        var blocks = translatedCount == 1 ? tr("1 block translated.") : tr("\(translatedCount) blocks translated.")
        if let cloudProvider { blocks += " " + tr("Sent to \(cloudProvider).") }
        guard let problem else { return "\(title). \(blocks)" }
        return translatedCount == 0 ? problem.userMessage : "\(blocks) \(problem.userMessage)"
    }
}

struct ToolbarView: View {
    enum Action {
        case close, copyTranslation, copyOriginal, retry, openPermission
        case read(original: Bool)
        case changeTarget(LanguageTag)
        case correctSource(SourceCorrection)
        case download(LanguagePair)
        case toggleSidePanel, togglePeek, pickContent, openAppRules
        case downloadModel, useSmallerModel, addLanguage
        case translateOnThisMac, openCloudSettings, useCheaperCloudModel
        case downloadReadingData(LanguageTag)
        case useNow(EngineID)
    }

    let model: ToolbarModel
    let perform: (Action) -> Void

    var body: some View {
        EqualRows(spacing: 10) {
            if let problem = model.problem, model.title.isEmpty {
                // Nothing else to say, so one row is enough.
                HStack(spacing: 10) {
                    problemRow(problem)
                    if model.cloudProvider != nil { place }
                    buttons
                }
            } else {
                HStack(spacing: 10) {
                    status
                    Spacer(minLength: 6)
                    buttons
                }
                if let problem = model.problem { problemRow(problem) }
                if let reason = model.stayedHere { noteRow(reason, symbol: "lock.fill") }
                if let problem = model.speech.problem { noteRow(problem.userMessage, symbol: "speaker.slash.fill") }
            }
        }
        .buttonStyle(.borderless)
        .menuStyle(.borderlessButton)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .floating(RoundedRectangle(cornerRadius: 12))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Translation"))
    }

    @ViewBuilder private var buttons: some View {
        if model.canCopy {
            Button { perform(.togglePeek) } label: { Image(systemName: model.isPeeking ? "eye.fill" : "eye") }
                .help(tr("Show the original (hold ⌥)"))
                .accessibilityLabel(model.isPeeking ? tr("Show the translation") : tr("Show the original"))
            Button { perform(.toggleSidePanel) } label: { Image(systemName: "sidebar.right") }
                .foregroundStyle(model.hasSidePanel ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .help(model.hasSidePanel ? tr("Hide the side panel") : tr("Show a list to read and search (⌘F)"))
                .accessibilityLabel(model.hasSidePanel ? tr("Hide the side panel") : tr("Show the side panel"))
            ReadAloudMenu(speech: model.speech) { perform(.read(original: $0)) }
            copyMenu
        }
        if model.target != nil {
            languageMenu
            AppRuleMenu(model: model.appRule, languages: model.sourceChoices)
        }
        Button { perform(.close) } label: { Image(systemName: "xmark") }
            .keyboardShortcut(.cancelAction)
            .help(tr("Close (Esc)"))
            .accessibilityLabel(tr("Close"))
    }

    @ViewBuilder private var status: some View {
        if model.isWorking { ProgressView().controlSize(.small) }
        if !model.title.isEmpty {
            Text(model.title).fontWeight(.medium)
        }
        if !model.detail.isEmpty { place }
    }

    /// Where the text was translated.
    @ViewBuilder private var place: some View {
        if let provider = model.cloudProvider {
            CloudBadge(text: model.detail)
                .help(tr("The text of this area was sent to \(provider), with your own key. The picture stayed on this Mac."))
        } else {
            Label(model.detail, systemImage: "lock.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
                .help(tr("Translated on this Mac. Nothing was sent anywhere."))
        }
    }

    private func noteRow(_ text: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(text)
                .frame(maxWidth: 480, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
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
            Spacer(minLength: 0)
            if problem == .permissionMissing {
                Button(tr("Pick a Window…")) { perform(.pickContent) }
                    .buttonStyle(.bordered)
                    .help(tr("Choose one window in Apple’s own picker instead"))
            }
            if let action = problem.suggestedAction { button(for: action) }
            // Offered after every failure in the cloud, never done without asking.
            if case .cloud(let problem) = problem, problem.suggestedAction != .translateOnThisMac {
                Button(OverglossError.Action.translateOnThisMac.title) { perform(.translateOnThisMac) }.buttonStyle(.bordered)
            }
            if let engine = model.readyNow {
                Button(tr("Use Local AI Now")) { perform(.useNow(engine)) }.buttonStyle(.bordered)
            }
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
        case .openAppRules:
            Button(action.title) { perform(.openAppRules) }.buttonStyle(.bordered)
        case .downloadModel:
            Button(action.title) { perform(.downloadModel) }.buttonStyle(.borderedProminent)
        case .useSmallerModel:
            Button(action.title) { perform(.useSmallerModel) }.buttonStyle(.borderedProminent)
        case .downloadReadingData(let language):
            Button(action.title) { perform(.downloadReadingData(language)) }.buttonStyle(.borderedProminent)
        case .addLanguage:
            Button(action.title) { perform(.addLanguage) }.buttonStyle(.borderedProminent)
        case .translateOnThisMac:
            Button(action.title) { perform(.translateOnThisMac) }.buttonStyle(.borderedProminent)
        case .openCloudSettings:
            Button(action.title) { perform(.openCloudSettings) }.buttonStyle(.borderedProminent)
        case .useCheaperCloudModel:
            Button(action.title) { perform(.useCheaperCloudModel) }.buttonStyle(.borderedProminent)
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
            Button(tr("Copy Translation")) { perform(.copyTranslation) }.keyboardShortcut("c")
            Button(tr("Copy Original")) { perform(.copyOriginal) }.keyboardShortcut("c", modifiers: [.command, .shift])
        } label: {
            Label(tr("Copy"), systemImage: model.justCopied ? "checkmark" : "doc.on.doc").labelStyle(.iconOnly)
        } primaryAction: {
            perform(.copyTranslation)
        }
        .fixedSize()
        .help(tr("Copy the translation (⌘C)"))
        .accessibilityLabel(tr("Copy"))
    }

    private var languageMenu: some View {
        Menu {
            Menu(tr("Translate into")) { targetItems }
            Menu(tr("Translate from")) {
                Button {
                    perform(.correctSource(SourceCorrection(allTo: nil)))
                } label: {
                    checked(tr("Detect Automatically"), !model.isSourceChosen)
                }
                Divider()
                ForEach(model.sourceChoices, id: \.self) { language in
                    Button {
                        perform(.correctSource(SourceCorrection(allTo: language)))
                    } label: {
                        checked(language.displayName(), model.isSourceChosen && model.source?.isSameLanguage(as: language) == true)
                    }
                }
            }
            if let source = model.source {
                Menu(tr("\(source.displayName()) is wrong")) {
                    ForEach(model.sourceChoices.filter { !$0.isSameLanguage(as: source) }, id: \.self) { language in
                        Button(tr("It is \(language.displayName())")) {
                            perform(.correctSource(SourceCorrection(from: source, to: language)))
                        }
                    }
                }
            }
        } label: {
            Label(tr("Languages"), systemImage: "globe").labelStyle(.iconOnly)
        }
        .fixedSize()
        .help(tr("Change the languages"))
        .accessibilityLabel(tr("Languages"))
    }

    private var targetItems: some View {
        ForEach(model.targetChoices, id: \.self) { language in
            Button {
                perform(.changeTarget(language))
            } label: {
                checked(language.displayName(), model.target?.isSameLanguage(as: language) == true)
            }
        }
    }

    @ViewBuilder private func checked(_ title: String, _ isOn: Bool) -> some View {
        if isOn { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}
