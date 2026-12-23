import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore

/// A made-up screen with our own words. On a Mac the snapshot tests draw it with real fonts; on Linux
/// the same places, sizes and colours go through the core.
public struct ScreenFixture: Sendable {
    public struct Element: Sendable {
        public enum Anchor: Sendable { case left, center, right }

        public let text: String
        /// Top of the line, at the side `anchor` names. For vertical text the top right corner of the column.
        public let origin: CGPoint
        public var size: CGFloat = 13
        public var isBold = false
        public var isVertical = false
        public var anchor = Anchor.left
        /// Nil is the page's own text colour.
        public var color: PixelColor?
    }

    /// A button, field or picture.
    public struct Plate: Sendable {
        public let frame: CGRect
        public let color: PixelColor
        public var radius: CGFloat = 6
    }

    public let name: String
    public var size = CGSize(width: 720, height: 400)
    public var target = LanguageTag.english
    public var reads: [LanguageTag] = [.korean]
    public var elements: [Element]
    public var plates: [Plate] = []
    /// By the beginning of a block's text. Anything else comes back twice, which is long.
    public let answers: [String: String]
    public var isDark = false

    public var background: PixelColor { isDark ? Self.gray(0.12) : .white }
    public var ink: PixelColor { isDark ? Self.gray(0.92) : .black }

    public static func gray(_ value: Double) -> PixelColor { PixelColor(red: value, green: value, blue: value) }

    public func dark() -> ScreenFixture {
        var copy = self
        copy.isDark = true
        // Grey plates turn dark with the page; coloured ones stay.
        copy.plates = plates.map { plate in
            let isGray = plate.color.red == plate.color.green && plate.color.green == plate.color.blue
            return isGray ? Plate(frame: plate.frame, color: Self.gray(0.28), radius: plate.radius) : plate
        }
        return copy
    }

    public func answer(_ text: String) -> String {
        answers.filter { text.hasPrefix($0.key) }.max { $0.key.count < $1.key.count }?.value ?? "\(text) \(text)"
    }

    /// Where the lines are, in points. `measure` gives the size of an element's text; for vertical text
    /// the size of the column.
    public func boxes(_ measure: (Element) -> CGSize) -> [CGRect] {
        elements.map { element in
            let size = measure(element)
            let x: CGFloat
            switch element.anchor {
            case .left: x = element.isVertical ? element.origin.x - size.width : element.origin.x
            case .center: x = element.origin.x - size.width / 2
            case .right: x = element.origin.x - size.width
            }
            return CGRect(origin: CGPoint(x: x, y: element.origin.y), size: size)
        }
    }

    /// What an OCR engine would return for these boxes, in pixels at `scale`.
    public func lines(_ boxes: [CGRect], scale: CGFloat = 2) -> [TextLine] {
        zip(elements, boxes).map { element, box in
            TextLine(
                text: element.text,
                box: CGRect(x: box.minX * scale, y: box.minY * scale, width: box.width * scale, height: box.height * scale),
                isVertical: element.isVertical)
        }
    }

    /// The whole way through the core, with this fixture's answers for the engine.
    public func run(_ image: CapturedImage, lines: [TextLine]) async -> JobSnapshot? {
        let engine = FakeEngine { job, output in
            for segment in job.segments { output.yield(TranslatedBlock(id: segment.id, text: answer(segment.text))) }
        }
        let coordinator = TranslationCoordinator(
            recognizer: FakeRecognizer(lines: lines), grouper: BlockGrouper(words: NoWordCheck()),
            resolver: LanguageResolver(detector: FakeDetector()), router: EngineRouter(order: [engine]))
        var last: JobSnapshot?
        for await next in await coordinator.start(
            preferences: LanguagePreferences(target: target, reads: reads), capture: { [image] })
        { last = next }
        return last
    }

    // MARK: - The screens

    public static let all: [ScreenFixture] = [
        article, arabicArticle, menu, dialog, form, arabicSource, vertical, verticalToChinese, poster, crowded, tiny, colors,
        menuBar, table, mixed, narrow,
    ] + stacked

    private static func column(_ texts: [String], x: CGFloat, y: CGFloat, step: CGFloat, size: CGFloat = 13) -> [Element] {
        texts.enumerated().map { Element(text: $1, origin: CGPoint(x: x, y: y + CGFloat($0) * step), size: size) }
    }

    private static func button(_ text: String, _ frame: CGRect, _ color: PixelColor = gray(0.87), ink: PixelColor? = nil)
        -> (Element, Plate)
    {
        (
            Element(text: text, origin: CGPoint(x: frame.midX, y: frame.midY - 8), anchor: .center, color: ink),
            Plate(frame: frame, color: color)
        )
    }

    private static let blue = PixelColor(red: 0, green: 0.4, blue: 0.9)

    private static let articleElements: [Element] =
        column(["개인정보", "알림설정", "언어설정", "화면설정"], x: 24, y: 30, step: 24)
        + [Element(text: "시작하기 전에", origin: CGPoint(x: 170, y: 26), size: 22, isBold: true)]
        + column(
            [
                "오버글로스는 화면에 보이는 글자를 읽어서 바로 번역해 주는", "프로그램입니다. 모든 작업은 이 기기에서 이루어지며 어떤 내용도",
                "밖으로 보내지 않습니다. 처음 사용할 때에는 언어 파일을 한 번", "내려받아야 합니다.",
            ], x: 170, y: 74, step: 27, size: 15)
        + column(["이름", "예산", "편지"], x: 170, y: 216, step: 26) + column(["크기", "12 MB", "3 MB"], x: 330, y: 216, step: 26)
        + column(["날짜", "어제", "오늘"], x: 490, y: 216, step: 26)

    public static let article = ScreenFixture(
        name: "article", elements: articleElements,
        answers: [
            "개인정보": "Privacy", "알림설정": "Notification settings", "언어설정": "Language settings", "화면설정": "Display settings",
            "시작하기": "Before you get started",
            "오버글로스는":
                "Overgloss reads the text that is visible on your screen and translates it right away. All of the work happens on this device, and nothing is ever sent anywhere else. You need to download the language files once, the first time you use it.",
            "이름": "Name", "크기": "Size", "날짜": "Date", "예산": "Budget", "어제": "Yesterday", "편지": "Letter", "오늘": "Today",
        ])

    public static let arabicArticle = ScreenFixture(
        name: "to-arabic", target: LanguageTag(bcp47: "ar"), elements: articleElements,
        answers: [
            "개인정보": "الخصوصية", "알림설정": "إعدادات الإشعارات", "언어설정": "إعدادات اللغة", "화면설정": "إعدادات العرض",
            "시작하기": "قبل أن تبدأ",
            "오버글로스는":
                "يقرأ Overgloss النص الظاهر على شاشتك ويترجمه على الفور. يتم كل العمل على هذا الجهاز ولا يُرسل أي شيء إلى أي مكان آخر. تحتاج إلى تنزيل ملفات اللغة مرة واحدة فقط.",
            "이름": "الاسم", "크기": "الحجم", "날짜": "التاريخ", "예산": "الميزانية", "어제": "أمس", "편지": "رسالة", "오늘": "اليوم",
        ])

    public static let menu: ScreenFixture = {
        let names = ["새 문서", "열기…", "최근 사용 항목 열기", "닫기", "다른 이름으로 저장…", "인쇄…"]
        let keys = ["⌘N", "⌘O", "", "⌘W", "⇧⌘S", "⌘P"]
        let frame = CGRect(x: 40, y: 24, width: 250, height: 172)
        return ScreenFixture(
            name: "menu", size: CGSize(width: 480, height: 230),
            elements: column(names, x: 56, y: 36, step: 26)
                + keys.enumerated().filter { !$1.isEmpty }.map {
                    Element(text: $1, origin: CGPoint(x: 276, y: 36 + CGFloat($0) * 26), anchor: .right)
                },
            plates: [Plate(frame: frame, color: gray(0.94), radius: 10)],
            answers: [
                "새 문서": "New Document", "열기": "Open…", "최근": "Open Recent", "닫기": "Close",
                "다른": "Save Under a Different Name…", "인쇄": "Print…",
            ])
    }()

    public static let dialog: ScreenFixture = {
        let buttons = [
            button("저장 안 함", CGRect(x: 60, y: 160, width: 104, height: 30)),
            button("취소", CGRect(x: 236, y: 160, width: 84, height: 30)),
            button("저장", CGRect(x: 332, y: 160, width: 84, height: 30), blue, ink: .white),
        ]
        return ScreenFixture(
            name: "dialog", size: CGSize(width: 480, height: 230),
            elements: [Element(text: "변경한 내용을 저장할까요?", origin: CGPoint(x: 60, y: 40), size: 15, isBold: true)]
                + column(["저장하지 않으면 마지막으로 저장한 뒤에", "바꾼 내용이 모두 사라집니다."], x: 60, y: 74, step: 19)
                + buttons.map(\.0),
            plates: buttons.map(\.1),
            answers: [
                "변경한": "Do you want to save the changes?",
                "저장하지": "If you don’t save, everything you changed since the last save will be lost.",
                "저장 안 함": "Don’t Save", "취소": "Cancel", "저장": "Save",
            ])
    }()

    public static let form: ScreenFixture = {
        let rows = [("이름", "김하늘"), ("전화번호", "휴대전화"), ("받는 주소", "서울시 마포구"), ("알림 방법", "전자우편")]
        return ScreenFixture(
            name: "form", size: CGSize(width: 480, height: 230),
            elements: rows.enumerated().flatMap { index, row in
                let y = 34 + CGFloat(index) * 38
                return [
                    Element(text: row.0, origin: CGPoint(x: 150, y: y), anchor: .right),
                    Element(text: row.1, origin: CGPoint(x: 174, y: y)),
                ]
            },
            plates: rows.indices.map {
                Plate(frame: CGRect(x: 164, y: 28 + CGFloat($0) * 38, width: 260, height: 28), color: gray(0.92))
            },
            answers: [
                "이름": "Name", "전화번호": "Phone number", "받는 주소": "Delivery address", "알림 방법": "Notify me by",
                "김하늘": "Kim Haneul", "휴대전화": "Mobile phone", "서울시": "Mapo District, Seoul", "전자우편": "Email",
            ])
    }()

    public static let arabicSource = ScreenFixture(
        name: "from-arabic", size: CGSize(width: 480, height: 230), reads: [LanguageTag(bcp47: "ar")],
        elements: [
            Element(text: "إعدادات الصوت", origin: CGPoint(x: 440, y: 28), size: 20, isBold: true, anchor: .right),
            Element(text: "مستوى الصوت", origin: CGPoint(x: 440, y: 74), anchor: .right),
            Element(text: "كتم صوت التنبيهات", origin: CGPoint(x: 440, y: 102), anchor: .right),
            Element(text: "اختيار مكبر الصوت", origin: CGPoint(x: 440, y: 130), anchor: .right),
        ],
        answers: [
            "إعدادات": "Sound settings", "مستوى": "Volume", "كتم": "Mute alert sounds", "اختيار": "Choose a speaker",
        ])

    private static let verticalElements: [Element] = [
        "今日はとても天気がいいので", "公園までゆっくり歩いて", "行くことにしました。",
    ].enumerated().map {
        Element(text: $1, origin: CGPoint(x: 400 - CGFloat($0) * 30, y: 40), size: 18, isVertical: true)
    } + [Element(text: "春の一日", origin: CGPoint(x: 460, y: 40), size: 26, isBold: true, isVertical: true)]

    public static let vertical = ScreenFixture(
        name: "vertical", size: CGSize(width: 560, height: 360), reads: [.japanese], elements: verticalElements,
        answers: [
            "今日は": "The weather is so nice today that I decided to take a slow walk to the park.", "春の": "A day in spring",
        ])

    public static let verticalToChinese = ScreenFixture(
        name: "vertical-to-chinese", size: CGSize(width: 560, height: 360), target: LanguageTag(bcp47: "zh-Hant"),
        reads: [.japanese], elements: verticalElements,
        answers: ["今日は": "今天天氣非常好，所以我決定慢慢走到公園去散步。", "春の": "春日一天"])

    public static let poster = ScreenFixture(
        name: "poster", size: CGSize(width: 480, height: 260),
        elements: [
            Element(text: "여름 음악 축제", origin: CGPoint(x: 240, y: 40), size: 30, isBold: true, anchor: .center),
            Element(text: "시청 앞 광장에서 무료로 열립니다", origin: CGPoint(x: 240, y: 96), size: 15, anchor: .center),
            Element(text: "비가 오면 다음 날로", origin: CGPoint(x: 240, y: 120), size: 15, anchor: .center),
            Element(text: "칠월 이십일 저녁 일곱 시", origin: CGPoint(x: 240, y: 190), size: 13, anchor: .center),
        ],
        answers: [
            "여름": "Summer Music Festival",
            "시청": "Free admission on the square in front of the city hall. Moves to the next day if it rains",
            "비가": "Moves to the next day if it rains",
            "칠월": "July 20th, 7 in the evening",
        ])

    /// A tight grid where most translations have nowhere to go.
    public static let crowded = ScreenFixture(
        name: "crowded", size: CGSize(width: 480, height: 230),
        elements: (0..<8).flatMap { row in
            (0..<6).map { column in
                Element(
                    text: ["설정", "복사", "공유", "삭제", "이동", "보기"][(row + column) % 6],
                    origin: CGPoint(x: 20 + CGFloat(column) * 74, y: 16 + CGFloat(row) * 25), size: 12)
            }
        },
        answers: [
            "설정": "Advanced configuration options", "복사": "Copy", "공유": "Share with other people", "삭제": "Delete permanently",
            "이동": "Move", "보기": "View",
        ])

    public static let tiny = ScreenFixture(
        name: "tiny", size: CGSize(width: 480, height: 230),
        elements: column(["저작권 안내", "이용 약관", "개인정보 처리 방침", "고객 지원"], x: 30, y: 30, step: 30, size: 7)
            + [Element(text: "모든 권리는 만든 사람에게 있습니다", origin: CGPoint(x: 200, y: 30), size: 6)],
        answers: [
            "저작권": "Copyright notice", "이용": "Terms of use", "개인정보": "Privacy policy", "고객": "Customer support",
            "모든": "All rights belong to the author",
        ])

    public static let colors: ScreenFixture = {
        let pale = PixelColor(red: 0.95, green: 0.85, blue: 0.2), green = PixelColor(red: 0.2, green: 0.62, blue: 0.35)
        let buttons = [
            button("계속하기", CGRect(x: 40, y: 40, width: 180, height: 44), pale, ink: .white),
            button("나중에", CGRect(x: 250, y: 40, width: 180, height: 44), green, ink: PixelColor(red: 0.8, green: 1, blue: 0.8)),
            button("도움말", CGRect(x: 40, y: 120, width: 120, height: 26), blue, ink: PixelColor(red: 0.3, green: 0.6, blue: 1)),
        ]
        return ScreenFixture(
            name: "colors", size: CGSize(width: 480, height: 200), elements: buttons.map(\.0),
            plates: buttons.map(\.1), answers: ["계속": "Continue", "나중": "Maybe later", "도움말": "Help"])
    }()

    /// Titles close together at the top edge, and a clock that has no room to its right.
    public static let menuBar: ScreenFixture = {
        let titles = [("파일", 60), ("편집", 105), ("보기", 150), ("이동", 195), ("창", 240), ("도움말", 274)] as [(String, CGFloat)]
        return ScreenFixture(
            name: "menubar", size: CGSize(width: 720, height: 90),
            elements: titles.map { Element(text: $0.0, origin: CGPoint(x: $0.1, y: 4)) }
                + [Element(text: "십이월 이십삼일 수요일", origin: CGPoint(x: 710, y: 4), anchor: .right)],
            plates: [Plate(frame: CGRect(x: 0, y: 0, width: 720, height: 24), color: gray(0.88), radius: 0)],
            answers: [
                "파일": "File", "편집": "Edit", "보기": "View", "이동": "Go", "창": "Window", "도움말": "Help",
                "십이월": "Wednesday the 23rd of December",
            ])
    }()

    /// Rows and columns with hardly any room between them.
    public static let table: ScreenFixture = {
        let rows = [
            ["제품", "수량", "가격", "상태", "담당자"], ["연필", "120", "₩500", "배송 중", "김하늘"],
            ["공책", "45", "₩2,300", "재고 없음", "이바다"], ["지우개", "8", "₩700", "배송 완료", "박산"],
            ["가위", "31", "₩3,100", "주문 접수", "최강"], ["풀", "64", "₩900", "반품", "정들"],
        ]
        return ScreenFixture(
            name: "table", size: CGSize(width: 480, height: 150),
            elements: rows.enumerated().flatMap { row, cells in
                cells.enumerated().map { column, text in
                    // Numbers are set against the right edge of their column, as in a spreadsheet.
                    let isNumber = row > 0 && (column == 1 || column == 2)
                    return Element(
                        text: text, origin: CGPoint(x: 14 + CGFloat(column) * 92 + (isNumber ? 70 : 0), y: 12 + CGFloat(row) * 21),
                        size: 12, isBold: row == 0, anchor: isNumber ? .right : .left)
                }
            },
            plates: [Plate(frame: CGRect(x: 6, y: 8, width: 468, height: 22), color: gray(0.9), radius: 0)],
            answers: [
                "제품": "Product", "수량": "Quantity", "가격": "Price", "상태": "Order status", "담당자": "Responsible person",
                "연필": "Pencil", "공책": "Notebook", "지우개": "Eraser", "가위": "Scissors", "풀": "Glue stick",
                "배송 중": "On its way", "재고": "Out of stock", "배송 완": "Delivered", "주문": "Order received", "반품": "Returned",
                "김하늘": "Kim Haneul", "이바다": "Lee Bada", "박산": "Park San", "최강": "Choi Kang", "정들": "Jeong Deul",
            ])
    }()

    /// An Arabic column that stays beside a Korean one that becomes Arabic.
    public static let mixed = ScreenFixture(
        name: "mixed", size: CGSize(width: 480, height: 190), target: LanguageTag(bcp47: "ar"),
        reads: [.korean, LanguageTag(bcp47: "ar")],
        elements: column(["일반", "소리와 알림", "화면", "개인정보 보호"], x: 30, y: 30, step: 32)
            + ["عام", "الصوت والإشعارات", "الشاشة", "الخصوصية"].enumerated().map {
                Element(text: $1, origin: CGPoint(x: 450, y: 30 + CGFloat($0) * 32), anchor: .right)
            } + column(["Wi-Fi 6", "48 kHz", "4K", "FileVault"], x: 200, y: 30, step: 32),
        answers: [
            "일반": "عام", "소리와": "الصوت والإشعارات", "화면": "الشاشة", "개인정보": "الخصوصية", "Wi": "واي فاي 6", "FileVault": "FileVault",
        ])

    /// Buttons that are hardly wider than their Korean labels.
    public static let narrow: ScreenFixture = {
        let labels = ["취소", "저장", "설정", "삭제"]
        let buttons = labels.enumerated().map { index, text in
            button(
                text, CGRect(x: 30 + CGFloat(index) * 52, y: 40, width: 46, height: 24), index == 1 ? accent : gray(0.87),
                ink: index == 1 ? .white : nil)
        } + [button("다시 시도", CGRect(x: 30, y: 90, width: 72, height: 24)), button("확인", CGRect(x: 110, y: 90, width: 40, height: 24))]
        return ScreenFixture(
            name: "narrow", size: CGSize(width: 480, height: 150), elements: buttons.map(\.0), plates: buttons.map(\.1),
            answers: ["취소": "Cancel", "저장": "Save", "설정": "Preferences", "삭제": "Delete", "다시": "Try again later", "확인": "OK"])
    }()

    /// The blue of macOS's default buttons, on which white has a contrast of only 4.
    private static let accent = PixelColor(red: 0, green: 122 / 255, blue: 1)

    /// Scripts that stack marks and need taller lines. No speaker has read the texts; they are here for their shape.
    private static let stacked: [ScreenFixture] = ([
        ("bengali", "bn", [
            "개인정보": "গোপনীয়তা", "알림설정": "বিজ্ঞপ্তির সেটিংস", "언어설정": "ভাষার সেটিংস", "화면설정": "স্ক্রিনের সেটিংস", "시작하기": "শুরু করার আগে",
            "오버글로스는": "Overgloss স্ক্রিনের লেখা পড়ে সঙ্গে সঙ্গে অনুবাদ করে। সব কাজ এই যন্ত্রেই হয়, কোনো কিছু বাইরে পাঠানো হয় না। প্রথমবার ব্যবহারের সময় ভাষার ফাইল একবার ডাউনলোড করতে হবে।",
            "이름": "নাম", "크기": "আকার", "날짜": "তারিখ", "예산": "বাজেট", "어제": "গতকাল", "편지": "চিঠি", "오늘": "আজ",
        ]),
        ("khmer", "km", [
            "개인정보": "ឯកជនភាព", "알림설정": "ការកំណត់ការជូនដំណឹង", "언어설정": "ការកំណត់ភាសា", "화면설정": "ការកំណត់អេក្រង់", "시작하기": "មុនពេលចាប់ផ្ដើម",
            "오버글로스는": "Overgloss អានអត្ថបទនៅលើអេក្រង់ ហើយបកប្រែភ្លាមៗ។ ការងារទាំងអស់ធ្វើឡើងនៅលើឧបករណ៍នេះ ហើយមិនផ្ញើអ្វីទៅខាងក្រៅទេ។ អ្នកត្រូវទាញយកឯកសារភាសាម្ដង។",
            "이름": "ឈ្មោះ", "크기": "ទំហំ", "날짜": "កាលបរិច្ឆេទ", "예산": "ថវិកា", "어제": "ម្សិលមិញ", "편지": "សំបុត្រ", "오늘": "ថ្ងៃនេះ",
        ]),
        ("burmese", "my", [
            "개인정보": "ကိုယ်ရေးလုံခြုံမှု", "알림설정": "အကြောင်းကြားချက် ဆက်တင်များ", "언어설정": "ဘာသာစကား ဆက်တင်များ", "화면설정": "မျက်နှာပြင် ဆက်တင်များ", "시작하기": "မစတင်မီ",
            "오버글로스는": "Overgloss သည် မျက်နှာပြင်ပေါ်ရှိ စာသားကို ဖတ်ပြီး ချက်ချင်း ဘာသာပြန်ပေးသည်။ လုပ်ဆောင်မှုအားလုံးကို ဤစက်ပေါ်တွင် ပြုလုပ်ပြီး မည်သည့်အရာကိုမျှ အပြင်သို့ မပို့ပါ။",
            "이름": "အမည်", "크기": "အရွယ်အစား", "날짜": "ရက်စွဲ", "예산": "ဘတ်ဂျက်", "어제": "မနေ့က", "편지": "စာ", "오늘": "ယနေ့",
        ]),
        ("urdu", "ur", [
            "개인정보": "رازداری", "알림설정": "اطلاعات کی ترتیبات", "언어설정": "زبان کی ترتیبات", "화면설정": "اسکرین کی ترتیبات", "시작하기": "شروع کرنے سے پہلے",
            "오버글로스는": "Overgloss اسکرین پر نظر آنے والا متن پڑھ کر فوراً ترجمہ کرتا ہے۔ سارا کام اسی آلے پر ہوتا ہے اور کچھ بھی باہر نہیں بھیجا جاتا۔ پہلی بار زبان کی فائلیں ایک بار ڈاؤن لوڈ کرنی ہوں گی۔",
            "이름": "نام", "크기": "سائز", "날짜": "تاریخ", "예산": "بجٹ", "어제": "گزشتہ کل", "편지": "خط", "오늘": "آج",
        ]),
    ] as [(String, String, [String: String])]).map {
        ScreenFixture(name: "to-\($0.0)", target: LanguageTag(bcp47: $0.1), elements: articleElements, answers: $0.2)
    }
}
