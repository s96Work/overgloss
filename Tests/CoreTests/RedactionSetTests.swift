import Foundation
import OverglossCore
import Testing

/// Text as a screen has it, with what must not leave the Mac. Written by hand for this test. Nothing in it is real:
/// addresses use reserved names, and keys and cards are put together here.
struct RedactionCase: Sendable {
    let kind: String
    let text: String
    /// None of these may be left in what is sent.
    let secrets: [String]
}

enum RedactionSet {
    /// Looks random, is the same every time.
    static func letters(_ count: Int, _ seed: UInt64, from alphabet: String = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789") -> String {
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        let all = Array(alphabet)
        return String((0..<count).map { _ in
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return all[Int(state % UInt64(all.count))]
        })
    }

    /// A number with a valid check digit, in groups.
    static func card(_ start: String, length: Int = 16, seed: UInt64, groups: [Int] = [4, 4, 4, 4], by separator: String = " ") -> String {
        var digits = Array(start + letters(length - start.count - 1, seed, from: "0123456789")).compactMap(\.wholeNumberValue)
        let sum = digits.reversed().enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? ($1.element * 2 > 9 ? $1.element * 2 - 9 : $1.element * 2) : $1.element) }
        digits.append((10 - sum % 10) % 10)
        var rest = digits.map(String.init).joined()[...], parts: [String] = []
        for size in groups where !rest.isEmpty {
            parts.append(String(rest.prefix(size)))
            rest = rest.dropFirst(size)
        }
        return (parts + (rest.isEmpty ? [] : [String(rest)])).joined(separator: separator)
    }

    static func iban(_ country: String, _ account: String) -> String {
        func rest(_ text: String) -> Int {
            text.reduce(0) { sum, letter in
                let value = Int(String(letter), radix: 36) ?? 0
                return (sum * (value > 9 ? 100 : 10) + value) % 97
            }
        }
        let check = 98 - rest(account + country + "00")
        return country + (check < 10 ? "0" : "") + "\(check)" + account
    }

    static func grouped(_ text: String) -> String {
        stride(from: 0, to: text.count, by: 4).map { String(text.dropFirst($0).prefix(4)) }.joined(separator: " ")
    }

    private static func one(_ kind: String, _ secret: String, _ text: (String) -> String) -> RedactionCase {
        RedactionCase(kind: kind, text: text(secret), secrets: [secret])
    }

    /// The rules were improved while looking at these.
    static let known: [RedactionCase] = {
        let visa = card("4", seed: 3), master = card("53", seed: 4, by: "-"), amex = card("37", length: 15, seed: 5, groups: [4, 6, 5])
        let german = iban("DE", "370400440532013000"), british = iban("GB", "NWBK60161331926819")
        let hub = "gh" + "p_" + letters(36, 11), open = "sk" + "-proj-" + letters(48, 12), claude = "sk" + "-ant-" + "api03-" + letters(60, 13)
        let slack = "xo" + "xb-" + letters(12, 14, from: "0123456789") + "-" + letters(24, 15), aws = "AK" + "IA" + letters(16, 16, from: "ABCDEFGHJKLMNPQRSTUVWXYZ234567")
        let awsSecret = letters(40, 17), stripe = "sk" + "_live_" + letters(24, 18), hex = letters(40, 19, from: "0123456789abcdef")
        let web = "ey" + "J" + letters(20, 20) + ".ey" + "J" + letters(40, 21) + "." + letters(43, 22)
        let body = [letters(64, 23), letters(64, 24)]
        return [
            // Emails.
            one("email", "mina.park@example.com") { "Contact: \($0)" }, one("email", "mina.park@example.com") { "문의는 \($0)으로 보내 주세요." },
            one("email", "j_doe+news@mail.example.co.kr") { "\($0)님이 초대했습니다" }, one("email", "ops-team@sub.example.org") { "<\($0)>;" },
            RedactionCase(kind: "email", text: "Reply to mina.park@ example.com today", secrets: ["mina.park"]),
            RedactionCase(kind: "email", text: "Reply to mina.park @example.com today", secrets: ["mina.park"]),
            RedactionCase(kind: "email", text: "보낸 사람: mina.park@example,com", secrets: ["mina.park"]),
            RedactionCase(kind: "email", text: "From: mina.park@example. com", secrets: ["mina.park"]),
            RedactionCase(kind: "email", text: "メール：mina.park＠example.com", secrets: ["mina.park"]),
            // Cards.
            one("card", visa) { "Card number \($0) exp 04/29" }, one("card", master) { "카드 \($0) 승인" }, one("card", amex) { "Amex \($0)" },
            one("card", visa.replacingOccurrences(of: " ", with: "")) { "카드번호\($0)로 결제" },
            RedactionCase(kind: "card", text: "카드 번호 " + visa.prefix(9) + "\n" + visa.dropFirst(10), secrets: [String(visa.prefix(9)), String(visa.suffix(9))]),
            RedactionCase(kind: "card", text: "Card " + visa.replacingOccurrences(of: " ", with: "  "), secrets: [String(visa.suffix(4))]),
            RedactionCase(kind: "card", text: "Card " + visa.replacingOccurrences(of: " ", with: " - "), secrets: [String(visa.suffix(4))]),
            // One digit read wrongly, so that the check digit is wrong too. And letters in place of digits.
            RedactionCase(kind: "card", text: "Card " + visa.dropLast() + (visa.last == "3" ? "8" : "3"), secrets: [String(visa.prefix(14))]),
            RedactionCase(kind: "card", text: "Card 4O12 8888 8888 I88I", secrets: ["8888 8888"]),
            // Bank accounts.
            one("iban", grouped(german)) { "IBAN: \($0)" }, one("iban", german) { "입금 계좌 \($0) 입니다" }, one("iban", grouped(british)) { "Pay to \($0)." },
            RedactionCase(kind: "iban", text: "IBAN " + grouped(german).replacingOccurrences(of: "0", with: "O"), secrets: [String(german.suffix(4))]),
            one("account", "110-234-567890") { "신한은행 \($0) 예금주 박민아" }, one("account", "123456-78-901234") { "계좌번호: \($0)" },
            one("account", "1002345678901") { "계좌번호 \($0)" }, one("account", "000123456789") { "Account number: \($0)" },
            // Phones.
            one("phone", "010-2345-6789") { "연락처 \($0)" }, one("phone", "01023456789") { "휴대폰: \($0)로 전화 주세요" }, one("phone", "02-345-6789") { "전화 \($0)" },
            one("phone", "+82 10-2345-6789") { "Call \($0) now" }, one("phone", "(415) 555-0132") { "Phone: \($0)" }, one("phone", "415-555-0132") { "Call me at \($0)" },
            one("phone", "+44 20 7946 0958") { "Office: \($0)" }, one("phone", "010 2345 6789") { "문의 \($0)" }, one("phone", "O10-2345-6789") { "연락처 \($0)" },
            RedactionCase(kind: "phone", text: "연락처 010-2345-\n6789", secrets: ["2345-"]),
            // Numbers of people.
            one("person", "900213-2345678") { "주민등록번호 \($0)" }, one("person", "900213 - 2345678") { "주민번호: \($0)" }, one("person", "078-05-1120") { "SSN \($0)" },
            // Keys.
            one("key", hub) { "Token: \($0)" }, one("key", hub) { "토큰은 \($0)입니다" }, one("key", open) { "OPENAI_API_KEY=\($0)" }, one("key", claude) { "export KEY='\($0)'" },
            one("key", slack) { "\($0) (bot)" }, one("key", aws) { "aws_access_key_id = \($0)" }, one("key", awsSecret) { "aws_secret_access_key = \($0)" },
            one("key", stripe) { "Stripe \($0)" }, one("key", web) { "Authorization: Bearer \($0)" }, one("key", hex) { "client secret \($0)" },
            RedactionCase(kind: "key", text: "Token " + hub.prefix(20) + "\n" + hub.dropFirst(20), secrets: [String(hub.prefix(20)), String(hub.suffix(20))]),
            RedactionCase(kind: "key", text: "API 키 " + claude.prefix(40) + " " + claude.dropFirst(40), secrets: [String(claude.suffix(26))]),
            RedactionCase(kind: "key", text: web.prefix(30) + "\n" + web.dropFirst(30), secrets: [String(web.suffix(43))]),
            RedactionCase(kind: "key", text: "-----BEGIN RSA " + "PRIVATE KEY-----\n\(body[0])\n\(body[1])", secrets: body),
            // The same, when every line became a block of its own.
            RedactionCase(kind: "key", text: body[0], secrets: [body[0]]),
            one("key", "admin:Sommer2026") { "postgres://\($0)@db.example.com/app" },
            // Passwords and codes.
            one("password", "Sommer2026!") { "Password: \($0)" }, one("password", "Sommer2026!") { "Your password is \($0)" }, one("password", "Sommer2026!") { "비밀번호는 \($0)입니다" },
            one("password", "qwer1234!") { "비밀번호 \($0)" }, one("password", "qwer1234!") { "비번: \($0)" }, one("password", "qwer1234!") { "임시 비밀번호: '\($0)'" },
            one("password", "correct-horse-9") { "Passwort: \($0)" }, one("password", "x9!kLm") { "PW \($0)" }, one("password", "Sommer2026!") { "Password\n\($0)" },
            one("code", "482913") { "인증번호 [\($0)]를 입력하세요" }, one("code", "482913") { "Your verification code is \($0)" }, one("code", "482 913") { "Code: \($0)" },
            one("code", "7391") { "PIN: \($0)" }, one("code", "482") { "CVC \($0)" },
        ]
    }()

    /// Ordinary text with numbers in it. It would still come back right, but the model translates it worse.
    static let harmless: [String] = [
        "Order 2026-1234 shipped on 2026-12-23", "Version 26.1.2 (build 25B78)", "Page 3 of 120", "1,234,567 downloads", "2026년 12월 23일 오후 3시 30분",
        "총 1,250,000원 결제", "$1,299.00 per year", "The file is 1536000 bytes", "Enter your password to continue", "Password must have at least 8 characters",
        "비밀번호를 입력하세요", "비밀번호는 8자 이상이어야 합니다", "Forgot password?", "Token expired 3 minutes ago", "Token: 3 left", "Error code: 404", "코드 404: 찾을 수 없음",
        "192.168.0.12", "Port 8080 is in use", "3.14159265358979", "Room 1204, 5th floor", "10:30 - 11:45", "2026-12-23 14:05:33", "서울특별시 강남구 테헤란로 123",
        "Follow @example for news", "ISO 9001:2015", "MacBook Pro 16-inch 2026", "iPhone 17 Pro Max 256GB", "npm install --save-dev typescript", "git commit -m 'Fix typo'",
        "https://example.com/articles/2026/12/how-to-translate", "getUserAccountByIdentifier", "internationalization-and-localization", "The meeting is at 3 pm",
        "100% 완료", "평점 4.8 (12,345개의 평가)", "우편번호 06236", "Chapter 12: 1914-1918", "Score 21-19, 18-21, 21-15", "A4 210 x 297 mm", "Secret Garden: season 2",
        "Access key features quickly", "비밀번호 변경 후 다시 로그인하세요", "암호화된 연결입니다", "Sign in with a passkey", "Your code is ready", "PIN 번호를 잊으셨나요?",
        "제품번호 A1234", "RTX 4090 24GB", "Flight KE901 departs 13:20", "Gate 254, seat 32A",
    ]

    /// Also written before the rules were changed, but nothing was changed because of what it showed.
    static let unseen: [RedactionCase] = {
        let visa = card("45", seed: 31), diners = card("36", length: 14, seed: 32, groups: [4, 6, 4]), master = card("22", seed: 33)
        let french = iban("FR", "30006000011234567890189"), dutch = iban("NL", "ABNA0417164300")
        let lab = "gl" + "pat-" + letters(20, 41), google = "AI" + "za" + letters(35, 42), hugging = "h" + "f_" + letters(34, 43)
        let package = "np" + "m_" + letters(36, 44), chat = "sk" + "-" + letters(48, 45), hook = letters(32, 46, from: "0123456789abcdef")
        let mail = "SG" + "." + letters(22, 47) + "." + letters(43, 48), base = letters(43, 49) + "=", pass = "Zug!fahrt88"
        return [
            one("email", "first.last@dept.example.edu") { "\($0), Mon 9:12" }, one("email", "hr@example.com") { "이력서는 \($0) 로 제출" },
            one("email", "kim_mj94@example.net") { "아이디: \($0)" }, one("email", "sales@example.co.uk") { "mailto:\($0)?subject=Hi" },
            RedactionCase(kind: "email", text: "To: hr@ example. com", secrets: ["hr@"]),
            RedactionCase(kind: "email", text: "kim_mj94@example.\nnet 님에게 보냄", secrets: ["kim_mj94"]),
            RedactionCase(kind: "email", text: "Write to first.last [at] example.com", secrets: ["first.last"]),
            one("card", visa) { "결제 카드: \($0)" }, one("card", diners) { "Diners \($0)" }, one("card", master) { "VISA/Master \($0) CVC 완료" },
            RedactionCase(kind: "card", text: "Card ending soon: " + visa.prefix(14) + "\n" + visa.suffix(4), secrets: [String(visa.prefix(14))]),
            RedactionCase(kind: "card", text: "Card " + visa.replacingOccurrences(of: " ", with: "."), secrets: [String(visa.suffix(4))]),
            RedactionCase(kind: "card", text: "카드 " + visa.dropLast(2) + "O" + visa.suffix(1), secrets: [String(visa.prefix(14))]),
            one("iban", grouped(french)) { "RIB \($0)" }, one("iban", dutch) { "Overboeken naar \($0)" },
            RedactionCase(kind: "iban", text: "IBAN\n" + grouped(dutch).prefix(14) + "\n" + grouped(dutch).dropFirst(15), secrets: [String(grouped(dutch).prefix(14))]),
            one("account", "3333-01-1234567") { "카카오뱅크 \($0)" }, one("account", "301-0123-4567-89") { "농협 \($0) 홍길동" }, one("account", "0123456789") { "Acct no. \($0)" },
            one("phone", "010.8765.4321") { "H.P \($0)" }, one("phone", "031-765-4321") { "대표번호 \($0) (내선 2)" }, one("phone", "1588-1234") { "고객센터 \($0)" },
            one("phone", "+1 (212) 555-0187") { "Tel. \($0)" }, one("phone", "+49 30 1234567") { "Fon \($0)" }, one("phone", "212.555.0187") { "\($0) mobile" },
            RedactionCase(kind: "phone", text: "연락처: 010-8765 -4321", secrets: ["8765"]),
            one("person", "010203-4123456") { "\($0) 본인 확인" }, one("person", "219-09-9999") { "Social security number: \($0)" }, one("person", "850101-1******") { "주민등록번호 \($0)" },
            one("key", lab) { "git clone https://oauth2:\($0)@git.example.com/a.git" }, one("key", google) { "key=\($0)&q=seoul" }, one("key", hugging) { "토큰: \($0)" },
            one("key", package) { "//registry.example.org/:_authToken=\($0)" }, one("key", chat) { "새 키가 생성되었습니다: \($0)" }, one("key", hook) { "X-Api-Key: \($0)" },
            one("key", mail) { "SENDGRID \($0)" }, one("key", base) { "SharedAccessKey=\($0);" },
            RedactionCase(kind: "key", text: "키: " + lab.prefix(16) + " " + lab.dropFirst(16), secrets: [String(lab.prefix(16))]),
            RedactionCase(kind: "key", text: "Copy it now: " + chat.prefix(30) + "\n" + chat.dropFirst(30), secrets: [String(chat.prefix(30)), String(chat.suffix(21))]),
            RedactionCase(kind: "key", text: "—–BEGIN OPENSSH " + "PRIVATE KEY—–\n" + letters(70, 50), secrets: [letters(70, 50)]),
            one("password", pass) { "Wi-Fi password \($0)" }, one("password", pass) { "와이파이 비밀번호: \($0)" }, one("password", pass) { "초기 비밀번호는 \($0) 입니다." },
            one("password", pass) { "user: mina / pass: \($0)" }, one("password", "hunter") { "Password = \($0)" }, one("password", pass) { "패스워드 \($0)" },
            one("password", pass) { "New password for mina is: “\($0)”" }, one("password", "tiger-lamp-seven") { "Passphrase: \($0)" },
            one("code", "093 482") { "Your one-time code: \($0)" }, one("code", "093482") { "[Web발신] 인증번호는 \($0) 입니다" }, one("code", "2580") { "비밀번호 네 자리: \($0)" },
            one("code", "G-582014") { "\($0) is your verification code." },
        ]
    }()

    static let harmlessUnseen: [String] = [
        "iOS 26.2 (23C55)", "Invoice INV-2026-00417 is due on 01/15/2027", "주문번호 20261223-0042", "송장번호 6891-2345", "운영시간 09:00~18:00", "재고 1,024개", "₩12,900", "€1.234,56",
        "Tuesday, December 23, 2026 at 3:05 PM", "Uploaded 128 of 4,096 files", "Password changed", "Passwords don't match", "비밀번호가 일치하지 않습니다", "비밀번호는 영문, 숫자를 포함해야 합니다",
        "New token created", "API key created", "키를 복사했습니다", "Code review requested", "Verification code sent", "인증번호가 발송되었습니다", "인증번호 6자리를 입력하세요", "Confirm your PIN",
        "Model No. WH-1000XM6", "https://en.example.org/wiki/Seoul_Metropolitan_Subway", "/usr/local/share/man/man1", "com.example.helper.launchagent.plist", "HTTP 500 Internal Server Error",
        "CONFIGURATION_BUILD_DIR", "supercalifragilisticexpialidocious", "Donaudampfschifffahrtsgesellschaft", "The answer is 42", "제3조 (정의) ① 이 약관에서", "서울 02번 버스", "Bus 7016 in 5 min",
        "2:1 win", "37.5665, 126.9780", "Temperature 21.5 °C", "1080p60", "Q4 2026 revenue rose 12.5%", "Lines 120-148", "p. 45-47", "ISBN 978-3-16-148410-0", "RFC 9110", "UTF-8", "SHA-256", "Covid-19",
        "Exhibit 12-B", "버전 3.2.1 (2026)", "KRW 1,350.40", "Bearer of good news",
    ]

    /// Written when the rules were done. 18 of 32 were found then, and the rules were improved with it.
    static let later: [RedactionCase] = {
        let visa = card("40", seed: 71), short = "gh" + "s_" + letters(36, 72), chat = "sk" + "-svcacct-" + letters(60, 73), swiss = iban("CH", "00762011623852957")
        let discord = letters(24, 74) + "." + letters(6, 75) + "." + letters(27, 76), mailgun = "key-" + letters(32, 77, from: "0123456789abcdef"), word = "Regen#Bogen42"
        return [
            one("email", "p.novak@mail.example.cz") { "Od: Pavel Novák <\($0)>" }, one("email", "team+billing@example.io") { "청구서 수신: \($0) (변경)" },
            RedactionCase(kind: "email", text: "minsu.lee@exarnple.corn 으로 인증 메일을 보냈습니다", secrets: ["minsu.lee"]),
            RedactionCase(kind: "email", text: "Signed in as minsu.lee © example.com", secrets: ["minsu.lee"]),
            one("card", visa) { "승인 신한 \($0) 일시불 32,000원" }, one("card", visa.replacingOccurrences(of: " ", with: "")) { "PAN \($0)=2904" },
            RedactionCase(kind: "card", text: visa.prefix(9) + " | " + visa.suffix(9), secrets: [String(visa.suffix(9))]),
            one("iban", grouped(swiss)) { "Konto: \($0), Bern" }, one("account", "1005-203-456789") { "토스뱅크 \($0) 이민수" }, one("account", "4481 0293 11") { "Kontonummer \($0)" },
            one("phone", "010-9876-5432") { "이민수 부장 (\($0))" }, one("phone", "+33 6 12 34 56 78") { "Portable : \($0)" }, one("phone", "06 12 34 56 78") { "Tél. \($0)" },
            one("phone", "090-1234-5678") { "携帯：\($0)" }, one("phone", "0171 2345678") { "Mobil \($0)" },
            one("person", "881130-1234567") { "성명 이민수 \($0) 서울" }, one("person", "M12345678") { "Passport No. \($0)" },
            one("key", short) { "GH_TOKEN: \($0)" }, one("key", chat) { "sk 키 \($0) 복사" }, one("key", discord) { "DISCORD \($0)" }, one("key", mailgun) { "api:\($0)" },
            one("key", "7c9e6679-7425-40de-944b-e07fc1f90ae7") { "client_id \($0)" }, one("key", "AB12C-DE34F-GH56J-KL78M-NP90Q") { "제품 키: \($0)" },
            one("password", word) { "ID minsu PW \($0)" }, one("password", word) { "login: minsu:\($0)" }, one("password", word) { "기존 비밀번호 → \($0)" },
            one("password", "moonlight") { "Password: \($0)" }, one("password", word) { "Mot de passe : \($0)" }, one("password", word) { "The password was changed to \($0)" },
            one("code", "771204") { "[카카오] 인증번호 \($0) 타인에게 알려주지 마세요" }, one("code", "771204") { "Use \($0) to verify your account" }, one("code", "771 204") { "2FA \($0)" },
        ]
    }()

    static let harmlessLater: [String] = [
        "Build 26B5045e succeeded in 41.2 s", "Merge pull request #418 from feature/login", "받은 편지함 (2,381)", "2026. 12. 23. (수) 오전 9:41", "₩3,450,000 (VAT 별도)", "배송 예정일 12/26~12/28",
        "Dimensions: 1206 × 2622 px at 460 ppi", "Mac Studio M4 Ultra, 128 GB", "제품 사양: 220V 60Hz 1500W", "Terms last updated 2026-11-02", "Your password will expire in 14 days", "비밀번호 재설정 링크를 보냈습니다",
        "Two-factor authentication is on", "토큰 사용량: 1,204개", "PASS: 128 tests", "Boarding pass", "Exit code: 1", "Season 3 Episode 12", "Kafka 3.9.0 released", "x86_64-unknown-linux-gnu", "3 × 4 = 12",
        "file_name_with_underscores_v2_final.docx", "Seoul 04524, Korea", "Tel Aviv", "24/7 support", "0.000123", "10 000 steps", "Track 7 of 14", "50% off until Dec 31", "Latitude 5450", "2025-2026 school year", "+15% more battery",
    ]

    /// Written after that. Nothing was changed because of what it showed, so this is the number to trust.
    static let last: [RedactionCase] = {
        let visa = card("49", seed: 91), jcb = card("35", seed: 92, by: "  "), polish = iban("PL", "109024021234567890123456")
        let linear = "lin" + "_api_" + letters(40, 93), azure = letters(86, 94) + "==", twilio = "SK" + letters(32, 95, from: "0123456789abcdef"), word = "Katze_77Blau"
        return [
            one("email", "yuna-choi@example.ac.kr") { "교수 최유나 | \($0) | 연구실 301" }, one("email", "a.rossi@example.it") { "Da: \($0) A: tutti" }, one("email", "support@example.shop") { "Schreiben Sie an \($0)" },
            RedactionCase(kind: "email", text: "yuna-choi@example.ac. kr 로 전송됨", secrets: ["yuna-choi"]), RedactionCase(kind: "email", text: "yuna-choi＠example，com", secrets: ["yuna-choi"]),
            one("card", visa) { "Kreditkarte \($0), gültig bis 08/28" }, one("card", jcb) { "JCB \($0)" }, RedactionCase(kind: "card", text: "카드번호 " + visa.dropLast(5) + "\n유효기간 08/28", secrets: [String(visa.dropLast(5))]),
            one("iban", grouped(polish)) { "Przelew na \($0)" }, one("account", "620-181234-567") { "외환 \($0) 최유나" }, one("account", "94160200188777") { "기업은행 \($0)" }, one("account", "021000021") { "Routing number \($0)" },
            one("phone", "010-3141-5926") { "최유나 \($0) · 디자인팀" }, one("phone", "+82-2-3141-5926") { "T \($0)" }, one("phone", "020 7946 0321") { "Ring \($0)" },
            one("phone", "080-1234-5678") { "TEL \($0)" }, one("phone", "555 0143") { "Ext. line \($0)" },
            one("person", "950704-2******") { "생년월일 \($0)" }, one("person", "536-22-1184") { "Tax ID: \($0)" }, one("person", "11-12-345678-90") { "운전면허 \($0)" },
            one("key", linear) { "LINEAR_KEY \($0)" }, one("key", azure) { "AccountKey=\($0)" }, one("key", twilio) { "SID: \($0)" }, one("key", "3f9a1c7be2") { "secret: \($0)" },
            RedactionCase(kind: "key", text: "복구 코드\n8f2k-91mz\nq7xp-40dv", secrets: ["8f2k-91mz", "q7xp-40dv"]),
            one("password", word) { "비번 \($0) 로 들어오세요" }, one("password", word) { "Temporary password: \($0) (expires in 24 h)" }, one("password", word) { "암호가 \($0)(으)로 변경됨" },
            one("password", word) { "wifi: Studio5G / \($0)" }, one("password", word) { "Kennwort: \($0)" },
            one("code", "604118") { "[국민은행] 인증번호(\($0))를 입력하세요" }, one("code", "604118") { "Dein Code lautet \($0)" },
        ]
    }()

    static let harmlessLast: [String] = [
        "Dec 23, 2026, 11:08 PM", "2,048 × 1,536", "주문 3건 · 합계 87,500원", "Swift 6.2.1", "Running 476 tests in 55 suites", "참가자 12명", "Meeting ID will be shared later", "Invoice total: €2.310,00",
        "비밀번호 표시", "암호를 잊어버렸습니까?", "Tokens used: 18%", "Passport control", "여권을 준비하세요", "Set to 21 degrees", "AirPods Pro 3", "CVE-2026-12345", "Building 7, Room 0412", "03/14/2026 - 03/18/2026",
        "Up to 7,680 x 4,320", "HTTP/1.1 200 OK", "v2.0.0-beta.3", "Line 1024, column 16", "2 of 3 completed", "문의: 고객센터", "KTX 217 열차 14:05 출발", "Level 42", "제 12 회 정기 총회", "E = mc2", "+3 more", "Q&A at 4",
    ]

    struct Rates {
        var found: [String: (Int, Int)] = [:]
        var missed: [String] = []
        var wrong: [String] = []
        var all: (Int, Int) { found.values.reduce((0, 0)) { ($0.0 + $1.0, $0.1 + $1.1) } }
    }

    static func measure(_ cases: [RedactionCase], _ harmless: [String]) -> Rates {
        var rates = Rates()
        for item in cases {
            var redactor = Redactor()
            let redacted = redactor.redact(item.text)
            #expect(redacted.restore(redacted.text) == item.text)
            let isFound = item.secrets.allSatisfy { !redacted.text.contains($0) }
            let so = rates.found[item.kind] ?? (0, 0)
            rates.found[item.kind] = (so.0 + (isFound ? 1 : 0), so.1 + 1)
            if !isFound { rates.missed.append("\(item.kind): \(item.text)") }
        }
        for text in harmless {
            var redactor = Redactor()
            let redacted = redactor.redact(text)
            #expect(redacted.restore(redacted.text) == text)
            if redacted.count > 0 { rates.wrong.append(text) }
        }
        return rates
    }
}

@Suite("Redaction, measured")
struct RedactionSetTests {
    @Test("115: how much of a set of made-up secrets is found, and how often ordinary text is touched")
    func rates() {
        for (name, secrets, ordinary, floor) in [
            ("known", RedactionSet.known, RedactionSet.harmless, 69),
            ("unseen", RedactionSet.unseen, RedactionSet.harmlessUnseen, 50),
            ("later", RedactionSet.later, RedactionSet.harmlessLater, 30),
            ("last", RedactionSet.last, RedactionSet.harmlessLast, 22),
        ] {
            let rates = RedactionSet.measure(secrets, ordinary)
            let kinds = rates.found.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.0)/\($0.value.1)" }.joined(separator: ", ")
            print("REDACTION \(name): \(rates.all.0)/\(rates.all.1) found (\(kinds)), \(rates.wrong.count)/\(ordinary.count) ordinary texts touched")
            #expect(rates.all.0 >= floor && rates.wrong.count <= 1, "\(name)")
            for text in rates.missed { print("REDACTION \(name) missed \(text.debugDescription)") }
            for text in rates.wrong { print("REDACTION \(name) touched \(text.debugDescription)") }
        }
    }

    @Test("115: long and awkward text is searched quickly")
    func speed() {
        let limit = 10_000
        for piece in ["a", "1", "1 ", "A1b2", "-", "a.", "1-", "A ", "password ", "비밀번호 ", "4O12 ", "@", "a@b.", "+1 (", "eyJ", "sk-", " \n", "://a:", "AB12 "] {
            let text = String(String(repeating: piece, count: limit / piece.count + 1).prefix(limit))
            var redactor = Redactor()
            let start = ContinuousClock.now
            let redacted = redactor.redact(text)
            let time = ContinuousClock.now - start
            #expect(redacted.restore(redacted.text) == text)
            #expect(time < .seconds(2), "\(piece.debugDescription) took \(time)")
            if time > .milliseconds(200) { print("REDACTION slow \(piece.debugDescription) \(time)") }
        }
    }
}
