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
    private let layout: OverlayLayout
    private(set) var plan: [PlannedBlock] = []
    private var originals: [Int: CGRect] = [:]
    private let markLayer = CAShapeLayer()
    private var blocks: [Int: BlockView] = [:]
    var onCopy: (String) -> Void = { _ in }
    /// Reads a block aloud, the original if true.
    var onRead: (Int, Bool) -> Void = { _, _ in }
    var isReading: () -> Bool = { false }

    /// `index` is the picture's number in the job. The view covers the whole display.
    init(
        image: CapturedImage, index: Int,
        highContrast: Bool = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    ) {
        layout = OverlayLayout(measurer: SystemTextMeasurer(), rules: highContrast ? .highContrast : .init())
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
        wantsLayer = true
        markLayer.fillColor = nil
        markLayer.strokeColor = NSColor.controlAccentColor.cgColor
        markLayer.lineWidth = 3
        markLayer.zPosition = 1
        layer?.addSublayer(markLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// The area taken by the picture and everything drawn around it.
    var usedArea: CGRect { plan.reduce(region) { $0.union($1.frame) } }

    /// False while the translations are in the side panel only.
    var showsTranslations = true {
        didSet { if showsTranslations != oldValue { hideOrShow() } }
    }
    /// True while the user looks at the original.
    var isPeeking = false {
        didSet { if isPeeking != oldValue { hideOrShow() } }
    }
    /// Blocks whose translation had no room, even at the smallest size. Of some not even a part is drawn.
    private(set) var cutBlocks: Set<Int> = []
    /// Blocks chosen in the side panel.
    var marked: Set<Int> = [] {
        didSet { if marked != oldValue { drawMarks() } }
    }

    func show(_ snapshot: JobSnapshot) {
        let states = snapshot.blocks.filter { $0.block.image == index }
        plan = layout.plan(states, placement: image.placement, canvas: bounds, area: region, keeping: plan)
        let planned = Dictionary(plan.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        cutBlocks = Set(states.filter { $0.translation != nil && planned[$0.id]?.isCut != false }.map(\.id))
        originals = Dictionary(
            states.map { ($0.id, image.placement.local($0.block.box)) }, uniquingKeysWith: { first, _ in first })

        var kept: Set<Int> = []
        var ordered: [NSView] = []
        for state in states {
            let content: BlockView.Content
            if let block = planned[state.id] {
                content = .translation(block)
            } else if state.status == .waiting, !snapshot.phase.isFinished {
                content = .waiting(image.placement.local(state.block.box))
            } else {
                continue
            }
            let view = blocks[state.id] ?? BlockView()
            if view.superview == nil { addSubview(view) }
            blocks[state.id] = view
            view.onCopy = onCopy
            view.isReading = isReading
            view.onRead = { [weak self] in self?.onRead(state.id, $0) }
            view.show(content, original: state.block.text)
            kept.insert(state.id)
            ordered.append(view)
        }
        for (id, view) in blocks where !kept.contains(id) {
            view.removeFromSuperview()
            blocks[id] = nil
        }
        reading = ordered
        hideOrShow()
        drawMarks()
    }

    private var reading: [NSView] = []

    private func hideOrShow() {
        for view in blocks.values {
            view.isHidden = !showsTranslations
            // Only invisible: VoiceOver keeps its place while Option is held.
            view.alphaValue = isPeeking ? 0 : 1
        }
        setAccessibilityChildren(showsTranslations ? reading : [])
    }

    private func drawMarks() {
        let path = CGMutablePath()
        for id in marked.sorted() {
            let shown = showsTranslations ? plan.first { $0.id == id }?.frame : nil
            guard let box = shown ?? originals[id] else { continue }
            path.addRoundedRect(in: box.insetBy(dx: -4, dy: -4), cornerWidth: 5, cornerHeight: 5)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        markLayer.path = path
        CATransaction.commit()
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
    var onRead: (Bool) -> Void = { _ in }
    var isReading: () -> Bool = { false }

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
            // In one go: help texts come late, and many people switch them off.
            setAccessibilityValue(BlockSpeech.text(translation: block.fullText, original: original))
            setAccessibilityCustomActions([
                NSAccessibilityCustomAction(name: tr("Copy translation")) { [weak self] in
                    self?.copyTranslation(nil)
                    return true
                },
                NSAccessibilityCustomAction(name: tr("Copy original")) { [weak self] in
                    self?.copyOriginal(nil)
                    return true
                },
            ])
        }
        needsDisplay = true
    }

    /// Shows the same translation in another place. Nothing is drawn again.
    func move(to block: PlannedBlock) {
        content = .translation(block)
        frame = block.frame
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
        OverlayText.draw(block, in: bounds.size)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard case .translation = content else { return nil }
        let menu = NSMenu()
        // While reading, either of the two stops it.
        let reading: [(String, Selector)] =
            isReading()
            ? [(tr("Stop Reading"), #selector(readTranslation(_:)))]
            : [(tr("Read Translation Aloud"), #selector(readTranslation(_:))), (tr("Read Original Aloud"), #selector(readOriginal(_:)))]
        for (title, action) in [
            (tr("Copy Translation"), #selector(copyTranslation(_:))), (tr("Copy Original"), #selector(copyOriginal(_:))),
        ] + reading {
            if action == reading[0].1 { menu.addItem(.separator()) }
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
    @objc private func readTranslation(_ sender: Any?) { onRead(false) }
    @objc private func readOriginal(_ sender: Any?) { onRead(true) }
}
