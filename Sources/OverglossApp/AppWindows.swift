import AppKit
import OverglossCore
import SwiftUI

/// The app's normal windows. Each exists once.
@MainActor
final class AppWindows {
    private let model: AppModel
    private var setup: NSWindow?
    private var settings: NSWindow?
    private var download: NSWindow?
    private var downloadClosed: NSObjectProtocol?

    init(model: AppModel) { self.model = model }

    func showSetup(at step: SetupStep? = nil) {
        if let step {
            model.settings.setupStep = step
        } else if model.settings.setupStep == .done {
            model.settings.setupStep = .welcome
        }
        let window = setup ?? make("Welcome to Overgloss", SetupView(model: model) { [weak self] in
            self?.setup?.close()
        })
        setup = window
        present(window)
    }

    func showSettings() {
        let window = settings ?? make("Overgloss Settings", SettingsView(model: model) { [weak self] in
            self?.settings?.close()
            self?.showSetup(at: .welcome)
        })
        settings = window
        present(window)
    }

    /// Asks the system to download a pair. `finished` gets false when the user closed the window
    /// or said no.
    func showDownload(_ pair: LanguagePair, finished: @escaping (Bool) -> Void) {
        download?.close()
        var finished: ((Bool) -> Void)? = finished
        let window = make("Download Languages", DownloadWindowView(pair: pair) { [weak self] isDone in
            finished?(isDone)
            finished = nil
            self?.download?.close()
        })
        downloadClosed = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                finished?(false)
                finished = nil
                if let token = self?.downloadClosed { NotificationCenter.default.removeObserver(token) }
                self?.downloadClosed = nil
            }
        }
        download = window
        present(window)
    }

    private func make(_ title: String, _ content: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func present(_ window: NSWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
