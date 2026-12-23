import Foundation
import OverglossCore

/// One file of Tesseract's language data. Pinned, so that everybody gets the same one.
public struct ReadingData: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable {
        /// Smaller and quicker, and as good for most languages.
        case fast
        case best
    }

    /// Tesseract's own name: "ben".
    public let name: String
    public let kind: Kind
    public let bytes: Int64
    public let sha256: String

    /// The last commits of the two repositories. Both are under the Apache 2.0 licence.
    static let revisions: [Kind: String] = [
        .fast: "87416418657359cb625c412a48b6e1d6d41c29bd", .best: "e12c65a915945e4c28e237a9b52bc4a8f39a0cec",
    ]

    init(_ name: String, _ kind: Kind, _ bytes: Int64, _ sha256: String) {
        self.name = name
        self.kind = kind
        self.bytes = bytes
        self.sha256 = sha256
    }

    var revision: String { Self.revisions[kind] ?? "" }
    /// "ben@e12c65a9". The helper takes the name from the part before the sign.
    public var id: String { "\(name)@\(revision.prefix(8))" }
    public var fileName: String { "\(name)-\(kind.rawValue)-\(revision.prefix(8)).traineddata" }
    public var address: URL {
        URL(string: "https://raw.githubusercontent.com/tesseract-ocr/tessdata_\(kind.rawValue)/\(revision)/\(name).traineddata")
            ?? URL(fileURLWithPath: "/")
    }
}

/// How well a language is read, as measured. docs/09 has the numbers.
public enum ReadingLevel: String, Sendable, Comparable {
    /// Not good enough to offer.
    case notYet
    /// Useful, but it makes more mistakes than we allow.
    case beta
    /// Passed every gate with the Mac's own fonts, also on sentences the rules were not tuned on.
    case good

    private var order: Int { self == .good ? 2 : self == .beta ? 1 : 0 }
    public static func < (one: ReadingLevel, other: ReadingLevel) -> Bool { one.order < other.order }
}

public struct ReadingLanguage: Sendable, Hashable, Identifiable {
    public let language: LanguageTag
    public let level: ReadingLevel
    public let data: ReadingData
    /// How high a line is made before it is read, in pixels.
    public let height: Double
    public var id: String { language.bcp47 }

    init(_ code: String, _ level: ReadingLevel, _ name: String, _ kind: ReadingData.Kind, _ bytes: Int64, _ sha256: String, height: Double = 48) {
        self.height = height
        language = LanguageTag(bcp47: code)
        self.level = level
        data = ReadingData(name, kind, bytes, sha256)
    }
}

/// The languages we can read and Vision can't, or couldn't on macOS 26.
public enum ReadingCatalog {
    /// Reads English words and numbers inside other languages. Downloaded with the first of them.
    public static let english = ReadingData("eng", .fast, 4_113_088, "7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2")

    /// Everything we measured.
    public static let measured: [ReadingLanguage] = [
        ReadingLanguage("bn", .beta, "ben", .best, 11_045_427, "1cd0129288d1f74f6661c35e638e487bd146a66bb732ecd9e011e48dcb0df623"),
        ReadingLanguage("hi", .good, "hin", .fast, 1_122_751, "4c73ffc59d497c186b19d1e90f5d721d678ea6b2e277b719bee4e2af12271825"),
        ReadingLanguage("ta", .beta, "tam", .fast, 3_237_963, "d02fbec24be4b07e32e80d0ccfc3b6b67a3c5d61c9d0a7c8532677990912c6ec"),
        ReadingLanguage("he", .good, "heb", .fast, 961_404, "11f9e43ab227f786352a50f75c94c2e9906f1baba86d93276da19da7ce0904db"),
        ReadingLanguage("ur", .beta, "urd", .fast, 1_398_718, "62e8250ce2a994106e313a82e26a516a39e2cf159d0ce3c5b5008387fd0d555f"),
        ReadingLanguage("fa", .beta, "fas", .fast, 431_500, "db1c0a91208aff00d3cf1ed2c1d23f76419afd5f024688b4f71adc3f2ce4a505"),
        ReadingLanguage("as", .beta, "asm", .fast, 2_045_427, "299c7f6135ac72ca4820d4c39e3cf65b32b24127fc78c4938d11153adbb9fa77"),
        ReadingLanguage("mr", .good, "mar", .fast, 2_118_233, "0ba3f2d116972e72fe9e176bc84c38e81dfb6670f4ed1f7f6c8e16a27da7cb61"),
        ReadingLanguage("ne", .beta, "nep", .fast, 1_002_911, "280ba9450b4f21afbf5985e0de87857b75a972577c50ef0603c141ddde4f1cb8"),
        ReadingLanguage("gu", .beta, "guj", .fast, 1_418_394, "fa69658614b4946a9afae8853d67e0689838803dfa3d12c2e35ec53ee6f8df34"),
        ReadingLanguage("pa", .beta, "pan", .best, 11_893_154, "6971b1f5c4094da3d73cd13bc79429de912a31919330324556a26e3b4802b905", height: 36),
        ReadingLanguage("te", .beta, "tel", .fast, 2_769_654, "d10691fddd5b67802e1c12800ebb321d3b8bcd8d24a2ac3ff206f93188c04ab5"),
        ReadingLanguage("kn", .good, "kan", .fast, 3_608_331, "bd31e6b6ae93271e3bcf5383d306d8eefbb91542937cd6d735a5930c970e61d8"),
        ReadingLanguage("ml", .beta, "mal", .fast, 5_275_996, "bd05cbf1b197e7810d2903419aedb06f9ef77bfedf50b358673c1d18d707cdb4"),
        ReadingLanguage("si", .beta, "sin", .fast, 1_727_413, "bc75c6df2375a30c9f7e759fa7d4b58ae3ecf9ce72668a702d01acb13e551422"),
        ReadingLanguage("km", .beta, "khm", .fast, 1_446_926, "47f110575341b322052f3becbefee61a3ecf1ef549352b5d4d33d28afe30d099"),
        ReadingLanguage("my", .beta, "mya", .fast, 4_640_561, "02aa6c25cfe9e583fa7b5d4131eac948f962308983f0f397df077dea58212b03"),
        ReadingLanguage("lo", .beta, "lao", .best, 13_532_551, "12680f24af571909d69f0dd0151ecdf657a98f000c0ca011c11f8f9dc2bf69b7", height: 36),
        ReadingLanguage("ka", .good, "kat", .fast, 2_524_769, "557abb6f1c68bc1b286f1bdd00bb6b82f85a427a91899807dab6c2f6c7986731"),
        ReadingLanguage("hy", .good, "hye", .best, 6_372_242, "ca46afdca95b5436e9510fd2fc59aff45c306132433a4267eed2bd422cdd29f4"),
        ReadingLanguage("el", .beta, "ell", .best, 8_945_021, "288b4ea00bab450cf39893d22f04a2835a8469b673b5b20dcb39b159d1bbc9b8"),
        ReadingLanguage("am", .notYet, "amh", .fast, 5_470_094, "3ec3311833a108e07d58a1152b00c0cf1848752e4f85769d46e8ca2b718a2ccc"),
    ]

    /// What the app offers.
    public static let offered = measured.filter { $0.level > .notYet }

    public static func entry(for language: LanguageTag) -> ReadingLanguage? {
        offered.first { $0.language.isSameLanguage(as: language) }
    }
}
