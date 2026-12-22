import AppKit
import OverglossCore
import OverglossMac

/// Draws one picture with its translations on top. Used by the overlay and by the setup sample.
@MainActor
final class TranslationCanvas: NSView {
    private let image: CapturedImage
    private let index: Int
    /// Where the picture sits in this view, in points from the top left.
    let region: CGRect
    private let planner = LayoutPlanner(measurer: SystemTextMeasurer())
    private var plan: [PlannedBlock] = []
    private var blocks: [Int: BlockView] = [:]
    var onCopy: (String) -> Void = { _ in }

    /// `index` is the picture's number in the job. The view covers the whole display.
    init(image: CapturedImage, index: Int) {
        self.image = image
        self.index = index
        region = image.placement.local(CGRect(origin: .zero, size: image.size))
        super.init(frame: CGRect(origin: .zero, size: image.placement.display.frame.size))
        // The frozen picture stays below the translations, so they still match after
        // the menu or tooltip that was captured has closed.
        let backdrop = FlippedView(frame: region)
        backdrop.wantsLayer = true
        backdrop.layer?.contents = (image.source as? CGImagePixels)?.image
        backdrop.layer?.contentsGravity = .resize
        backdrop.setAccessibilityElement(false)
        addSubview(backdrop)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// The area taken by the picture and everything drawn around it.
    var usedArea: CGRect { plan.reduce(region) { $0.union($1.frame) } }

    func show(_ snapshot: JobSnapshot) {
        let states = snapshot.blocks.filter { $0.block.image == index }
        let scale = image.placement.display.scale
        let originals = states.map { state in
            LayoutPlanner.Original(
                id: state.id, box: image.placement.local(state.block.box), lineHeight: state.block.lineHeight / scale,
                colors: state.block.colors)
        }
        let items = states.compactMap { state in
            state.translation.map { LayoutPlanner.Item(id: state.id, text: $0) }
        }
        plan = planner.plan(items, originals: originals, canvas: bounds, area: region, keeping: plan)
        let planned = Dictionary(plan.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var kept: Set<Int> = []
        var ordered: [NSView] = []
        for (state, original) in zip(states, originals) {
            let content: BlockView.Content
            if let block = planned[state.id] {
                content = .translation(block)
            } else if state.status == .waiting, !snapshot.phase.isFinished {
                content = .waiting(original.box)
            } else {
                continue
            }
            let view = blocks[state.id] ?? BlockView()
            if view.superview == nil { addSubview(view) }
            blocks[state.id] = view
            view.onCopy = onCopy
            view.show(content, original: state.block.text)
            kept.insert(state.id)
            ordered.append(view)
        }
        for (id, view) in blocks where !kept.contains(id) {
            view.removeFromSuperview()
            blocks[id] = nil
        }
        setAccessibilityChildren(ordered)
    }
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One translated paragraph or label.
@MainActor
final class BlockView: FlippedView {
    enum Content: Equatable {
        case waiting(CGRect)
        case translation(PlannedBlock)
    }

    private var content: Content?
    private var original = ""
    var onCopy: (String) -> Void = { _ in }

    func show(_ content: Content, original: String) {
        guard content != self.content || original != self.original else { return }
        self.content = content
        self.original = original
        wantsLayer = true
        layer?.cornerRadius = 3
        layer?.masksToBounds = true
        switch content {
        case .waiting(let box):
            frame = box
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            startShimmer()
            setAccessibilityElement(false)
        case .translation(let block):
            frame = block.frame
            layer?.removeAnimation(forKey: "shimmer")
            layer?.backgroundColor = NSColor(block.colors.background).cgColor
            toolTip = block.isCut ? block.fullText : nil
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityValue(block.fullText)
            setAccessibilityHelp("Original: \(original)")
            setAccessibilityCustomActions([
                NSAccessibilityCustomAction(name: "Copy translation") { [weak self] in
                    self?.copyTranslation(nil)
                    return true
                },
                NSAccessibilityCustomAction(name: "Copy original") { [weak self] in
                    self?.copyOriginal(nil)
                    return true
                },
            ])
        }
        needsDisplay = true
    }

    private func startShimmer() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = 0.35
        animation.duration = 0.7
        animation.autoreverses = true
        animation.repeatCount = .infinity
        layer?.add(animation, forKey: "shimmer")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard case .translation(let block) = content else { return }
        let attributes = OverlayText.attributes(
            for: block.text, fontSize: block.fontSize, color: NSColor(block.colors.text))
        let text = NSAttributedString(string: block.text, attributes: attributes)
        let room = bounds.insetBy(dx: 2, dy: 1)
        let height = text.boundingRect(with: room.size, options: OverlayText.drawingOptions).height
        // A single short line sits in the middle of its box; anything longer starts at the top.
        let spare = max(0, room.height - height) / 2
        text.draw(with: room.offsetBy(dx: 0, dy: spare), options: OverlayText.drawingOptions, context: nil)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard case .translation = content else { return nil }
        let menu = NSMenu()
        for (title, action) in [
            ("Copy Translation", #selector(copyTranslation(_:))), ("Copy Original", #selector(copyOriginal(_:))),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func copyTranslation(_ sender: Any?) {
        if case .translation(let block) = content { onCopy(block.fullText) }
    }

    @objc private func copyOriginal(_ sender: Any?) { onCopy(original) }
}

extension NSColor {
    convenience init(_ color: PixelColor) {
        self.init(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
    }
}
