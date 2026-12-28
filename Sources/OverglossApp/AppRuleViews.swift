import AppKit
import Observation
import OverglossCore
import SwiftUI

/// Names and icons for the bundle identifiers we remember.
@MainActor
enum AppNames {
    static func name(of app: String) -> String {
        guard let place = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else {
            // On the list from the start, so it needs a name also where it isn't installed.
            return app == "com.apple.MobileSMS" ? tr("Messages") : app
        }
        let name = FileManager.default.displayName(atPath: place.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func icon(of app: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: app).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}

extension DisplayStyle {
    var title: String {
        switch self {
        case .inPlace: tr("On top of the text")
        case .sidePanel: tr("In a side panel")
        }
    }
}

extension AppRule {
    /// For example "Never translated", or "Always Japanese, in a side panel".
    var summary: String {
        if isNeverTranslated { return tr("Never translated") }
        let parts = [source.map { tr("Always \($0.displayName())") }, style?.title, isKeptOutOfHistory ? tr("Not in the history") : nil]
            .compactMap(\.self)
        return parts.enumerated().map { index, part in
            index == 0 ? part : "\(part.prefix(1).lowercased())\(part.dropFirst())"
        }.joined(separator: ", ")
    }
}

/// The app under the translated area, for the toolbar's "Always for this app" menu.
@MainActor
@Observable
final class AppRuleModel {
    private(set) var app: String?
    private(set) var name = ""
    private(set) var rule: AppRule?
    /// Only then is it worth a line in the menu.
    var isHistoryOn = false
    /// Only then can it be kept from the cloud.
    var isCloudOn = false
    var isNeverSent = false
    @ObservationIgnored var setNeverSent: (String, Bool) -> Void = { _, _ in }
    @ObservationIgnored var change: (String, (inout AppRule) -> Void) -> Void = { _, _ in }

    func show(_ app: String?, _ rules: [AppRule]) {
        if app != self.app { name = app.map(AppNames.name) ?? "" }
        self.app = app
        rule = rules.rule(for: app)
    }

    func set(_ edit: (inout AppRule) -> Void) {
        guard let app else { return }
        change(app, edit)
    }
}

struct AppRuleMenu: View {
    let model: AppRuleModel
    let languages: [LanguageTag]

    var body: some View {
        if model.app != nil {
            Menu {
                Section(tr("Always for \(model.name)")) {
                    Menu(tr("Source Language")) {
                        item(tr("Detect Automatically"), model.rule?.source == nil) { $0.source = nil }
                        Divider()
                        ForEach(languages, id: \.self) { language in
                            item(language.displayName(), model.rule?.source?.isSameLanguage(as: language) == true) {
                                $0.source = language
                            }
                        }
                    }
                    Menu(tr("Show Translations")) {
                        item(tr("As in Settings"), model.rule?.style == nil) { $0.style = nil }
                        Divider()
                        ForEach(DisplayStyle.allCases, id: \.self) { style in
                            item(style.title, model.rule?.style == style) { $0.style = style }
                        }
                    }
                    if model.isHistoryOn || model.rule?.isKeptOutOfHistory == true {
                        item(tr("Keep Out of History"), model.rule?.isKeptOutOfHistory == true) { $0.isKeptOutOfHistory.toggle() }
                    }
                    if model.isCloudOn, let app = model.app {
                        if CloudGuard.isPasswordManager(app) {
                            Text(tr("Never Sent to the Cloud"))
                        } else {
                            Button { model.setNeverSent(app, !model.isNeverSent) } label: {
                                if model.isNeverSent { Label(tr("Never Send to the Cloud"), systemImage: "checkmark") } else { Text(tr("Never Send to the Cloud")) }
                            }
                        }
                    }
                    Divider()
                    Button(tr("Never Translate This App")) { model.set { $0.isNeverTranslated = true } }
                }
            } label: {
                Label(tr("Always for this app"), systemImage: "macwindow").labelStyle(.iconOnly)
            }
            .fixedSize()
            .help(tr("Always for \(model.name)"))
            .accessibilityLabel(tr("Always for \(model.name)"))
        }
    }

    private func item(_ title: String, _ isOn: Bool, _ edit: @escaping (inout AppRule) -> Void) -> some View {
        Button { model.set(edit) } label: {
            if isOn { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}

/// The settings page for the overlay and the rules for single apps.
struct OverlaySettings: View {
    let model: AppModel

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker(tr("Show translations"), selection: $model.settings.displayStyle) {
                    ForEach(DisplayStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text(tr("Hold Option to see the original. The side panel also opens when a translation has no room on the screen."))
                    .foregroundStyle(.secondary)
            }
            Section {
                if model.settings.appRules.isEmpty {
                    Text(tr("None yet. Translate something in an app, then use the window button in the toolbar."))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.settings.appRules) { rule in row(rule) }
            } header: {
                Text(tr("Always for one app"))
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ rule: AppRule) -> some View {
        let name = AppNames.name(of: rule.app)
        return HStack(spacing: 10) {
            Group {
                if let icon = AppNames.icon(of: rule.app) {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
                }
            }
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(rule.summary).font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button(tr("Remove")) { model.settings.appRules.removeAll { $0.app == rule.app } }
                .accessibilityLabel(tr("Remove the rule for \(name)"))
        }
    }
}
