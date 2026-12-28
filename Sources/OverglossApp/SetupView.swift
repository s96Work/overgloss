import EngineLlama
import OverglossCore
import OverglossMac
import SwiftUI

/// The first-run guide. Every step can be skipped, and it continues where it stopped.
struct SetupView: View {
    @Bindable var model: AppModel
    let close: () -> Void

    private var step: SetupStep { model.settings.setupStep }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in
                ScrollView {
                    // Short steps sit in the middle, long ones scroll.
                    VStack(spacing: 18) { content }
                        .padding(.horizontal, 36)
                        .padding(.vertical, 20)
                        .frame(maxWidth: .infinity, minHeight: space.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            Divider()
            footer
        }
        .frame(width: 560, height: 510)
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome: WelcomeStep()
        case .target: TargetStep(model: model)
        case .permission: PermissionStep(model: model)
        case .reads: ReadsStep(model: model)
        case .downloads: DownloadsStep(model: model)
        case .shortcuts: ShortcutsStep(model: model)
        case .tryIt, .done: TryItStep(model: model)
        }
    }

    private var footer: some View {
        HStack {
            if step != .welcome { Button(tr("Back")) { move(-1) } }
            Spacer()
            StepDots(index: index, count: steps.count)
            Spacer()
            if index == steps.count - 1 {
                Button(tr("Done")) {
                    model.settings.setupStep = .done
                    close()
                }.keyboardShortcut(.defaultAction)
            } else {
                Button(isOpen ? tr("Skip") : tr("Continue")) { move(1) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }

    /// The step still has something to do.
    private var isOpen: Bool {
        switch step {
        case .permission: !model.isPermitted
        case .reads: model.settings.reads.isEmpty
        case .downloads:
            model.neededPairs.contains { model.support[$0] == .needsDownload } || (model.needsAI && model.ai.inUse == nil && !model.ai.isDownloading)
        default: false
        }
    }

    private var steps: [SetupStep] { SetupStep.allCases.filter { $0 != .done } }
    private var index: Int { steps.firstIndex(of: step) ?? steps.count - 1 }

    private func move(_ offset: Int) {
        let next = index + offset
        if steps.indices.contains(next) { model.settings.setupStep = steps[next] }
    }
}

private struct StepHeader: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.tint).accessibilityHidden(true)
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
    }
}

private struct WelcomeStep: View {
    var body: some View {
        StepHeader(
            symbol: "character.bubble", title: tr("Translate anything on your screen"),
            text: tr("Press a shortcut, pick an area, and the translation appears on top of the original text."))
        Card {
            Label(tr("Everything is read and translated on this Mac."), systemImage: "lock.fill")
            Label(tr("Overgloss goes online only for something you ask for, such as an AI model."), systemImage: "wifi.slash")
            Label(tr("Pictures and text are forgotten when you close a translation."), systemImage: "trash")
        }
    }
}

private struct TargetStep: View {
    @Bindable var model: AppModel

    var body: some View {
        StepHeader(
            symbol: "globe", title: tr("Which language do you want to read?"),
            text: tr("Overgloss translates into this language. You can change it at any time from the menu bar."))
        Card { TargetPicker(model: model) }
    }
}

struct TargetPicker: View {
    @Bindable var model: AppModel

    var body: some View {
        let choices = model.translatable.isEmpty ? [model.settings.target] : model.translatable
        LabeledContent(tr("Translate into")) {
            Picker(tr("Translate into"), selection: $model.settings.target) {
                if !choices.contains(model.settings.target) {
                    Text(model.settings.target.displayName()).tag(model.settings.target)
                }
                ForEach(choices, id: \.self) { Text($0.displayName()).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
        if !model.canTranslateIntoTarget {
            Label(
                tr("This Mac can’t translate into \(model.settings.target.displayName()) yet. Choose another language for now."),
                systemImage: "exclamationmark.triangle.fill"
            )
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
        } else if model.needsAI, model.ai.inUse == nil {
            Label(
                tr("Needs an AI model, \(ByteText.short(ModelCatalog.small.bytes)). It is downloaded once and then works offline."),
                systemImage: "arrow.down.circle"
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PermissionStep: View {
    let model: AppModel
    @State private var hasAsked = false

    var body: some View {
        StepHeader(
            symbol: "rectangle.dashed.badge.record", title: tr("Let Overgloss see the screen"),
            text: tr("To read text on the screen, Overgloss needs the Screen Recording permission. It looks only when you ask it to. It never records video and never saves a picture."))
        if model.isPermitted {
            Label(tr("Permission granted"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            HStack {
                Button(tr("Allow Screen Recording…")) {
                    ScreenPermission.request()
                    hasAsked = true
                }.buttonStyle(.borderedProminent)
                Button(tr("Open System Settings")) {
                    ScreenPermission.openSettings()
                    hasAsked = true
                }
            }
            Card {
                Text(tr("If macOS doesn’t ask:")).font(.headline)
                Text(tr("1. Open System Settings, Privacy & Security, Screen & System Audio Recording."))
                Text(tr("2. Turn on Overgloss. If it isn’t in the list, click + and choose it."))
                Text(tr("3. Come back here. macOS may want Overgloss to reopen first."))
            }
            if hasAsked { Button(tr("Quit and Reopen Overgloss")) { Relauncher.relaunch() } }
        }
        Text(tr("macOS may ask again from time to time whether Overgloss should keep this permission. That is normal."))
            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .task {
                // The system doesn't tell us about the change, so look while this step is open.
                while !Task.isCancelled, !model.isPermitted {
                    try? await Task.sleep(for: .seconds(1.5))
                    await model.refresh()
                }
            }
    }
}

@MainActor
enum Relauncher {
    /// Setup continues at the same step, because the step is saved.
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}

private struct ReadsStep: View {
    let model: AppModel

    var body: some View {
        StepHeader(
            symbol: "text.viewfinder", title: tr("Which languages do you often see?"),
            text: tr("Overgloss detects the language by itself. Ticking the ones you meet helps with short labels, and prepares their downloads."))
        Card { ReadsList(model: model) }
    }
}

struct ReadsList: View {
    let model: AppModel

    var body: some View {
        if model.sourceChoices.isEmpty {
            ProgressView(tr("Looking up languages…")).controlSize(.small)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(model.sourceChoices, id: \.self) { language in
                    CheckRow(
                        title: [language.displayName(), model.readingEntry(for: language)?.level.badge].compactMap(\.self).joined(separator: ", "),
                        isOn: Binding(
                            get: { model.settings.reads.contains { $0.isSameLanguage(as: language) } },
                            set: { model.setReads(language, $0) })
                    ) {
                        ReadingLabel(language: language, level: model.readingEntry(for: language)?.level)
                    }
                }
            }
            ReadingLevelNote()
        }
    }
}

private struct DownloadsStep: View {
    let model: AppModel

    /// Only what these languages need.
    private var explanation: String {
        var parts: [String] = []
        if !model.applePairs.isEmpty { parts.append(tr("Apple’s languages are downloaded by macOS, which shows their size and asks first.")) }
        if !model.neededReading.isEmpty { parts.append(tr("For languages Apple can’t read, Overgloss gets a small file from GitHub.")) }
        if model.settings.engine == .preferAI {
            parts.append(tr("You chose the AI model for everything. It runs on this Mac."))
        } else if model.needsAI {
            parts.append(tr("Apple can’t translate all of your languages. An AI model that runs on this Mac does the rest."))
        }
        return (parts + [tr("After the download, translating works without a connection.")]).joined(separator: " ")
    }

    var body: some View {
        StepHeader(
            symbol: "arrow.down.circle", title: tr("Get the languages"),
            text: explanation)
        Card { NeededDownloads(model: model) }
        if model.needsAI, model.ai.inUse == nil {
            Text(tr("The AI model comes from huggingface.co. The site sees your internet address and which file you get, never your text."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Text(tr("You can continue while a download runs.")).font(.callout).foregroundStyle(.secondary)
    }
}

/// Everything the chosen languages need: Apple's languages, the AI model, or both.
struct NeededDownloads: View {
    let model: AppModel

    var body: some View {
        ForEach(model.neededReading) { ReadingRow(reading: model.reading, entry: $0) }
        if model.neededPairs.isEmpty, !model.needsAI {
            Text(tr("Tick a language you read to see what it needs.")).foregroundStyle(.secondary)
        }
        ForEach(model.applePairs) { LanguagePairRow(model: model, pair: $0) }
        if model.needsAI {
            let entry = model.ai.inUse ?? model.ai.listed.first { model.ai.state(of: $0) != .notDownloaded } ?? ModelCatalog.small
            ModelRow(ai: model.ai, model: entry)
        }
    }
}

private struct ShortcutsStep: View {
    let model: AppModel

    var body: some View {
        StepHeader(
            symbol: "keyboard", title: tr("Your shortcuts"),
            text: tr("They work in every app. Click one to change it. Settings has more."))
        Card { ForEach(ShortcutAction.first, id: \.self) { ShortcutRow(model: model, action: $0) } }
    }
}

private struct TryItStep: View {
    let model: AppModel
    @State private var image: CapturedImage?
    @State private var snapshot: JobSnapshot?
    @State private var run = 0

    var body: some View {
        StepHeader(
            symbol: "sparkles", title: tr("Try it"),
            text: model.settings.areaShortcut.map {
                tr("This is a picture of a dialog. On your screen, you would press \($0.displayText) and drag over it.")
            } ?? tr("This is a picture of a dialog. On your screen, you would press the shortcut and drag over it."))
        if let image {
            SampleCanvas(image: image, snapshot: snapshot)
                .frame(width: SampleImage.size.width, height: SampleImage.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        }
        HStack(spacing: 10) {
            Button(tr("Translate This")) { run += 1 }.disabled(isRunning)
            if isRunning { ProgressView().controlSize(.small) }
            if let problem = snapshot?.problem {
                Text(problem.userMessage)
                if problem.isAboutDownload {
                    Button(tr("Get It…")) { model.settings.setupStep = .downloads }
                }
            } else if snapshot?.phase == .complete {
                Label(tr("Translated on this Mac"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
        Text(tr("Overgloss stays in the menu bar.")).font(.callout).foregroundStyle(.secondary)
            .onAppear { image = SampleImage.make(SampleText.best(for: model.settings.preferences)) }
            .task(id: run) {
                guard run > 0, let image else { return }
                for await next in await model.coordinator.start(
                    preferences: model.settings.preferences, capture: { [image] })
                { snapshot = next }
            }
    }

    private var isRunning: Bool { snapshot.map { !$0.phase.isFinished } ?? false }
}

private struct SampleCanvas: NSViewRepresentable {
    let image: CapturedImage
    let snapshot: JobSnapshot?

    func makeNSView(context: Context) -> TranslationCanvas {
        let view = TranslationCanvas(image: image, index: 0)
        view.onCopy = { LocalPasteboard.copy($0) }
        return view
    }

    func updateNSView(_ view: TranslationCanvas, context: Context) {
        if let snapshot { view.show(snapshot) }
    }
}
