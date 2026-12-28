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
        let area = !live.isRunning ? nil : live.isPaused ? tr("live area paused") : tr("live area on")
        let cloud = model.settings.usesCloud ? tr("text goes to Claude in the cloud") : nil
        let words = ["Overgloss", area, cloud].compactMap(\.self).joined(separator: ", ")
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
        menu.addItem(entry(tr("Translate Area"), .area))
        // Without an action macOS shows it in grey.
        let last = entry(tr("Translate Last Area Again"), .lastArea)
        if !actions.hasLastArea() { last.action = nil }
        menu.addItem(last)
        menu.addItem(entry(tr("Translate Display"), .display))
        menu.addItem(entry(tr("Translate Window"), .window))
        if !model.isPermitted {
            menu.addItem(entry(tr("Pick a Window…"), #selector(pickContent)))
            menu.addItem(entry(tr("Allow Screen Recording…"), #selector(openSetup)))
        }
        menu.addItem(.separator())
        if live.isRunning {
            menu.addItem(entry(live.isPaused ? tr("Resume Live Area") : tr("Pause Live Area"), .live))
            menu.addItem(entry(tr("Stop Live Area"), .stopLive))
        } else {
            menu.addItem(entry(tr("Live Area…"), .live))
        }
        menu.addItem(.separator())
        menu.addItem(targetMenu())
        if model.settings.cloud.isOn {
            let cloud = entry(tr("Send Text to Claude"), #selector(toggleCloud))
            cloud.state = model.settings.usesCloud ? .on : .off
            menu.addItem(cloud)
        }
        menu.addItem(.separator())
        if model.settings.history.isOn || model.history.hasEntries {
            menu.addItem(entry(tr("History…"), #selector(openHistory)))
        }
        let settings = entry(tr("Settings…"), #selector(openSettings))
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(entry(tr("Setup Guide…"), #selector(openSetup)))
        menu.addItem(entry(tr("Report a Problem…"), #selector(reportProblem)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: tr("Quit Overgloss"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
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
            title: tr("Translate into \(model.settings.target.displayName())"), action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let languages = model.translatable.isEmpty ? [model.settings.target] : model.translatable
        // About a hundred languages would be one very long list.
        let more = languages.filter { language in
            !language.isSameLanguage(as: model.settings.target) && !model.appleLanguages.isEmpty
                && !model.appleLanguages.contains { $0.isSameLanguage(as: language) }
        }
        add(languages.filter { !more.contains($0) }, to: menu)
        if !more.isEmpty {
            let entry = NSMenuItem(title: tr("More with Local AI"), action: nil, keyEquivalent: "")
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
