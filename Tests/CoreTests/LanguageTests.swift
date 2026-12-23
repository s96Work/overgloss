import Foundation
import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Language")
struct LanguageTests {
    private let french = "Le document n'a pas pu être enregistré sur le disque."
    private let german = "Das Dokument konnte nicht gespeichert werden."
    private let detector = FakeDetector(answers: [
        ("n'a pas", "fr", 0.99), ("konnte nicht", "de", 0.99), ("could not", "en", 0.99),
        ("यह", "hi", 0.95), ("maybe", "en", 0.65), ("Abbrechen", "de", 0.97),
    ])

    private func resolve(
        _ texts: [String], reads: [String] = [], target: String = "en", choice: String? = nil
    ) -> [LanguageGuess] {
        LanguageResolver(detector: detector).resolve(
            texts.enumerated().map { block($0.offset, $0.element) },
            preferences: LanguagePreferences(target: tag(target), reads: reads.map(tag)),
            userChoice: choice.map(tag)
        ).map(\.source)
    }

    @Test(
        "10: kana gives Japanese and Hangul gives Korean, even in two letters",
        arguments: [("はい", "ja"), ("ログ", "ja"), ("확인", "ko"), ("열기", "ko"), ("大韓民國 만세", "ko"), ("ปิด", "th")])
    func settledByScript(text: String, language: String) {
        let guess = resolve([text])[0]
        #expect(guess.language == tag(language))
        #expect(guess.origin == .script)
    }

    @Test("10: Korean with English product names is Korean")
    func koreanWithEnglish() {
        #expect(resolve(["Microsoft Visual Studio Code 열기"])[0].language == .korean)
    }

    @Test("10: one Korean word doesn't make an English paragraph Korean")
    func englishWithOneKoreanWord() {
        let text = "The settings could not be saved because the folder called 문서 was moved while the app was running."
        #expect(resolve([text])[0].language == .english)
    }

    @Test("11: 設定 alone is unknown; beside Japanese blocks it is Japanese")
    func hanAlone() {
        #expect(resolve(["設定"])[0] == .unknown)
        let guess = resolve(["設定", "ファイルを開く"])[0]
        #expect(guess.language == .japanese)
        #expect(guess.origin == .context)
    }

    @Test("11: 設定 beside Korean text is not taken for Korean")
    func hanBesideKorean() { #expect(resolve(["設定", "파일을 저장할 수 없습니다"])[0] == .unknown) }

    @Test("12: OK in a German screen inherits German")
    func inherits() {
        let guess = resolve(["OK", german])[0]
        #expect(guess.language == tag("de"))
        #expect(guess.origin == .context)
    }

    @Test("12: the language with the most text wins among neighbours")
    func strongestNeighbour() {
        #expect(resolve(["OK", german, french, french])[0].language == tag("fr"))
    }

    @Test("14: the user's choice beats every detector")
    func userChoice() {
        let guesses = resolve([french, "はい", "설정"], choice: "it")
        #expect(guesses.allSatisfy { $0.language == tag("it") && $0.origin == .user })
    }

    @Test("Persian, Urdu and Arabic are told apart by their letters, whatever the detector says")
    func arabicLetters() {
        let sure = FakeDetector(knows: ["ar", "fa", "ur"], answers: [(" ", "ur", 0.99)])
        let resolver = LanguageResolver(detector: sure)
        for (text, language) in [
            ("تغییرات خود را پیش از بستن پنجره ذخیره کنید", "fa"), ("ونڈو بند کرنے سے پہلے تبدیلیاں محفوظ کریں", "ur"),
            ("احفظ التغييرات قبل إغلاق هذه النافذة من فضلك", "ar"),
            ("احفظ التغييرات في تطبيق پ قبل إغلاق هذه النافذة وإعادة تشغيل الجهاز", "ar"),
        ] {
            let result = resolver.resolve([block(0, text)], preferences: LanguagePreferences(target: .english))
            #expect(result[0].source.language == tag(language))
        }
    }

    @Test("a short label in Arabic letters is told apart in the same way, helped by the user's list", arguments: [
        ("ذخیره تغییرات", [], "fa"), ("ذخیره تغییرات", ["fa"], "fa"), ("محفوظ کریں", [], "ur"), ("تصویر حذف", ["ur"], "ur"),
        ("لغو", ["fa"], "fa"), ("لغو", [], nil), ("حفظ التغييرات", [], "ar"), ("تصویر حذف", ["ar"], "fa"),
    ] as [(String, [String], String?)])
    func shortArabicLetters(text: String, reads: [String], expected: String?) {
        let sure = FakeDetector(knows: ["ar", "fa", "ur"], answers: [("", "ur", 0.99), (" ", "ur", 0.99)])
        let result = LanguageResolver(detector: sure).resolve(
            [block(0, text)], preferences: LanguagePreferences(target: .english, reads: reads.map(tag)))
        #expect(result[0].source.language == expected.map(tag))
    }

    @Test("12: OK or Wi-Fi beside Korean is left alone when the target is English")
    func leftoverInTargetScript() {
        #expect(resolve(["OK", "확인", "Wi-Fi"], reads: ["ko"]).map(\.language) == [.english, .korean, .english])
        // Alone, or with a ticked language that could be meant, nobody can tell.
        #expect(resolve(["OK"], reads: ["ko"])[0].language == nil)
        #expect(resolve(["OK", "확인"], reads: ["de", "fr"])[0].language == nil)
        #expect(resolve(["OK", "확인"], target: "ja")[0].language == nil)
    }

    @Test("15: en resolves to the installed en-GB")
    func variants() {
        #expect(LanguageMatcher.variant(of: tag("en"), in: [tag("en-GB"), tag("ko")]) == tag("en-GB"))
        #expect(LanguageMatcher.variant(of: tag("en"), in: [tag("en-GB"), tag("en")]) == tag("en"))
        #expect(LanguageMatcher.variant(of: tag("pt-BR"), in: [tag("pt-PT")]) == tag("pt-PT"))
        #expect(LanguageMatcher.variant(of: tag("ko-KR"), in: [tag("ko")]) == tag("ko"))
        #expect(LanguageMatcher.variant(of: tag("ja"), in: [tag("en-GB")]) == nil)
        #expect(LanguageMatcher.variant(of: tag("zh-Hant"), in: [tag("zh-Hans")]) == nil)
        #expect(LanguageMatcher.variant(of: tag("zh-TW"), in: [tag("zh-Hans"), tag("zh-Hant")]) == tag("zh-Hant"))
    }

    @Test("15: with only German ticked, French text is still French")
    func tickingDoesNotHideOthers() {
        #expect(resolve([french], reads: ["de"])[0].language == tag("fr"))
    }

    @Test("15: with Nepali ticked, a line the detector calls Hindi is not trusted")
    func unknownToDetector() {
        let text = "यह फ़ाइल सहेजी नहीं जा सकी क्योंकि डिस्क भरी है"
        #expect(resolve([text])[0].language == tag("hi"))
        #expect(resolve([text], reads: ["ne"])[0].language == tag("ne"))
        #expect(resolve([text], reads: ["ne", "hi"])[0] == .unknown)
    }

    @Test("a weak answer needs support from the OCR engine or the user's list")
    func weakAnswer() {
        let text = "This is maybe an English sentence"
        #expect(resolve([text])[0] == .unknown)
        #expect(resolve([text], reads: ["en"])[0].language == .english)
    }

    @Test("a lone short label takes the only ticked language that fits, or a very sure answer")
    func loneLabel() {
        #expect(resolve(["Save"])[0] == .unknown)
        #expect(resolve(["Save"], reads: ["en", "ja"])[0].language == .english)
        #expect(resolve(["Save"], reads: ["en", "de"])[0] == .unknown)
        #expect(resolve(["Abbrechen"])[0].language == tag("de"))
    }

    // MARK: - Tags

    @Test("tags are tidied, and old codes are known")
    func tags() {
        #expect(tag("EN_gb").bcp47 == "en-GB")
        #expect(tag("zh-hant-tw").bcp47 == "zh-Hant-TW")
        #expect(tag("nb").isSameLanguage(as: tag("no")))
        #expect(tag("en").isSameLanguage(as: tag("en-GB")))
        #expect(!tag("zh-Hans").isSameLanguage(as: tag("zh-TW")))
        #expect(tag("zh").isSameLanguage(as: tag("zh-Hans-CN")))
        #expect(!tag("ja").isSameLanguage(as: tag("ko")))
    }

    @Test("names shown to the user")
    func names() {
        #expect(tag("ko").displayName() == "Korean")
        #expect(tag("zh-Hans").displayName() == "Chinese (Simplified)")
        #expect(tag("zh-TW").displayName() == "Chinese (Traditional)")
    }

    @Test("direction comes from the script, not from a list of languages")
    func direction() {
        #expect(WritingDirection(of: "مرحبا بالعالم") == .rightToLeft)
        #expect(WritingDirection(of: "ئۇيغۇرچە تېكىست") == .rightToLeft)
        #expect(WritingDirection(of: "שלום Mac") == .rightToLeft)
        #expect(WritingDirection(of: "안녕하세요") == .leftToRight)
        #expect(WritingDirection(of: "123") == .leftToRight)
    }
}

@Suite("What is worth translating")
struct TranslatableTests {
    @Test(
        "numbers, addresses, paths and symbols are left alone",
        arguments: [
            "1,540", "27.3 %", "2026-12-22", "→ ✓", "https://example.com/a?b=c", "www.example.com", "example.com/help",
            "someone@example.com", "/usr/local/bin", "~/Documents/My Files/a.txt", "C:\\Windows\\System32", "report.pdf", "report.pdf~",
            "X", "",
        ])
    func left(text: String) { #expect(!Translatable.isWorthTranslating(text)) }

    @Test(
        "words are not",
        arguments: ["OK", "저장", "設", "Save 3 files", "/ month", "Visit example.com today", "e.g. this one", "3개 항목"])
    func translated(text: String) { #expect(Translatable.isWorthTranslating(text)) }

    @Test("placeholders are found and checked")
    func placeholders() {
        #expect(
            Placeholders.all(in: "Hi {name}, %@ of %1$d at 50%, see https://example.com/a. {{count}} %(size)s")
                == ["{name}", "%@", "%1$d", "https://example.com/a", "{{count}}", "%(size)s"])
        #expect(Placeholders.all(in: "50% discount, 100%do and { x }").isEmpty)
        #expect(Placeholders.survive(from: "Hi {name}", in: "{name}님, 안녕하세요"))
        #expect(!Placeholders.survive(from: "Hi {name}", in: "{이름}님, 안녕하세요"))
        #expect(!Placeholders.survive(from: "%@ and %@", in: "%@"))
        #expect(
            Placeholders.split("Hi {name}!") == [.text("Hi "), .placeholder("{name}"), .text("!")])
    }
}
