import AppKit

// A window of another program that shows changing subtitles, for the tests of live mode:
//
//   SubtitlePlayer <x> <y> <width> <height>      in points from the top left of the main display
//
// It follows commands on its input, one per line, and writes "READY" once and "CLICK" for every click it gets.
//
//   SHOW first line|second line     fades the old text out and the new one in
//   HIDE                            fades the text out
//   MOVE 1                          moves the picture behind the text, MOVE 0 stops it
//
// It ends when its input does.

@MainActor
final class PlayerView: NSView {
    private var lines: [String] = []
    private var next: [String]?
    private var strength: CGFloat = 0
    private var isMoving = false
    private var step = 0
    private var timer: Timer?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { say("CLICK") }

    func run(_ command: String) {
        let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
        switch parts.first {
        case "SHOW": next = parts.dropFirst().first?.split(separator: "|").map(String.init) ?? []
        case "HIDE": next = []
        case "MOVE": isMoving = parts.last == "1"
        default: return
        }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Draws nothing at all while nothing moves: that is what the test of an idle screen needs.
    private func tick() {
        if let coming = next {
            strength = lines.isEmpty ? 0 : max(0, strength - 0.2)
            if strength == 0 {
                lines = coming
                next = nil
            }
        } else if !lines.isEmpty, strength < 1 {
            strength = min(1, strength + 0.2)
        } else if !isMoving {
            timer?.invalidate()
            timer = nil
            return
        }
        if isMoving { step += 1 }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.06, alpha: 1).setFill()
        bounds.fill()
        for index in 0..<14 {
            let speed = CGFloat(index % 5 + 1), size = CGFloat(30 + index * 9)
            let x = (CGFloat(index) * 97 + CGFloat(step) * speed).truncatingRemainder(dividingBy: bounds.width + size) - size
            let y = CGFloat(index * 53 % 100) / 100 * bounds.height - size / 3
            NSColor(hue: CGFloat(index) / 14, saturation: 0.5, brightness: 0.32, alpha: 1).setFill()
            NSBezierPath(ovalIn: CGRect(x: x, y: y, width: size, height: size)).fill()
        }
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let shadow = NSShadow()
        shadow.shadowColor = .black
        shadow.shadowBlurRadius = 3
        for (index, line) in lines.enumerated() {
            let text = NSAttributedString(
                string: line,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 22, weight: .medium), .paragraphStyle: center, .shadow: shadow,
                    .foregroundColor: NSColor(white: 1, alpha: strength),
                ])
            let top = bounds.height - 34 - CGFloat(lines.count - index) * 31
            text.draw(in: CGRect(x: 0, y: top, width: bounds.width, height: 31))
        }
    }
}

func say(_ line: String) { FileHandle.standardOutput.write(Data("\(line)\n".utf8)) }

let numbers = CommandLine.arguments.dropFirst().compactMap(Double.init)
guard numbers.count == 4, let screen = NSScreen.screens.first else { exit(2) }
NSApplication.shared.setActivationPolicy(.accessory)
let frame = CGRect(x: numbers[0], y: screen.frame.height - numbers[1] - numbers[3], width: numbers[2], height: numbers[3])
let view = PlayerView(frame: CGRect(origin: .zero, size: frame.size))
let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
window.contentView = view
window.orderFrontRegardless()
Thread.detachNewThread {
    while let line = readLine() {
        DispatchQueue.main.async { MainActor.assumeIsolated { view.run(line) } }
    }
    exit(0)
}
DispatchQueue.main.async { say("READY") }
NSApplication.shared.run()
