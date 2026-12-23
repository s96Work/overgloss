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
    private var downloadFinished: ((Bool) -> Void)?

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

    /// With a page, the window opens there, also when it is open already.
    func showSettings(_ page: SettingsView.Page? = nil) {
        if page != nil {
            settings?.close()
            settings = nil
        }
        let window = settings ?? make("Overgloss Settings", SettingsView(model: model, page: page ?? .general) { [weak self] in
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
        downloadFinished = finished
        let window = make("Download Languages", DownloadWindowView(pair: pair) { [weak self] isDone in
            self?.finishDownload(isDone)
            self?.download?.close()
        })
        downloadClosed = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishDownload(false) }
        }
        download = window
        present(window)
    }

    /// Only the first answer counts: closing the window after a download isn't a "no".
    private func finishDownload(_ isDone: Bool) {
        if let token = downloadClosed { NotificationCenter.default.removeObserver(token) }
        downloadClosed = nil
        let finished = downloadFinished
        downloadFinished = nil
        finished?(isDone)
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
