import AppKit
import OverglossCore
import OverglossMac

/// The menu bar item. Built again each time it opens, so it is always current.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    struct Actions {
        let translateArea: () -> Void
        let translateDisplay: () -> Void
        let translateWindow: () -> Void
        let pickContent: () -> Void
        let openSettings: () -> Void
        let openSetup: () -> Void
    }

    private let model: AppModel
    private let actions: Actions
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init(model: AppModel, actions: Actions) {
        self.model = model
        self.actions = actions
        super.init()
        let image = NSImage(systemSymbolName: "character.bubble", accessibilityDescription: "Overgloss")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "Overgloss"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(entry("Translate Area", #selector(translateArea), model.settings.areaShortcut))
        menu.addItem(entry("Translate Display", #selector(translateDisplay), model.settings.displayShortcut))
        menu.addItem(entry("Translate Window", #selector(translateWindow), model.settings.windowShortcut))
        if !model.isPermitted {
            menu.addItem(entry("Pick a Window…", #selector(pickContent), nil))
            menu.addItem(entry("Allow Screen Recording…", #selector(openSetup), nil))
        }
        menu.addItem(.separator())
        menu.addItem(targetMenu())
        menu.addItem(.separator())
        if model.settings.history.isOn || model.history.hasEntries {
            menu.addItem(entry("History…", #selector(openHistory), nil))
        }
        let settings = entry("Settings…", #selector(openSettings), nil)
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(entry("Setup Guide…", #selector(openSetup), nil))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Overgloss", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func entry(_ title: String, _ action: Selector, _ shortcut: Shortcut?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: shortcut?.menuKey ?? "")
        item.target = self
        if let shortcut { item.keyEquivalentModifierMask = shortcut.eventModifiers }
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

    @objc private func translateArea() { actions.translateArea() }
    @objc private func translateDisplay() { actions.translateDisplay() }
    @objc private func translateWindow() { actions.translateWindow() }
    @objc private func pickContent() { actions.pickContent() }
    @objc private func openHistory() { model.showHistory() }
    @objc private func openSettings() { actions.openSettings() }
    @objc private func openSetup() { actions.openSetup() }
    @objc private func chooseTarget(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        model.settings.target = LanguageTag(bcp47: code)
    }
}
