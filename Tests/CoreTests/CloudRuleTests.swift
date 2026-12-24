import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore
import OverglossTestSupport
import Testing

/// Made in code, so that no scanner takes the source for a leak.
enum FakeSecret {
    static let claude = "sk-" + "ant-" + "api03-" + String(repeating: "Ab3dEf", count: 8)
    static let github = "ghp" + "_" + String(repeating: "aB3d", count: 9)
    static let aws = "AK" + "IA" + "EXAMPLEEXAMPLE12"
    static let slack = "xox" + "b-" + "123456789012-" + "abcDEF123ghi"
    static let google = "AI" + "za" + String(repeating: "aB3dE", count: 7)
    static let web = "ey" + "J" + String(repeating: "aB3", count: 7) + ".ey" + "J" + String(repeating: "cD4", count: 7) + "." + String(repeating: "eF5", count: 9)
    static let pem = "-----BEGIN " + "PRIVATE KEY-----\nMIIEvQ" + "IBADANBg\n-----END " + "PRIVATE KEY-----"
}

@Suite("Redaction before sending")
struct RedactionTests {
    @Test("62: secrets become markers and come back", arguments: [
        ("Write to jo.doe+x@mail.example.org today", "Write to ⟦1⟧ today", 1),
        ("Card 4111 1111 1111 1111, exp 04/29", "Card ⟦1⟧, exp 04/29", 1),
        ("Card 4111-1111-1111-1111", "Card ⟦1⟧", 1),
        ("Amex 378282246310005.", "Amex ⟦1⟧.", 1),
        ("a@b.co and c@d.co", "⟦1⟧ and ⟦2⟧", 2),
        ("カード番号4111111111111111です", "カード番号⟦1⟧です", 1),
        ("بطاقة ٤١١١ ١١١١ ١١١١ ١١١١", "بطاقة ⟦1⟧", 1),
        // Marks like ours that were on the screen.
        ("See ⟦1⟧ for more", "See ⟦1⟧ for more", 1),
        // The check digit is wrong, but one digit may have been read wrongly.
        ("Order 4111 1111 1111 1112", "Order ⟦1⟧", 1),
        // Without groups it is only a number.
        ("Order 4111111111111112", "Order 4111111111111112", 0),
        ("4111 1111 1111 1111 04/29", "⟦1⟧ 04/29", 1),
        ("Call 010-1234-5678 at 15:45 on 2026-12-23", "Call ⟦1⟧ at 15:45 on 2026-12-23", 1),
        ("At 15:45 on 2026-12-23", "At 15:45 on 2026-12-23", 0),
        ("Order 0000 0000 0000 0000", "Order 0000 0000 0000 0000", 0),
        ("저장하지 않은 변경 사항이 있습니다", "저장하지 않은 변경 사항이 있습니다", 0),
    ])
    func known(text: String, sent: String, count: Int) {
        var redactor = Redactor()
        let redacted = redactor.redact(text)
        #expect(redacted.text == sent)
        #expect(redacted.count == count)
        #expect(redacted.restore(redacted.text) == text)
    }

    @Test("62: the usual kinds of keys are found, also right after a colon or in quotes")
    func keys() {
        for secret in [FakeSecret.claude, FakeSecret.github, FakeSecret.aws, FakeSecret.slack, FakeSecret.google, FakeSecret.web, FakeSecret.pem] {
            for text in ["The key is \(secret)", "KEY:\(secret)", "\"\(secret)\", keep it safe", "키는 \(secret)입니다"] {
                var redactor = Redactor()
                let redacted = redactor.redact(text)
                #expect(redacted.count == 1, "\(secret.prefix(6))")
                #expect(!redacted.text.contains(secret.suffix(8)), "\(secret.prefix(6))")
                #expect(redacted.restore(redacted.text) == text)
            }
        }
    }

    @Test("62: what stands behind the word password goes too, but not a sentence about passwords")
    func passwords() {
        for (text, sent) in [
            ("Password: hunter2!x", "Password: ⟦1⟧"), ("api_key=abc123def456", "api_key=⟦1⟧"),
            ("비밀번호: qwer1234!", "비밀번호: ⟦1⟧"), ("パスワード：abc-12345", "パスワード：⟦1⟧"), ("Bearer abcdef1234567890abcdef", "Bearer ⟦1⟧"),
            ("Password: required", "Password: required"), ("Enter your password to continue", "Enter your password to continue"),
            ("Token: 3 left", "Token: 3 left"),
        ] {
            var redactor = Redactor()
            #expect(redactor.redact(text).text == sent)
        }
    }

    @Test("116: a secret is also found when the word for it, or its first half, is in the block before")
    func previous() {
        for (before, text, sent) in [
            ("Password", "Sommer2026!", "⟦1⟧"), ("비밀번호", "qwer1234! 복사", "⟦1⟧ 복사"), ("Card 4111 1111", "1111 1111 exp 04/29", "⟦1⟧ exp 04/29"),
            ("-----BEGIN " + "PRIVATE KEY-----", "short last line", "⟦1⟧"), ("Password", "Forgot it?", "Forgot it?"), ("jo@example.org", "Save 👩‍👧 é", "Save 👩‍👧 é"),
        ] {
            var redactor = Redactor()
            let redacted = redactor.redact(text, after: before)
            #expect(redacted.text == sent && redacted.restore(redacted.text) == text)
        }
    }

    @Test("63: a marker that is lost, doubled or made up means the answer isn't used")
    func lost() {
        var redactor = Redactor()
        let first = redactor.redact("Write to a@b.co"), second = redactor.redact("or to c@d.co and e@f.co")
        #expect(second.text == "or to ⟦2⟧ and ⟦3⟧")
        #expect(first.restore("⟦1⟧로 쓰세요") == "a@b.co로 쓰세요")
        #expect(first.restore("쓰세요") == nil)
        #expect(first.restore("⟦1⟧ ⟦1⟧") == nil)
        #expect(first.restore("⟦2⟧로 쓰세요") == nil)
        #expect(first.restore("⟦1⟧ ⟦9⟧") == nil)
        #expect(second.restore("⟦3⟧ 또는 ⟦2⟧") == "e@f.co 또는 c@d.co")
        #expect(second.restore("⟦2⟧ 또는 ⟦2⟧") == nil)
        #expect(second.restore("⟦2⟧ ⟦3") == nil)
        var other = Redactor()
        #expect(other.redact("Save").restore("저장") == "저장")
        #expect(other.redact("Save").restore("저장 ⟦1⟧") == nil)
        // What comes back isn't searched for markers again.
        #expect(other.redact("⟦2⟧ and x@y.co").restore("⟦1⟧ 및 ⟦2⟧") == "⟦2⟧ 및 x@y.co")
    }
}

@Suite("Apps whose text stays on the Mac")
struct CloudGuardTests {
    private func shot(_ windows: [AppArea]) -> CapturedImage {
        CapturedImage(
            source: FakePixels(width: 800, height: 600), placement: ImagePlacement(display: retina), windows: windows)
    }
    private func area(_ app: String?, _ x: CGFloat = 0, _ y: CGFloat = 0, _ width: CGFloat = 400, _ height: CGFloat = 300, isSystem: Bool = false) -> AppArea {
        AppArea(frame: CGRect(x: x, y: y, width: width, height: height), app: app, isSystem: isSystem)
    }
    private let messages = "com.apple.MobileSMS", notes = "com.apple.Notes"

    @Test("64: a window of a listed app anywhere in the picture keeps everything on the Mac")
    func listed() {
        let list = CloudSettings().neverSend
        #expect(list.contains(messages))
        #expect(CloudGuard.reasonToStay([shot([area(notes)])], neverSend: list) == nil)
        #expect(CloudGuard.reasonToStay([shot([area(notes), area(messages, 100, 100)])], neverSend: list) == .app(messages))
        // Also behind another one: nobody knows whether that one can be seen through.
        #expect(CloudGuard.reasonToStay([shot([area(notes, 0, 0, 800, 600), area(messages)])], neverSend: list) == .app(messages))
        #expect(CloudGuard.reasonToStay([shot([area(notes)]), shot([area(messages)])], neverSend: list) == .app(messages))
        // Next to the picture, not on it.
        #expect(CloudGuard.reasonToStay([shot([area(notes), area(messages, 800, 0)])], neverSend: list) == nil)
        #expect(CloudGuard.reasonToStay([shot([area(notes), area(messages, -400, 0)])], neverSend: list) == nil)
        #expect(CloudGuard.reasonToStay([shot([area(messages)])], neverSend: []) == nil)
    }

    @Test("64: password managers always stay, also ones we know only by their name")
    func passwords() {
        for app in [
            "com.1password.1password", "com.agilebits.onepassword7", "com.apple.Passwords", "com.apple.keychainaccess", "com.apple.SecurityAgent",
            "com.bitwarden.desktop", "org.keepassxc.keepassxc", "com.lastpass.LastPass", "com.dashlane.Dashlane", "in.sinew.Enpass-Desktop",
            "me.proton.pass.electron", "com.nordpass.macos", "com.callpod.keepermac", "com.example.my-password-manager",
        ] { #expect(CloudGuard.reasonToStay([shot([area(app)])], neverSend: []) == .app(app), "\(app)") }
        for app in [notes, "com.apple.Safari", "com.google.Chrome", "com.example.compass", "com.example.bookkeeper"] {
            #expect(CloudGuard.reasonToStay([shot([area(app)])], neverSend: []) == nil, "\(app)")
        }
    }

    @Test("112: a notification or a widget keeps everything on the Mac, also in a sheet over the whole display")
    func notifications() throws {
        let center = "com.apple.notificationcenterui"
        #expect(CloudGuard.reasonToStay([shot([area(center, 500, 0, 300, 80), area(notes)])], neverSend: []) == .notification)
        // Next to the picture.
        #expect(CloudGuard.reasonToStay([shot([area(center, 900, 0, 300, 80), area(notes)])], neverSend: []) == nil)
        // The app's name is the better reason, and an unknown window the worse one.
        #expect(CloudGuard.reasonToStay([shot([area(center), area(messages), area(nil)])], neverSend: [messages]) == .app(messages))
        #expect(CloudGuard.reasonToStay([shot([area(nil), area(center)])], neverSend: []) == .notification)

        func image(_ others: [AppArea]) -> CapturedImage {
            CapturedImage(source: FakePixels(width: 800, height: 600), placement: ImagePlacement(display: retina), windows: [area(notes)], others: others)
        }
        #expect(CloudGuard.reasonToStay([image([area(center, 0, 0, 800, 600)])], neverSend: []) == .notification)
        #expect(CloudGuard.reasonToStay([image([area(messages, 0, 0, 800, 600)])], neverSend: [messages]) == .app(messages))
        #expect(CloudGuard.reasonToStay([image([area(nil, 0, 0, 800, 600)])], neverSend: []) == .unknownWindows)
        #expect(CloudGuard.reasonToStay([image([area("a.window.manager", 0, 0, 800, 600)])], neverSend: []) == nil)
        // Cut out of the picture, it still knows. And nothing else looks at these windows.
        let widget = image([area(center, 600, 400, 100, 100)])
        #expect(CloudGuard.reasonToStay([try #require(widget.cropped(to: CGRect(x: 0, y: 0, width: 300, height: 300)))], neverSend: []) == nil)
        let part = try #require(widget.cropped(to: CGRect(x: 550, y: 350, width: 200, height: 200)))
        #expect(CloudGuard.reasonToStay([part], neverSend: []) == .notification)
        #expect(widget.app(at: CGRect(x: 640, y: 440, width: 10, height: 10)) == nil && widget.windows.count == 1)
    }

    @Test("113: an app on the list is found however its name is written, and so are its helpers")
    func names() {
        for app in ["com.apple.mobilesms", "com.apple.MobileSMS", "com.apple.MobileSMS.helper"] {
            #expect(CloudGuard.reasonToStay([shot([area(app)])], neverSend: [messages]) == .app(app))
        }
        #expect(CloudGuard.reasonToStay([shot([area("com.google.Chrome.app.abc")])], neverSend: ["com.google.Chrome"]) != nil)
        #expect(CloudGuard.reasonToStay([shot([area("com.google.ChromeBeta")])], neverSend: ["com.google.Chrome"]) == nil)
        #expect(CloudGuard.reasonToStay([shot([area(notes)])], neverSend: ["", "com.appl"]) == nil)
        // An empty name is no name.
        #expect(CloudGuard.reasonToStay([shot([area(notes), area("")])], neverSend: []) == .unknownWindows)
    }

    @Test("65: when nobody knows whose windows these are, nothing is sent")
    func unknown() throws {
        #expect(CloudGuard.reasonToStay([shot([])], neverSend: []) == .unknownWindows)
        #expect(CloudGuard.reasonToStay([], neverSend: []) == .unknownWindows)
        #expect(CloudGuard.reasonToStay([shot([area(notes), area(nil, 200, 200)])], neverSend: []) == .unknownWindows)
        #expect(CloudGuard.reasonToStay([shot([area(notes)]), shot([])], neverSend: []) == .unknownWindows)
        // An app that is on the list is the better reason, whatever comes first.
        #expect(CloudGuard.reasonToStay([shot([area(nil), area(messages)])], neverSend: [messages]) == .app(messages))
        // The menu bar belongs to macOS and has no app.
        #expect(CloudGuard.reasonToStay([shot([area(nil, 0, 0, 800, 24, isSystem: true), area(notes)])], neverSend: []) == nil)
        // Its icons can belong to a listed app, and say nothing.
        #expect(CloudGuard.reasonToStay([shot([area("com.1password.1password", 500, 0, 24, 24, isSystem: true), area(notes)])], neverSend: []) == nil)
        // Only the desktop, and the windows are known.
        #expect(CloudGuard.reasonToStay([shot([area(notes, 900, 0)])], neverSend: []) == nil)
        // A part of a picture keeps what is known.
        let part = try #require(shot([area(nil, 0, 0, 800, 24, isSystem: true), area(nil, 0, 100, 50, 50)]).cropped(to: CGRect(x: 0, y: 0, width: 90, height: 90)))
        #expect(CloudGuard.reasonToStay([part], neverSend: []) == nil)
    }
}

@Suite("What the user allows at this moment")
struct CloudRulesTests {
    @Test("110: a change counts at once, and only a change is told")
    func changes() {
        final class Count: @unchecked Sendable { var value = 0 }
        let rules = CloudRules(), notes = ScreenApps.of("com.apple.Notes"), told = Count()
        #expect(!rules.allows(notes, to: .opus) && !rules.stillAllows(notes))
        let stop = rules.watch { told.value += 1 }
        rules.use(.cloud())
        #expect(rules.allows(notes, to: .opus) && !rules.allows(notes, to: .haiku) && rules.stillAllows(notes) && told.value == 1)
        var same = AppSettings.cloud()
        same.target = .korean
        rules.use(same)
        #expect(told.value == 1)
        rules.use(.cloud(.haiku))
        #expect(!rules.allows(notes, to: .opus) && rules.stillAllows(notes))
        rules.use(.cloud(neverSend: ["com.apple.Notes"]))
        #expect(!rules.allows(notes, to: .opus) && !rules.stillAllows(notes) && told.value == 3)
        stop()
        // Turned on and agreed to, but another engine is selected.
        var other = AppSettings.cloud()
        other.engine = .automatic
        rules.use(other)
        #expect(!rules.allows(notes, to: .opus) && told.value == 3)
    }
}

@Suite("What the cloud costs")
struct CloudUsageTests {
    @Test("66: requests, characters and tokens add up by month and model, and hold no text")
    func adds() throws {
        var usage = CloudUsage()
        let count = CloudUsage.Count(requests: 1, characters: 2000, inputTokens: 1000, outputTokens: 1000)
        usage.add(count, model: .opus, month: "2026-12")
        #expect(abs(usage.dollars(in: "2026-12") - 0.024) < 0.000_001)
        usage.add(count, model: .haiku, month: "2026-12")
        #expect(abs(usage.dollars(in: "2026-12") - 0.0246) < 0.000_001)
        #expect(usage.total(in: "2026-12") == CloudUsage.Count(requests: 2, characters: 4000, inputTokens: 2000, outputTokens: 2000))
        #expect(usage.total(in: "2027-01").requests == 0)
        let back = try JSONDecoder().decode(CloudUsage.self, from: JSONEncoder().encode(usage))
        #expect(back == usage)
        // A new month starts at zero, and the old one is forgotten.
        usage.add(count, model: .haiku, month: "2027-01")
        #expect(usage.total(in: "2027-01").requests == 1 && usage.total(in: "2026-12").requests == 0)
    }

    @Test("66: the month is the user's own")
    func month() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Seoul"))
        #expect(CloudUsage.month(of: Date(timeIntervalSince1970: 1_798_729_200), in: zone) == "2027-01")
        #expect(CloudUsage.month(of: Date(timeIntervalSince1970: 1_798_729_199), in: zone) == "2026-12")
    }

    @Test("66: amounts are short and never look like nothing")
    func amounts() {
        #expect(CloudUsage.text(dollars: 0) == "$0.00")
        #expect(CloudUsage.text(dollars: 0.0006) == "less than $0.01")
        #expect(CloudUsage.text(dollars: 0.024) == "about $0.02")
        #expect(CloudUsage.text(dollars: 12.345) == "about $12.35")
    }
}

@Suite("Cloud settings")
struct CloudSettingsTests {
    @Test("67: off by default, and only on when it was turned on, agreed to and selected")
    func off() {
        var settings = AppSettings()
        #expect(!settings.cloud.isOn && !settings.usesCloud && settings.engine == .automatic)
        settings.engine = .cloud
        #expect(!settings.usesCloud)
        settings.cloud.turnOn(.opus)
        #expect(settings.usesCloud)
        settings.engine = .preferAI
        #expect(!settings.usesCloud)
        settings.engine = .cloud
        settings.turnOffCloud()
        #expect(!settings.usesCloud && settings.engine == .preferAI && !settings.cloud.isOn)
        settings.engine = .preferAI
        settings.cloud.turnOn(.opus)
        settings.turnOffCloud()
        #expect(settings.engine == .preferAI)
    }

    @Test("114: turning the cloud off, in the menu or for good, brings back the engine from before")
    func before() throws {
        var settings = AppSettings()
        settings.engine = .preferAI
        settings.cloud.turnOn(.haiku)
        settings.engine = .cloud
        #expect(settings.usesCloud && settings.macEngine == .preferAI)
        settings.toggleCloud()
        #expect(!settings.usesCloud && settings.engine == .preferAI)
        settings.toggleCloud()
        #expect(settings.usesCloud)
        // Also after a restart.
        var back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(back == settings && back.macEngine == .preferAI)
        back.turnOffCloud()
        #expect(back.engine == .preferAI && !back.cloud.isOn)
        // Nothing to turn on.
        back.toggleCloud()
        #expect(back.engine == .preferAI)
    }

    @Test("117: what the user didn't agree to isn't on, whatever the file says")
    func consent() throws {
        func read(_ json: String) throws -> AppSettings { try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)) }
        let agreed = #""isOn":true,"agreedTo":\#(CloudSettings.terms)"#
        #expect(try read(#"{"engine":"claude","cloud":{\#(agreed),"model":"claude-haiku-5-5"}}"#).usesCloud)
        #expect(try read(#"{"engine":"claude","cloud":{\#(agreed),"model":"claude-opus-5-6","agreedToRetention":true}}"#).usesCloud)
        // Opus without having heard about its retention, a model nobody knows, an older wording: off, and the setup asks again.
        for cloud in [
            #"\#(agreed),"model":"claude-opus-5-6""#, #"\#(agreed),"model":"claude-next","agreedToRetention":true"#, agreed,
            #""isOn":true,"agreedTo":0,"model":"claude-haiku-5-5""#, #""agreedTo":1,"model":"claude-haiku-5-5""#,
        ] {
            let settings = try read(#"{"engine":"claude","macEngine":"preferAI","cloud":{\#(cloud)}}"#)
            #expect(!settings.usesCloud && !settings.cloud.isOn && settings.engine == .preferAI, "\(cloud)")
        }
        #expect(try read(#"{"engine":"claude","macEngine":"claude"}"#).engine == .automatic)

        // Changing the model by any other way than being asked turns nothing on.
        var settings = AppSettings.cloud(.haiku)
        settings.cloud.model = .opus
        #expect(!settings.usesCloud && !CloudRules(settings).allows(.of("a.b"), to: .opus))
        settings.cloud.agreeToRetention(with: .opus)
        #expect(settings.usesCloud)
        settings.cloud.model = .haiku
        settings.cloud.model = .opus
        #expect(settings.usesCloud)
        settings.cloud.turnOn(.haiku)
        settings.cloud.model = .opus
        #expect(!settings.usesCloud)
    }

    @Test("67: older and damaged settings never turn it on and never shorten the list")
    func damaged() throws {
        func read(_ json: String) throws -> AppSettings { try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)) }
        #expect(try read("{}").cloud == CloudSettings())
        #expect(try read(#"{"engine":"claude"}"#).usesCloud == false)
        #expect(try read(#"{"engine":"claude","cloud":{"isOn":true}}"#).usesCloud == false)
        #expect(try read(#"{"engine":"claude","cloud":{"isOn":"yes","neverSend":7,"model":"x","usage":3}}"#).cloud == CloudSettings())
        // Agreed to an older wording: ask again.
        #expect(try read(#"{"engine":"claude","cloud":{"isOn":true,"agreedTo":0}}"#).usesCloud == false)
        var settings = AppSettings()
        settings.engine = .cloud
        settings.cloud.turnOn(.opus)
        settings.cloud.model = .haiku
        settings.cloud.neverSend = ["a.b"]
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(back == settings && back.usesCloud)
    }
}
