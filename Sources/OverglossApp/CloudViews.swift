import AppKit
import OverglossCore
import SwiftUI
import UniformTypeIdentifiers

/// Says that text went to a cloud engine, and whose.
struct CloudBadge: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "cloud.fill")
            .font(.callout.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.blue.opacity(0.22), in: Capsule())
            .overlay(Capsule().strokeBorder(.blue.opacity(0.7), lineWidth: 1))
            .fixedSize()
    }

    /// The menu bar icon with a small cloud in its corner.
    static func menuBarIcon(_ icon: NSImage) -> NSImage {
        let size = NSSize(width: icon.size.width + 5, height: icon.size.height + 1)
        let cloud = NSImage(systemSymbolName: "cloud.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .bold))
        let image = NSImage(size: size, flipped: false) { _ in
            icon.draw(in: NSRect(x: 0, y: 1, width: icon.size.width, height: icon.size.height))
            guard let cloud else { return true }
            let place = NSRect(x: size.width - cloud.size.width, y: 0, width: cloud.size.width, height: cloud.size.height)
            // A gap around it, so that the two shapes don't run together.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(roundedRect: place.insetBy(dx: -1.2, dy: -1.2), xRadius: 4, yRadius: 4).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            cloud.draw(in: place)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = icon.accessibilityDescription
        return image
    }
}

/// The two pages people need when they turn it on. Opened in their browser, by their click.
private struct ConsoleLink: View {
    enum Page: String {
        case keys = "https://platform.claude.com/keys/api-keys"
        case retention = "https://platform.claude.com/docs/en/manage-claude/api-and-data-retention"
    }

    let title: String
    let target: Page

    var body: some View {
        if let page = URL(string: target.rawValue) {
            Link(title, destination: page)
        }
    }
}

/// While the cloud engine is off: one quiet row at the end of the page.
struct CloudOffer: View {
    let model: AppModel
    /// The sheet belongs to the whole page: this section goes away the moment the engine is on.
    @Binding var isSettingUp: Bool

    var body: some View {
        Section {
            LabeledContent {
                Button(tr("Set Up…")) { isSettingUp = true }.accessibilityLabel(tr("Set up the cloud engine"))
            } label: {
                Text(tr("Claude, with your own key"))
                Text(tr("Off. Nothing is sent."))
            }
            if let problem = model.cloud.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        } header: {
            Text(tr("Cloud engine"))
        } footer: {
            Text(tr("Optional. It can translate better, but sends the text of the area to Anthropic and costs money on your own account. You see the details before you turn it on."))
                .foregroundStyle(.secondary)
        }
    }
}

/// What the user reads and agrees to before anything can be sent.
struct CloudSetupView: View {
    let model: AppModel
    @State private var choice: CloudModel
    @State private var key: String
    @State private var agrees: Bool
    @State private var work: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    /// Tests start in the middle.
    init(model: AppModel, key: String = "", agrees: Bool = false) {
        self.model = model
        _choice = State(initialValue: model.settings.cloud.model)
        _key = State(initialValue: key)
        _agrees = State(initialValue: agrees)
    }

    private var isDone: Bool { if case .works = model.cloud.check { true } else { false } }
    private var isChecking: Bool { model.cloud.check == .checking }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Translate with Claude in the cloud")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) {
                fact("text.viewfinder", tr("What is sent"), tr("The text Overgloss reads in the area you translate, and the glossary entries in it. Never the picture. Overgloss doesn’t add which app it is from."))
                fact("building.2", tr("To whom"), tr("Only to Anthropic, the company behind Claude. Overgloss has no server and sees nothing."))
                fact("clock", tr("How long it is kept"), retention)
                fact("dollarsign.circle", tr("What it costs"), tr("Anthropic charges your own account: \(price) for 2,000 characters with \(choice.name). This is an estimate."))
                fact("lock", tr("What stays here"), tr("Live areas, and areas with Messages, a password manager or a notification in them. Email addresses, phone and card numbers and common kinds of keys are replaced before sending, but this can’t find everything."))
            }
            Divider()
            Picker(tr("Model"), selection: $choice) {
                Text(tr("Claude Opus 5.6, the best")).tag(CloudModel.opus)
                Text(tr("Claude Haiku 5.5, fast and cheap")).tag(CloudModel.haiku)
            }
            .disabled(isChecking || isDone)
            VStack(alignment: .leading, spacing: 4) {
                SecureField(tr("Your Claude API key"), text: $key, prompt: Text(tr("Paste your key")))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .accessibilityLabel(tr("Your Claude API key"))
                    .disabled(isChecking || isDone)
                    .onSubmit { if canTry { turnOn() } }
                HStack {
                    Text(tr("Kept in the login keychain of this Mac.")).foregroundStyle(.secondary)
                    Spacer()
                    ConsoleLink(title: tr("Get a key"), target: .keys)
                }
                .font(.callout)
            }
            Toggle(tr("I want the text of areas I translate to be sent to Anthropic"), isOn: $agrees)
                .disabled(isChecking || isDone)
            state
            HStack {
                ConsoleLink(title: tr("How Anthropic keeps data"), target: .retention).font(.callout)
                Spacer()
                if isDone {
                    Button(tr("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(tr("Test Key and Turn On")) { turnOn() }.keyboardShortcut(.defaultAction).disabled(!canTry)
                }
            }
        }
        .padding(22)
        .frame(width: 540)
        .onAppear { if !isChecking { model.cloud.check = .idle } }
        .onDisappear {
            work?.cancel()
            key = ""
        }
    }

    private var canTry: Bool { agrees && !key.isEmpty && !isChecking && !isDone }

    private var price: String {
        // 1,000 tokens each way, as in docs/02.
        CloudUsage.text(dollars: (choice.inputPrice + choice.outputPrice) / 1000)
    }

    private var retention: String {
        let rest = tr("It is not used to train models unless you allow that at Anthropic. Text its safety checks flag can be kept longer.")
        switch choice {
        case .opus: return tr("With Claude Opus 5.6, Anthropic keeps the text for up to 30 days, and this can’t be turned off. \(rest)")
        case .haiku: return tr("Count on up to 30 days. Only organisations with a special agreement can have Claude Haiku 5.5 without that. \(rest)")
        }
    }

    @ViewBuilder private var state: some View {
        switch model.cloud.check {
        case .idle: Text(tr("The test sends one fixed sentence, nothing from your screen.")).font(.callout).foregroundStyle(.secondary)
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(tr("Trying the key…"))
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        case .works(let text):
            Label(tr("The key works: “\(text)”. Claude is on."), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fact(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.semibold)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func turnOn() {
        let pasted = key, choice = choice
        work = Task {
            guard await model.cloud.tryKey(pasted, model: choice, target: model.settings.target), !Task.isCancelled else { return }
            key = ""
            model.turnOnCloud(choice)
            announce(tr("Claude is on."))
        }
    }
}

/// While the cloud engine is on: the model, the key, what was sent, and the apps that stay on the Mac.
struct CloudSections: View {
    let model: AppModel
    @State private var isAskingToRemove = false
    @State private var isChangingKey = false
    @State private var isAskingAboutRetention = false
    @State private var isChoosingApp = false

    var body: some View {
        Section {
            Picker(tr("Model"), selection: choice) {
                ForEach(CloudModel.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            LabeledContent(tr("Your key")) {
                HStack {
                    Button(tr("Change…")) { isChangingKey = true }.accessibilityLabel(tr("Change your Claude key"))
                    Button(tr("Remove and Turn Off…")) { isAskingToRemove = true }
                }
            }
            LabeledContent(tr("Sent this month")) {
                Text(sent).multilineTextAlignment(.trailing)
            }
        } header: {
            Text("Claude")
        } footer: {
            Text(tr("\(retention) The cost is estimated from the list prices. Set a spending limit in the Claude Console to be safe. A live area is never sent."))
                .foregroundStyle(.secondary)
        }
        .confirmationDialog(tr("Remove your Claude key and turn the cloud engine off?"), isPresented: $isAskingToRemove) {
            Button(tr("Remove and Turn Off"), role: .destructive) { Task { await model.turnOffCloud() } }
        } message: {
            Text(tr("The key is deleted from this Mac. It stays valid until you delete it in the Claude Console."))
        }
        .sheet(isPresented: $isChangingKey) { CloudSetupView(model: model) }
        .confirmationDialog(tr("Use Claude Opus 5.6?"), isPresented: $isAskingAboutRetention) {
            Button(tr("Use Opus 5.6")) { model.settings.cloud.agreeToRetention(with: .opus) }
        } message: {
            Text(tr("With this model, Anthropic keeps the text you send for up to 30 days. This can’t be turned off. It also costs about 40 times as much as Haiku 5.5."))
        }
        Section {
            LabeledContent {
                Text(tr("Always")).foregroundStyle(.secondary)
            } label: {
                Text(tr("Password managers"))
                Text(tr("1Password, Apple Passwords, Bitwarden and others"))
            }
            ForEach(model.settings.cloud.neverSend, id: \.self) { row($0) }
            Menu(tr("Add an App…")) {
                ForEach(running, id: \.self) { app in Button(AppNames.name(of: app)) { add(app) } }
                Divider()
                Button(tr("Other…")) { isChoosingApp = true }
            }
            .fixedSize()
        } header: {
            Text(tr("Never sent to the cloud"))
        } footer: {
            Text(tr("When a window of one of these apps is in the area, even behind another one, all of it is translated on this Mac. So is an area with a notification or a widget in it."))
                .foregroundStyle(.secondary)
        }
        .fileImporter(isPresented: $isChoosingApp, allowedContentTypes: [.application]) { result in
            if case .success(let place) = result, let app = Bundle(url: place)?.bundleIdentifier { add(app) }
        }
    }

    /// Opus needs retention, Haiku doesn't. Whoever agreed to the first hasn't agreed to the second.
    private var choice: Binding<CloudModel> {
        Binding {
            model.settings.cloud.model
        } set: { new in
            if new.needsRetention, !model.settings.cloud.model.needsRetention {
                isAskingAboutRetention = true
            } else {
                model.settings.cloud.model = new
            }
        }
    }

    private var retention: String {
        model.settings.cloud.model.needsRetention
            ? tr("Anthropic keeps text sent to Claude Opus 5.6 for up to 30 days.")
            : tr("Count on Anthropic keeping the text for up to 30 days, unless your organisation has a special agreement.")
    }

    private var sent: String {
        let total = model.settings.cloud.usage.total(), cost = CloudUsage.text(dollars: model.settings.cloud.usage.dollars())
        guard total.requests > 0 else { return tr("Nothing yet") }
        let characters = total.characters.formatted()
        return total.requests == 1
            ? tr("1 request, \(characters) characters, \(cost)") : tr("\(total.requests.formatted()) requests, \(characters) characters, \(cost)")
    }

    /// Apps with windows that aren't on the list yet.
    private var running: [String] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier)
        return Set(apps).filter { !model.settings.cloud.neverSend.contains($0) && $0 != Bundle.main.bundleIdentifier }
            .sorted { AppNames.name(of: $0) < AppNames.name(of: $1) }
    }

    private func add(_ app: String) {
        guard !model.settings.cloud.neverSend.contains(app) else { return }
        model.settings.cloud.neverSend.append(app)
    }

    private func row(_ app: String) -> some View {
        let name = AppNames.name(of: app)
        return HStack(spacing: 10) {
            Group {
                if let icon = AppNames.icon(of: app) {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
            Text(name)
            Spacer()
            Button(tr("Remove")) { model.settings.cloud.neverSend.removeAll { $0 == app } }
                .accessibilityLabel(tr("Allow sending text from \(name)"))
        }
    }
}
