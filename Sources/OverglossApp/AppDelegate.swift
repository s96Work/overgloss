import AppKit
import OverglossCore
import OverglossMac

/// Connects the parts: settings, menu, shortcuts, translating and windows.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private lazy var windows = AppWindows(model: model)
    private lazy var translation = TranslationController(model: model, windows: windows)
    private lazy var live = LiveController(model: model, windows: windows, translation: translation)
    private var menu: StatusMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(target: self)
        menu = StatusMenu(
            model: model, live: live,
            actions: StatusMenu.Actions(
                perform: { [weak self] in self?.perform($0) },
                hasLastArea: { [weak self] in self?.translation.lastArea != nil },
                pickContent: { [weak self] in self?.translation.pickContent() },
                openSettings: { [weak self] in self?.windows.showSettings() },
                openSetup: { [weak self] in self?.windows.showSetup() },
                reportProblem: { [weak self] in self?.windows.showSettings(.about, isReporting: true) }))
        model.perform = { [weak self] in self?.perform($0) }
        model.showHistory = { [weak self] in self?.windows.showHistory() }
        model.registerShortcuts()
        Task {
            await model.refresh()
            if model.settings.usesCloud { await model.cloud.readKeyEarly() }
        }
        if model.settings.setupStep != .done { windows.showSetup() }
    }

    /// A shortcut or its menu entry.
    private func perform(_ action: ShortcutAction) {
        switch action {
        case .area: translation.translateArea()
        case .lastArea: translation.translateLastArea()
        case .display: translation.translateDisplay()
        case .window: translation.translateWindow()
        case .live: live.toggle()
        case .stopLive: live.stopByUser()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await model.refresh() }
    }

    /// Opening the app again, from Finder for example, when it already runs.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if model.settings.setupStep == .done { windows.showSettings() } else { windows.showSetup() }
        return false
    }

    @objc func openSettings(_ sender: Any?) { windows.showSettings() }
}

/// A menu bar app shows no main menu, but its key equivalents still work in our windows.
@MainActor
enum MainMenu {
    static func make(target: AppDelegate) -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem()
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        let settings = NSMenuItem(
            title: tr("Settings…"), action: #selector(AppDelegate.openSettings(_:)), keyEquivalent: ",")
        settings.target = target
        add("Overgloss", [
            settings,
            NSMenuItem(title: tr("Quit Overgloss"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        add(tr("Edit"), [
            NSMenuItem(title: tr("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: tr("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: tr("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: tr("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ])
        add(tr("Window"), [
            NSMenuItem(title: tr("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
            NSMenuItem(title: tr("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
        ])
        return main
    }
}
