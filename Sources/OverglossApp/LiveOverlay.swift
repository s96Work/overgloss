import AppKit
import Observation
import OverglossCore
import OverglossMac
import SwiftUI

/// A panel of live mode. It never takes the keyboard, so the app below keeps working as if it weren't there.
final class LivePanel: NSPanel {
    /// Without `takesClicks`, every click goes to whatever is below.
    init(content: NSView, frame: CGRect, takesClicks: Bool) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Below the overlay of a one-shot translation, which covers the whole display. The badge is on top.
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - (takesClicks ? 2 : 3))
        // Transient: hidden while Mission Control moves the windows, whose translations would stay behind.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        // A shadow would reach into the area, and macOS would draw that part again for every captured frame.
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // macOS saves pictures of windows it may restore later.
        isRestorable = false
        animationBehavior = .none
        ignoresMouseEvents = !takesClicks
        allowsToolTipsWhenApplicationIsInactive = true
        contentView = content
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Draws the border of the area and the translations. Covers the whole display.
@MainActor
final class LiveCanvas: FlippedView {
    private var layout: LiveLayout
    private var blocks: [Int: BlockView] = [:]
    /// Told about everything that is drawn, moved or removed, for tests.
    var onChange: (LiveLayout.Change) -> Void = { _ in }
    var plan: [PlannedBlock] { layout.plan }

    /// `area` is in points from the display's top left corner.
    init(
        size: CGSize, area: CGRect, highContrast: Bool = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    ) {
        layout = LiveLayout(measurer: SystemTextMeasurer(), rules: highContrast ? .highContrast : .init())
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        setAccessibilityElement(false)
        // Around the area and not inside it. A dark and a light line can be seen on anything.
        for (distance, color) in [(1.0, NSColor.controlAccentColor), (2.0, NSColor.white.withAlphaComponent(0.7))] {
            let border = CAShapeLayer()
            border.fillColor = nil
            border.strokeColor = color.cgColor
            border.lineWidth = 1
            border.path = CGPath(
                roundedRect: area.insetBy(dx: -distance, dy: -distance), cornerWidth: 3, cornerHeight: 3, transform: nil)
            layer?.addSublayer(border)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Touches only what changed.
    func show(_ snapshot: LiveSnapshot) {
        let changes = layout.update(snapshot, canvas: bounds)
        guard !changes.isEmpty else { return }
        for change in changes {
            switch change {
            case .draw(let block):
                let view = blocks[block.id] ?? BlockView()
                if view.superview == nil { addSubview(view) }
                blocks[block.id] = view
                view.onCopy = { LocalPasteboard.copy($0) }
                let original = snapshot.blocks.first { $0.id == block.id }?.block.text ?? ""
                view.show(.translation(block), original: original)
            case .move(let block):
                blocks[block.id]?.move(to: block)
            case .remove(let id):
                blocks.removeValue(forKey: id)?.removeFromSuperview()
            }
            onChange(change)
        }
        setAccessibilityChildren(plan.compactMap { blocks[$0.id] })
    }
}

/// What the badge says.
@MainActor
@Observable
final class LiveModel {
    fileprivate(set) var title = ""
    fileprivate(set) var isPaused = false
    fileprivate(set) var problem: OverglossError?
    /// Between two subtitles there is no text. The badge goes on naming the languages instead of changing each time.
    @ObservationIgnored private var languages: (source: LanguageTag, target: LanguageTag)?

    func reset() { languages = nil }

    func show(_ snapshot: LiveSnapshot?, isPaused: Bool, problem stopped: OverglossError?) {
        let problem = stopped ?? (isPaused ? nil : snapshot?.problem)
        if let snapshot, let source = snapshot.sources.first { languages = (source, snapshot.target) }
        let title =
            if stopped != nil { tr("Live area stopped") } else if isPaused { tr("Live area paused") } else if let languages {
                tr("Live: \(languages.source.displayName()) to \(languages.target.displayName())")
            } else if problem != nil { tr("Live area") } else if let blocks = snapshot?.blocks, !blocks.isEmpty {
                blocks.contains { $0.status == .waiting } ? tr("Live: translating…") : tr("Live: nothing to translate")
            } else {
                tr("Live: waiting for text")
            }
        // Setting the same value again would still draw the badge again.
        if title != self.title { self.title = title }
        if isPaused != self.isPaused { self.isPaused = isPaused }
        if problem != self.problem { self.problem = problem }
    }
}

/// The small control beside the area.
struct LiveBadge: View {
    enum Action {
        case pause, stop, fix(OverglossError.Action)
    }

    let model: LiveModel
    let perform: (Action) -> Void

    var body: some View {
        EqualRows(spacing: 6) {
            HStack(spacing: 8) {
                Text(model.title).fontWeight(.medium)
                Spacer(minLength: 4)
                Button { perform(.pause) } label: { Image(systemName: model.isPaused ? "play.fill" : "pause.fill") }
                    .help(model.isPaused ? tr("Resume") : tr("Pause"))
                    .accessibilityLabel(model.isPaused ? tr("Resume live area") : tr("Pause live area"))
                Button { perform(.stop) } label: { Image(systemName: "xmark") }
                    .help(tr("Stop"))
                    .accessibilityLabel(tr("Stop live area"))
            }
            if let problem = model.problem {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    Text(problem.userMessage).frame(maxWidth: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let action = problem.suggestedAction, Self.offers(action) {
                        Button(action.title) { perform(.fix(action)) }.buttonStyle(.bordered)
                    }
                }
            }
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .floating(RoundedRectangle(cornerRadius: 10), isPlain: true)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Live area"))
    }

    /// The other actions need a menu, which the menu bar has, or are about the cloud, which live mode never uses.
    static func offers(_ action: OverglossError.Action) -> Bool {
        switch action {
        case .changeTarget, .chooseSource, .translateOnThisMac, .openCloudSettings, .useCheaperCloudModel: false
        default: true
        }
    }
}

/// Takes clicks without asking for the keyboard first, and says when its size changed.
@MainActor
final class LiveBadgeHost: NSHostingView<LiveBadge> {
    var onResize: () -> Void = {}
    private var isWaiting = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        guard !isWaiting else { return }
        isWaiting = true
        DispatchQueue.main.async { [weak self] in
            self?.isWaiting = false
            self?.onResize()
        }
    }
}
