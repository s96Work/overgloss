import AppKit
import OverglossCore
import OverglossMac

/// A small dialog we draw ourselves, so the first try doesn't depend on what is on the screen.
/// The strings are our own.
struct SampleText {
    let language: LanguageTag
    let title: String
    let message: [String]
    let buttons: [String]

    var lines: [String] { [title] + message + buttons }

    static let all = [
        SampleText(
            language: .korean, title: "변경한 내용을 저장할까요?",
            message: ["저장하지 않으면 마지막으로 저장한 뒤에", "바꾼 내용이 모두 사라집니다."], buttons: ["저장 안 함", "취소", "저장"]),
        SampleText(
            language: .english, title: "Do you want to save the changes?",
            message: ["If you don’t save, everything you changed", "since the last save will be lost."],
            buttons: ["Don’t Save", "Cancel", "Save"]),
        SampleText(
            language: .japanese, title: "変更内容を保存しますか？",
            message: ["保存しないと、前回の保存より後に", "変更した内容はすべて失われます。"], buttons: ["保存しない", "キャンセル", "保存"]),
        SampleText(
            language: LanguageTag(bcp47: "zh-Hans"), title: "要保存更改吗？",
            message: ["如果不保存，上次保存之后", "所做的更改将全部丢失。"], buttons: ["不保存", "取消", "保存"]),
        SampleText(
            language: LanguageTag(bcp47: "es"), title: "¿Quieres guardar los cambios?",
            message: ["Si no los guardas, perderás todo lo que", "cambiaste desde la última vez."],
            buttons: ["No guardar", "Cancelar", "Guardar"]),
        SampleText(
            language: LanguageTag(bcp47: "fr"), title: "Voulez-vous enregistrer les modifications ?",
            message: ["Sinon, tout ce que vous avez modifié depuis", "le dernier enregistrement sera perdu."],
            buttons: ["Ne pas enregistrer", "Annuler", "Enregistrer"]),
        SampleText(
            language: LanguageTag(bcp47: "de"), title: "Möchten Sie die Änderungen sichern?",
            message: ["Wenn Sie nicht sichern, geht alles verloren,", "was Sie seit dem letzten Mal geändert haben."],
            buttons: ["Nicht sichern", "Abbrechen", "Sichern"]),
    ]

    /// A language the user reads if we have it, otherwise Korean or English.
    static func best(for preferences: LanguagePreferences) -> SampleText {
        let usable = all.filter { !$0.language.isSameLanguage(as: preferences.target) }
        for language in preferences.reads {
            if let match = usable.first(where: { $0.language.isSameLanguage(as: language) }) { return match }
        }
        return usable.first ?? all[0]
    }
}

@MainActor
enum SampleImage {
    static let size = CGSize(width: 440, height: 190)

    /// Drawn at 2x, like a Retina capture.
    static func make(_ sample: SampleText, dark: Bool = false) -> CapturedImage? {
        let scale: CGFloat = 2
        guard
            let context = CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }

        let ink = dark ? NSColor.white : NSColor.black
        (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.97, alpha: 1)).setFill()
        NSRect(origin: .zero, size: size).fill()
        func draw(_ text: String, _ point: CGPoint, _ font: NSFont, _ color: NSColor) {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]).draw(at: point)
        }
        draw(sample.title, CGPoint(x: 24, y: 22), .boldSystemFont(ofSize: 15), ink)
        for (index, line) in sample.message.enumerated() {
            draw(line, CGPoint(x: 24, y: 54 + CGFloat(index) * 19), .systemFont(ofSize: 13), ink)
        }
        var right = size.width - 24
        for (index, title) in sample.buttons.reversed().enumerated() {
            let font = NSFont.systemFont(ofSize: 13)
            let width = NSAttributedString(string: title, attributes: [.font: font]).size().width
            let frame = NSRect(x: right - width - 28, y: 136, width: width + 28, height: 28)
            let isMain = index == 0
            (isMain ? NSColor(srgbRed: 0, green: 0.4, blue: 0.9, alpha: 1) : NSColor(white: dark ? 0.32 : 0.87, alpha: 1))
                .setFill()
            NSBezierPath(roundedRect: frame, xRadius: 7, yRadius: 7).fill()
            draw(title, CGPoint(x: frame.minX + 14, y: frame.minY + 6), font, isMain ? .white : ink)
            right = frame.minX - 10
        }
        guard let image = context.makeImage() else { return nil }
        let display = DisplayGeometry(id: 0, frame: CGRect(origin: .zero, size: size), scale: scale)
        return CapturedImage(
            source: CGImagePixels(image), placement: ImagePlacement(display: display),
            windows: [AppArea(frame: CGRect(x: 0, y: 0, width: image.width, height: image.height), app: nil)])
    }
}
