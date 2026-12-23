import OverglossCore
import OverglossMac
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    enum Page: CaseIterable { case general, languages, engines, glossary, overlay, shortcuts, privacy, about }

    let model: AppModel
    let openSetup: () -> Void
    @State private var page: Page

    init(model: AppModel, page: Page = .general, openSetup: @escaping () -> Void) {
        self.model = model
        self.openSetup = openSetup
        _page = State(initialValue: page)
    }

    var body: some View {
        TabView(selection: $page) {
            Tab("General", systemImage: "gearshape", value: Page.general) { GeneralSettings(model: model, openSetup: openSetup) }
            Tab("Languages", systemImage: "globe", value: Page.languages) { LanguageSettings(model: model) }
            Tab("Engines", systemImage: "cpu", value: Page.engines) { EngineSettings(model: model) }
            Tab("Glossary", systemImage: "character.book.closed", value: Page.glossary) { GlossarySettings(model: model) }
            Tab("Overlay", systemImage: "text.below.photo", value: Page.overlay) { OverlaySettings(model: model) }
            Tab("Shortcuts", systemImage: "keyboard", value: Page.shortcuts) { ShortcutSettings(model: model) }
            Tab("Privacy", systemImage: "lock", value: Page.privacy) { PrivacySettings(model: model) }
            Tab("About", systemImage: "info.circle", value: Page.about) { AboutSettings(model: model) }
        }
        .padding(.top, 14)
        .frame(width: 640, height: 480)
    }
}

private struct GeneralSettings: View {
    let model: AppModel
    let openSetup: () -> Void
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem = false

    var body: some View {
        Form {
            Section {
                Toggle("Start at login", isOn: $startsAtLogin)
                    .onChange(of: startsAtLogin) { _, isOn in setLogin(isOn) }
                if loginProblem {
                    LabeledContent("macOS didn’t allow this.") {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
            }
            Section {
                LabeledContent("Screen Recording") {
                    if model.isPermitted {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open System Settings") {
                            ScreenPermission.request()
                            ScreenPermission.openSettings()
                        }
                    }
                }
                LabeledContent("Setup guide") { Button("Open…", action: openSetup) }
            }
        }
        .formStyle(.grouped)
    }

    private func setLogin(_ isOn: Bool) {
        let service = SMAppService.mainApp
        guard isOn != (service.status == .enabled) else { return }
        do {
            if isOn { try service.register() } else { try service.unregister() }
            loginProblem = isOn && service.status != .enabled
        } catch {
            loginProblem = true
        }
        startsAtLogin = service.status == .enabled
    }
}

private struct LanguageSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            Section { TargetPicker(model: model) }
            Section("Languages I read") { ReadsList(model: model) }
            Section("On this Mac") { NeededDownloads(model: model) }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                ForEach(AppModel.ShortcutSlot.allCases, id: \.self) { ShortcutRow(model: model, slot: $0) }
            } footer: {
                Text("Click a shortcut, then press the new keys. Use Control, Option or Command. Delete removes it.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PrivacySettings: View {
    let model: AppModel
    @State private var isCleared = false

    var body: some View {
        Form {
            Section(model.settings.usesCloud ? "What leaves this Mac" : "What stays on this Mac") {
                if model.settings.usesCloud {
                    Text("You turned on Claude. The text of every area you translate goes to Anthropic, never the picture. A live area always stays here. So do areas with a password manager, a notification, a widget or an app on your list. You can change this under Engines.")
                    Text("Reading the text always happens on this Mac.")
                } else {
                    Text("Everything on your screen, unless you turn on the optional cloud engine under Engines. Text is read by Apple Vision or Tesseract, and translated by Apple Translation or the local AI, all on the device.")
                }
                Text("Otherwise Overgloss goes online only to download what you asked for: an AI model from huggingface.co, or a reading language from raw.githubusercontent.com. The site sees your internet address and which file you get. macOS downloads Apple’s languages by itself when you ask for them.")
                Text("Pictures and text are kept in memory only, until you close the translation or stop the live area. The one exception is the history below, if you turn it on. Finished translations are remembered until you quit, so the same text is not translated twice.")
                Text("Apple may collect the app’s name and the language pair, but never the text.")
            }
            Section {
                LabeledContent("Translations in memory") {
                    Button(isCleared ? "Forgotten" : "Forget Now") {
                        model.clearEverything()
                        isCleared = true
                    }.disabled(isCleared)
                }
            }
            HistorySettings(model: model)
        }
        .formStyle(.grouped)
    }
}

private struct AboutSettings: View {
    let model: AppModel
    @State private var isShowingDiagnostics = false
    @State private var isShowingLicences = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let number = info?["CFBundleShortVersionString"] as? String ?? "development"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(number) (\($0))" } ?? number
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Overgloss", value: version)
                LabeledContent("Licence", value: "MIT")
                if let source = URL(string: "https://github.com/s96Work/overgloss") {
                    LabeledContent("Source code") { Link("github.com/s96Work/overgloss", destination: source) }
                }
                LabeledContent("Third-party licences") { Button("Show…") { isShowingLicences = true } }
            }
            Section {
                LabeledContent("Diagnostics") { Button("Show…") { isShowingDiagnostics = true } }
            } footer: {
                Text("Times, counts and error codes. Never text from your screen.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isShowingDiagnostics) {
            TextSheet(title: "Diagnostics", text: report)
        }
        .sheet(isPresented: $isShowingLicences) {
            TextSheet(title: "Third-Party Licences", text: licences)
        }
    }

    private var licences: String {
        let file = Bundle.main.path(forResource: "ThirdParty", ofType: "txt")
        let data = file.flatMap { FileManager.default.contents(atPath: $0) }
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "Not included in this build."
    }

    private var report: String {
        let head = "Overgloss \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        return ([head] + model.log.lines).joined(separator: "\n")
    }
}

/// Shows exactly what will be copied, before it is copied.
private struct TextSheet: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            ScrollView {
                Text(text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Copy") {
                    LocalPasteboard.copy(text)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 340)
    }
}
