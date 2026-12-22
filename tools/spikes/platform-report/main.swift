// Prints what Vision, Translation and NaturalLanguage support on this Mac. Spike S2.
//
// LanguageAvailability and TranslationSession are not Sendable. Creating and
// using them inside one nonisolated async function keeps them in one place.
import CoreGraphics
import Foundation
import NaturalLanguage
import Translation
import Vision

nonisolated func visionReport() {
    var request = RecognizeTextRequest()
    print("Vision defaults: revision=\(request.revision) level=\(request.recognitionLevel) "
        + "autoDetect=\(request.automaticallyDetectsLanguage) correction=\(request.usesLanguageCorrection) "
        + "languages=\(request.recognitionLanguages.map(\.maximalIdentifier))")
    for level in [RecognizeTextRequest.RecognitionLevel.accurate, .fast] {
        request.recognitionLevel = level
        let ids = request.supportedRecognitionLanguages.map(\.maximalIdentifier).sorted()
        print("Vision \(level) (\(ids.count)): \(ids.joined(separator: " "))")
    }
}

nonisolated func translationReport() async {
    let availability = LanguageAvailability()
    let languages = await availability.supportedLanguages
    let ids = languages.map(\.maximalIdentifier).sorted()
    print("Translation (\(ids.count)): \(ids.joined(separator: " "))")
    if #available(macOS 26.4, *) {
        for (name, strategy) in [("highFidelity", TranslationSession.Strategy.highFidelity), ("lowLatency", .lowLatency)] {
            let other = LanguageAvailability(preferredStrategy: strategy)
            let ids = await other.supportedLanguages.map(\.maximalIdentifier).sorted()
            let korean = await other.status(from: Locale.Language(identifier: "ko"), to: Locale.Language(identifier: "en"))
            print("Translation with \(name) (\(ids.count)), ko -> en \(korean): \(ids.joined(separator: " "))")
        }
    }
    for target in ["en", "ko"] {
        var byStatus: [String: [String]] = [:]
        for language in languages {
            let status = await availability.status(from: language, to: Locale.Language(identifier: target))
            byStatus["\(status)", default: []].append(language.maximalIdentifier)
        }
        for (status, sources) in byStatus.sorted(by: { $0.key < $1.key }) {
            print("to \(target), \(status) (\(sources.count)): \(sources.sorted().joined(separator: " "))")
        }
    }
    for (from, to) in [("bn", "en"), ("en", "bn"), ("zh-Hant", "en"), ("en", "zh-Hant"), ("he", "en"), ("en", "en-GB"), ("ko", "ko")] {
        let status = await availability.status(
            from: Locale.Language(identifier: from), to: Locale.Language(identifier: to))
        print("pair \(from) -> \(to): \(status)")
    }
}

nonisolated func translate(_ text: String, from: String, to: String) async -> String {
    let session = TranslationSession(
        installedSource: Locale.Language(identifier: from), target: Locale.Language(identifier: to))
    let state = "ready \(await session.isReady), can download \(session.canRequestDownloads)"
    do {
        let response = try await session.translate(text)
        return "\(state), ok: \(response.targetText)"
    } catch {
        return "\(state), threw \(type(of: error)): \(error) | \(error.localizedDescription)"
    }
}

/// Waits at most `seconds`, because a headless call may never return.
nonisolated func limited(_ seconds: Double, _ work: @escaping @Sendable () async -> String) async -> String {
    await withCheckedContinuation { continuation in
        let once = Once(continuation)
        Task { await once.finish(work()) }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            await once.finish("no answer after \(seconds) s")
        }
    }
}

actor Once {
    private var continuation: CheckedContinuation<String, Never>?
    init(_ continuation: CheckedContinuation<String, Never>) { self.continuation = continuation }
    func finish(_ value: String) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

nonisolated func detectorReport() {
    let samples = [
        ("Korean", "변경 내용을 저장하시겠습니까?"), ("Korean, 2 letters", "확인"),
        ("Bengali", "আপনি কি পরিবর্তনগুলি সংরক্ষণ করতে চান?"),
        ("Assamese", "আপুনি সলনিবোৰ সাঁচি ৰাখিব বিচাৰে নেকি?"),
        ("Hindi", "क्या आप बदलाव सहेजना चाहते हैं?"),
        ("Marathi", "तुम्हाला बदल जतन करायचे आहेत का?"),
        ("Nepali", "के तपाईं परिवर्तनहरू सुरक्षित गर्न चाहनुहुन्छ?"),
        ("Tamil", "மாற்றங்களைச் சேமிக்க விரும்புகிறீர்களா?"),
        ("Urdu", "کیا آپ تبدیلیاں محفوظ کرنا چاہتے ہیں؟"),
        ("Persian", "آیا می‌خواهید تغییرات را ذخیره کنید؟"),
        ("Hebrew", "האם ברצונך לשמור את השינויים?"),
    ]
    for (name, text) in samples {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let top = recognizer.languageHypotheses(withMaximum: 3).sorted { $0.value > $1.value }
            .map { "\($0.key.rawValue) \(String(format: "%.3f", $0.value))" }
        print("detector \(name): \(top.joined(separator: ", "))")
    }
    // Close pairs, several sentences each, free and limited to likely languages.
    let close: [(String, [String], [NLLanguage])] = [
        ("fa", ["آیا می‌خواهید تغییرات را ذخیره کنید؟", "پرونده پیدا نشد", "رمز عبور خود را وارد کنید", "برای نصب به‌روزرسانی رایانه را دوباره راه‌اندازی کنید", "این کار برگشت‌پذیر نیست"], [.persian, .urdu, .arabic]),
        ("ur", ["کیا آپ تبدیلیاں محفوظ کرنا چاہتے ہیں؟", "فائل نہیں ملی", "اپنا پاس ورڈ درج کریں", "یہ عمل واپس نہیں ہو سکتا", "انٹرنیٹ کنکشن موجود نہیں ہے"], [.persian, .urdu, .arabic]),
        ("ar", ["هل تريد حفظ التغييرات؟", "تعذر العثور على الملف", "أدخل كلمة المرور", "لا يمكن التراجع عن هذا الإجراء", "لا يوجد اتصال بالإنترنت"], [.persian, .urdu, .arabic]),
        ("hi", ["क्या आप बदलाव सहेजना चाहते हैं?", "फ़ाइल नहीं मिली", "अपना पासवर्ड दर्ज करें", "यह कार्रवाई वापस नहीं ली जा सकती", "इंटरनेट कनेक्शन नहीं है"], [.hindi, .marathi]),
        ("mr", ["तुम्हाला बदल जतन करायचे आहेत का?", "फाइल सापडली नाही", "तुमचा पासवर्ड टाका", "ही क्रिया मागे घेता येणार नाही", "इंटरनेट जोडणी उपलब्ध नाही"], [.hindi, .marathi]),
        ("ne", ["के तपाईं परिवर्तनहरू सुरक्षित गर्न चाहनुहुन्छ?", "फाइल फेला परेन", "आफ्नो पासवर्ड प्रविष्ट गर्नुहोस्", "यो कार्य फिर्ता लिन सकिँदैन", "इन्टरनेट जडान छैन"], [.hindi, .marathi]),
    ]
    for (code, texts, likely) in close {
        for limited in [false, true] {
            let answers = texts.map { text -> String in
                let recognizer = NLLanguageRecognizer()
                if limited { recognizer.languageConstraints = likely }
                recognizer.processString(text)
                guard let best = recognizer.languageHypotheses(withMaximum: 1).first else { return "nothing" }
                return "\(best.key.rawValue) \(String(format: "%.2f", best.value))"
            }
            print("detector, \(code) text, \(limited ? "limited" : "free"): \(answers.joined(separator: ", "))")
        }
    }
    for code in ["ne", "as"] {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [NLLanguage(rawValue: code)]
        recognizer.processString(code == "ne" ? samples[6].1 : samples[3].1)
        print("detector limited to \(code): \(recognizer.dominantLanguage?.rawValue ?? "nothing")")
    }
}

print("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
print("Screen Recording allowed here: \(CGPreflightScreenCaptureAccess())")
visionReport()
await translationReport()
for (from, to, text) in [("ko", "en", "변경 내용을 저장하시겠습니까?"), ("en", "ko", "Do you want to save the changes?"), ("en", "bn", "Save")] {
    print("headless \(from) -> \(to): \(await limited(20) { await translate(text, from: from, to: to) })")
}
detectorReport()
