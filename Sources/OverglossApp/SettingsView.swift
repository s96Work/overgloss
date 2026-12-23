import OverglossCore
import OverglossMac
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    enum Page: CaseIterable { case general, languages, overlay, shortcuts, privacy, about }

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
            Tab("Overlay", systemImage: "text.below.photo", value: Page.overlay) { OverlaySettings(model: model) }
            Tab("Shortcuts", systemImage: "keyboard", value: Page.shortcuts) { ShortcutSettings(model: model) }
            Tab("Privacy", systemImage: "lock", value: Page.privacy) { PrivacySettings(model: model) }
            Tab("About", systemImage: "info.circle", value: Page.about) { AboutSettings(model: model) }
        }
        .padding(.top, 14)
        .frame(width: 600, height: 480)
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
            Section("On this Mac") { PairList(model: model) }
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
            Section("What stays on this Mac") {
                Text("Everything. Text is read by Apple Vision and translated by Apple Translation, both on the device. Overgloss makes no network connections. macOS downloads languages when you ask for them.")
                Text("Pictures and text are kept in memory only, until you close the translation. Finished translations are remembered until you quit, so the same text is not translated twice.")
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
        }
        .formStyle(.grouped)
    }
}

private struct AboutSettings: View {
    let model: AppModel
    @State private var isShowingDiagnostics = false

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
                Text("This version contains no third-party code.").foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Diagnostics") { Button("Show…") { isShowingDiagnostics = true } }
            } footer: {
                Text("Times, counts and error codes. Never text from your screen.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isShowingDiagnostics) {
            DiagnosticsSheet(text: report)
        }
    }

    private var report: String {
        let head = "Overgloss \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        return ([head] + model.log.lines).joined(separator: "\n")
    }
}

/// Shows exactly what will be copied, before it is copied.
private struct DiagnosticsSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Diagnostics").font(.headline)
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
