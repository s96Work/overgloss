import AppKit
import OverglossCore
import OverglossMac

/// The menu bar item. Built again each time it opens, so it is always current.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    struct Actions {
        let perform: (ShortcutAction) -> Void
        let hasLastArea: () -> Bool
        let pickContent: () -> Void
        let openSettings: () -> Void
        let openSetup: () -> Void
        let reportProblem: () -> Void
    }

    private let model: AppModel
    private let actions: Actions
    private let live: LiveController
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init(model: AppModel, live: LiveController, actions: Actions) {
        self.model = model
        self.live = live
        self.actions = actions
        super.init()
        showIcon()
        model.engineChanged = { [weak self] in self?.showIcon() }
        live.changed = { [weak self] in self?.showIcon() }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    /// Filled while live mode follows an area, and with a small cloud for as long as text goes there.
    private func showIcon() {
        let area = !live.isRunning ? "" : live.isPaused ? ", live area paused" : ", live area on"
        let words = "Overgloss\(area)" + (model.settings.usesCloud ? ", text goes to Claude in the cloud" : "")
        let image = NSImage(
            systemSymbolName: live.isRunning ? "character.bubble.fill" : "character.bubble", accessibilityDescription: words)
        image?.isTemplate = true
        if model.settings.usesCloud, let image {
            item.length = NSStatusItem.variableLength
            item.button?.image = CloudBadge.menuBarIcon(image)
        } else {
            item.length = NSStatusItem.squareLength
            item.button?.image = image
        }
        item.button?.toolTip = words
        item.button?.setAccessibilityLabel(words)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(entry("Translate Area", .area))
        // Without an action macOS shows it in grey.
        let last = entry("Translate Last Area Again", .lastArea)
        if !actions.hasLastArea() { last.action = nil }
        menu.addItem(last)
        menu.addItem(entry("Translate Display", .display))
        menu.addItem(entry("Translate Window", .window))
        if !model.isPermitted {
            menu.addItem(entry("Pick a Window…", #selector(pickContent)))
            menu.addItem(entry("Allow Screen Recording…", #selector(openSetup)))
        }
        menu.addItem(.separator())
        if live.isRunning {
            menu.addItem(entry(live.isPaused ? "Resume Live Area" : "Pause Live Area", .live))
            menu.addItem(entry("Stop Live Area", .stopLive))
        } else {
            menu.addItem(entry("Live Area…", .live))
        }
        menu.addItem(.separator())
        menu.addItem(targetMenu())
        if model.settings.cloud.isOn {
            let cloud = entry("Send Text to Claude", #selector(toggleCloud))
            cloud.state = model.settings.usesCloud ? .on : .off
            menu.addItem(cloud)
        }
        menu.addItem(.separator())
        if model.settings.history.isOn || model.history.hasEntries {
            menu.addItem(entry("History…", #selector(openHistory)))
        }
        let settings = entry("Settings…", #selector(openSettings))
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(entry("Setup Guide…", #selector(openSetup)))
        menu.addItem(entry("Report a Problem…", #selector(reportProblem)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Overgloss", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func entry(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    /// Something that has a global shortcut, and shows it.
    private func entry(_ title: String, _ action: ShortcutAction) -> NSMenuItem {
        let item = entry(title, #selector(performShortcut(_:)))
        item.representedObject = action
        if let shortcut = model.settings[action], !model.settings.duplicateShortcuts.contains(action) {
            item.keyEquivalent = shortcut.menuKey
            item.keyEquivalentModifierMask = shortcut.eventModifiers
        }
        return item
    }

    private func targetMenu() -> NSMenuItem {
        let holder = NSMenuItem(
            title: "Translate into \(model.settings.target.displayName())", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let languages = model.translatable.isEmpty ? [model.settings.target] : model.translatable
        // About a hundred languages would be one very long list.
        let more = languages.filter { language in
            !language.isSameLanguage(as: model.settings.target) && !model.appleLanguages.isEmpty
                && !model.appleLanguages.contains { $0.isSameLanguage(as: language) }
        }
        add(languages.filter { !more.contains($0) }, to: menu)
        if !more.isEmpty {
            let entry = NSMenuItem(title: "More with Local AI", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            add(more, to: submenu)
            entry.submenu = submenu
            menu.addItem(.separator())
            menu.addItem(entry)
        }
        holder.submenu = menu
        return holder
    }

    private func add(_ languages: [LanguageTag], to menu: NSMenu) {
        for language in languages {
            let choice = NSMenuItem(
                title: language.displayName(), action: #selector(chooseTarget(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = language.bcp47
            choice.state = language.isSameLanguage(as: model.settings.target) ? .on : .off
            menu.addItem(choice)
        }
    }

    // Not `perform`: every NSObject has one, and `#selector` couldn't tell them apart.
    @objc private func performShortcut(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ShortcutAction else { return }
        actions.perform(action)
    }
    @objc private func pickContent() { actions.pickContent() }
    @objc private func openHistory() { model.showHistory() }
    @objc private func openSettings() { actions.openSettings() }
    @objc private func openSetup() { actions.openSetup() }
    @objc private func reportProblem() { actions.reportProblem() }
    /// Back to the Mac's own engines with one click, and to the cloud again.
    @objc private func toggleCloud() { model.settings.toggleCloud() }
    @objc private func chooseTarget(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        model.settings.target = LanguageTag(bcp47: code)
    }
}
