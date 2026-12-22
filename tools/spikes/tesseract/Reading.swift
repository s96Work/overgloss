// Spike S6a: the static Tesseract on lines drawn with macOS's own fonts.
//   ocr MODELS_FOLDER
import AppKit

let models = URL(filePath: CommandLine.arguments[1])
nonisolated(unsafe) let files: [String: NSData] = Dictionary(uniqueKeysWithValues: ["ben", "hin", "mar", "tam", "heb", "urd", "eng", "hinbest", "urdbest"].map {
    ($0, NSData(contentsOf: models.appending(path: "\($0).traineddata"))!)
})

func read(_ image: CGImage, _ langs: String, invert: Bool = false) -> (String, Int) {
    let pixels = grey(image, invert: invert)
    let used = langs.split(separator: "+").map { files[String($0)]! }
    var confidence: Int32 = 0
    let text = og_read_line(pixels, Int32(image.width), Int32(image.height), langs,
                            used.map { Optional($0.bytes) }, used.map(\.length), Int32(used.count), &confidence)!
    defer { free(text) }
    return (String(cString: text), Int(confidence))
}

func hasLatinOrDigits(_ text: String) -> Bool { text.unicodeScalars.contains { $0.isASCII && $0.properties.isAlphabetic || ("0"..."9").contains($0) } }

let looks: [(name: String, scale: CGFloat, dark: Bool, enlarge: Bool, invert: Bool)] = [
    ("2x light", 2, false, false, false), ("2x dark", 2, true, false, false), ("2x dark, inverted first", 2, true, false, true),
    ("1x light, enlarged 2x", 1, false, true, false), ("1x light", 1, false, false, false),
]
@main struct Reading {
    static func main() {
        for script in otherScripts {
            print("== \(script.code), fonts: \(draw(script.lines.map(\.text), scale: 2, dark: false).fonts.joined(separator: " "))")
            for look in looks {
                var plain = Score(), mixed = Score(), marathi = Score(), alone = Score()
                for line in script.lines {
                    let page = draw([line.text], scale: look.scale, dark: look.dark)
                    let image = look.enlarge ? enlarged(page.image, by: 2) : page.image
                    let english = hasLatinOrDigits(line.text)
                    let (got, confidence) = read(image, script.model + (english ? "+eng" : ""), invert: look.invert)
                    if english { mixed.add(expected: line.text, got: got) } else { plain.add(expected: line.text, got: got) }
                    if english { alone.add(expected: line.text, got: read(image, script.model, invert: look.invert).0) }
                    if look.name == "2x light", normal(got) != normal(line.text) { print("   \(confidence) wanted '\(line.text)' got '\(got)'") }
                    if script.code == "hi", english { marathi.add(expected: line.text, got: read(image, "mar+eng", invert: look.invert).0) }
                }
                print("\(look.name): plain \(plain.text)")
                print("\(look.name): mixed \(mixed.text)")
                print("\(look.name): mixed without the English model \(alone.text)")
                if ["hi", "ur"].contains(script.code) {
                var plain = Score(), mixed = Score()
                for line in script.lines {
                    let page = draw([line.text], scale: look.scale, dark: look.dark)
                    let image = look.enlarge ? enlarged(page.image, by: 2) : page.image
                    let english = hasLatinOrDigits(line.text)
                    let got = read(image, script.model + "best" + (english ? "+eng" : ""), invert: look.invert).0
                    if english { mixed.add(expected: line.text, got: got) } else { plain.add(expected: line.text, got: got) }
                    if look.name == "2x light", normal(got) != normal(line.text) { print("   large model: wanted '\(line.text)' got '\(got)'") }
                }
                print("\(look.name): plain, large model \(plain.text)")
                print("\(look.name): mixed, large model \(mixed.text)")
            }
            if script.code == "hi" { print("\(look.name): mixed, Marathi model \(marathi.text)") }
            }
        }
        let sample = otherScripts.flatMap { [$0.lines[0].text, $0.lines[14].text] }
        printPicture("scripts", draw(sample, scale: 1, dark: false).image)
    }
}
