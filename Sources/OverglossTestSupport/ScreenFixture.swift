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
    ] + pages + stacked

    /// Whole pages of the kinds that people read most.
    public static let pages = [manga, manhua, subtitles, subtitlesInTwoLanguages, essay, paper, news]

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
            answers: ["취소": "Cancel", "저장": "Save", "설정": "Preferences", "삭제": "Delete", "다시": "Try it again", "확인": "OK"])
    }()

    /// The blue of macOS's default buttons, on which white has a contrast of only 4.
    private static let accent = PixelColor(red: 0, green: 122 / 255, blue: 1)

    // MARK: - Pages

    /// Columns from right to left. `right` is the right edge of the first one.
    private static func columns(_ texts: [String], right: CGFloat, y: CGFloat, step: CGFloat = 20, size: CGFloat = 14, isBold: Bool = false)
        -> [Element]
    {
        texts.enumerated().map {
            Element(text: $1, origin: CGPoint(x: right - CGFloat($0) * step, y: y), size: size, isBold: isBold, isVertical: true)
        }
    }

    private static func centred(_ texts: [String], x: CGFloat, y: CGFloat, step: CGFloat = 20, size: CGFloat = 14, isBold: Bool = false, color: PixelColor? = nil)
        -> [Element]
    {
        texts.enumerated().map {
            Element(text: $1, origin: CGPoint(x: x, y: y + CGFloat($0) * step), size: size, isBold: isBold, anchor: .center, color: color)
        }
    }

    private static func panel(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Plate {
        Plate(frame: CGRect(x: x, y: y, width: width, height: height), color: PixelColor(red: 0.62, green: 0.68, blue: 0.74), radius: 0)
    }

    private static func bubble(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat = 24) -> Plate {
        Plate(frame: CGRect(x: x, y: y, width: width, height: height), color: gray(1), radius: radius)
    }

    /// Narrow bubbles close together, read from right to left.
    public static let manga = ScreenFixture(
        name: "manga", size: CGSize(width: 520, height: 560), reads: [.japanese],
        elements: columns(["昨日ここに", "置いた傘を", "知らない？"], right: 478, y: 46)
            + columns(["さあ……", "見てないよ"], right: 344, y: 100)
            + columns(["雨が降る", "前に帰ろう", "と言ったのに"], right: 240, y: 44)
            + columns(["ごめん"], right: 60, y: 120, size: 12)
            + columns(["その夜"], right: 494, y: 216)
            + columns(["もし傘が", "見つから", "なかったら", "どうしよう"], right: 418, y: 238)
            + columns(["大丈夫", "一緒に探そう"], right: 112, y: 234)
            + columns(["あった！"], right: 448, y: 404, step: 30, size: 22, isBold: true)
            + columns(["ほら", "机の下に", "ずっと", "あったよ"], right: 124, y: 396),
        plates: [
            panel(270, 14, 236, 180), panel(14, 14, 246, 180), panel(14, 204, 492, 150), panel(270, 364, 236, 182), panel(14, 364, 246, 182),
            bubble(408, 26, 84, 122), bubble(292, 84, 64, 106), bubble(166, 26, 88, 126), bubble(472, 208, 30, 62, radius: 0),
            bubble(330, 218, 100, 118), bubble(64, 216, 62, 124), bubble(396, 380, 80, 136), bubble(34, 376, 104, 100),
        ],
        answers: [
            "昨日": "Do you know where the umbrella is that I left here yesterday?", "さあ": "No idea… I haven’t seen it.",
            "雨が": "I told you we should go home before it starts to rain", "ごめん": "Sorry", "その夜": "That night",
            "もし": "What am I going to do if we can’t find the umbrella?", "大丈夫": "Don’t worry, we’ll look for it together",
            "あった": "Found it!", "ほら": "See? It was under the desk the whole time",
        ])

    /// Chinese lines in the middle of round bubbles, some of them ending in dots.
    public static let manhua = ScreenFixture(
        name: "manhua", size: CGSize(width: 480, height: 520), reads: [LanguageTag(bcp47: "zh-Hans")],
        elements: centred(["你昨天说的那家", "小店到底在哪里？"], x: 105, y: 38)
            + centred(["就在桥的旁边，", "你一直往前走", "就能看到……"], x: 365, y: 72)
            + centred(["可是那里", "什么都没有"], x: 88, y: 196)
            + centred(["真奇怪！"], x: 370, y: 206, size: 22, isBold: true)
            + centred(["第二天早上"], x: 395, y: 356, size: 12)
            + centred(["也许店主今天", "身体不舒服，所以", "没有开门……"], x: 120, y: 370)
            + centred(["那我们明天", "再来一次吧"], x: 355, y: 434),
        plates: [
            panel(12, 12, 456, 150), panel(12, 172, 222, 160), panel(246, 172, 222, 160), panel(12, 342, 456, 166),
            bubble(30, 24, 150, 66), bubble(290, 58, 150, 86), bubble(28, 182, 120, 64), bubble(300, 194, 140, 48),
            bubble(330, 350, 130, 26, radius: 0), bubble(30, 356, 180, 84), bubble(270, 422, 170, 62),
        ],
        answers: [
            "你昨天": "So where exactly is that little shop you told me about yesterday?",
            "就在桥": "Right next to the bridge. Keep walking straight ahead and you’ll see it…", "可是": "But there’s nothing there at all",
            "真奇怪": "How strange!", "第二天": "The next morning",
            "也许": "Maybe the shopkeeper wasn’t feeling well today and that’s why it was closed…", "那我们": "Then let’s come back again tomorrow",
        ])

    private static let film = Plate(
        frame: CGRect(x: 0, y: 0, width: 640, height: 360), color: PixelColor(red: 0.08, green: 0.1, blue: 0.17), radius: 0)

    /// A film with its title, a sign in the picture, a subtitle of two lines and the controls below it.
    public static let subtitles = ScreenFixture(
        name: "subtitles", size: CGSize(width: 640, height: 360),
        elements: [
            Element(text: "다섯 번째 이야기", origin: CGPoint(x: 20, y: 16), size: 14, color: .white),
            Element(text: "북쪽 시장 입구", origin: CGPoint(x: 150, y: 120), size: 16, isBold: true, color: .white),
            Element(text: "건너뛰기", origin: CGPoint(x: 620, y: 236), anchor: .right, color: .white),
        ] + centred(["어젯밤에 다리 위에서 너를 기다렸는데", "왜 아무 말도 없이 떠났어?"], x: 320, y: 268, step: 28, size: 22, color: .white)
            + [
                Element(text: "12:40", origin: CGPoint(x: 20, y: 336), size: 12, color: .white),
                Element(text: "자막 설정", origin: CGPoint(x: 540, y: 336), size: 12, color: .white),
                Element(text: "화질", origin: CGPoint(x: 600, y: 336), size: 12, color: .white),
            ],
        plates: [film],
        answers: [
            "다섯": "The fifth story", "북쪽": "Entrance to the north market", "건너": "Skip the opening",
            "어젯밤": "I waited for you on the bridge last night, so why did you leave without saying a single word?",
            "자막": "Subtitle settings", "화질": "Picture quality",
        ])

    /// The film's own English is right below the Korean, and has to stay readable.
    public static let subtitlesInTwoLanguages = ScreenFixture(
        name: "subtitles-two-languages", size: CGSize(width: 640, height: 360), target: LanguageTag(bcp47: "ja"),
        reads: [.korean, .japanese],
        elements: centred(["비가 그치면 같이 강가를 걸을까?"], x: 320, y: 276, size: 22, color: .white)
            + centred(["雨がやんだら川まで歩こうか"], x: 320, y: 308, size: 18, color: .white),
        plates: [film], answers: ["비가": "雨がやんだら、一緒に川のほとりを散歩しませんか？"])

    /// A long read: a title of two lines, a picture with its caption, a quotation and a list at the side.
    public static let essay = ScreenFixture(
        name: "essay", size: CGSize(width: 720, height: 560),
        elements: [Element(text: "생활", origin: CGPoint(x: 30, y: 20), size: 12, isBold: true, color: accent)]
            + column(["작은 마을의 도서관이", "다시 문을 연 이유"], x: 30, y: 42, step: 36, size: 28).map(bold)
            + column(["글 김하늘 · 사진 이바다"], x: 30, y: 122, step: 0, size: 11)
            + column(
                [
                    "마을 사람들은 비어 있던 도서관을 직접 고치기로", "했습니다. 낡은 책장을 새로 칠하고 깨진 창문을 바꾸는",
                    "데에 꼬박 두 달이 걸렸습니다. 이제 저녁마다 창문에서", "따뜻한 불빛이 새어 나옵니다.",
                ], x: 30, y: 156, step: 24, size: 14)
            + column(["새로 칠한 책장 앞에 모인 아이들"], x: 400, y: 292, step: 0, size: 11)
            + column(["“책을 빌리러 왔다가", "친구를 만나고 갑니다.”"], x: 60, y: 276, step: 28, size: 20).map(bold)
            + column(
                [
                    "도서관은 매주 토요일에 이야기 모임을 엽니다. 처음에는 세 명뿐이었지만", "지금은 의자가 모자랄 만큼 많은 사람이 찾아옵니다.",
                ], x: 30, y: 360, step: 24, size: 14)
            + column(["다음 모임에서는 할머니들이 옛날 노래를 들려줄 예정입니다."], x: 30, y: 424, step: 0, size: 14)
            + column(["함께 읽기"], x: 30, y: 456, step: 0, size: 15).map(bold)
            + column(["강가의 오래된 빵집", "섬으로 간 우체부", "밤에만 여는 서점"], x: 30, y: 484, step: 26, size: 12),
        plates: [Plate(frame: CGRect(x: 400, y: 150, width: 290, height: 134), color: PixelColor(red: 0.55, green: 0.66, blue: 0.5))],
        answers: [
            "생활": "Everyday life", "작은": "Why the library of a small village opened its doors again", "글": "Words by Kim Haneul, pictures by Lee Bada",
            "마을":
                "The people of the village decided to repair the empty library themselves. Painting the old shelves and replacing the broken windows took them two whole months. Now a warm light shines from the windows every evening.",
            "새로": "Children gathered in front of the freshly painted shelves", "“책을": "“You come to borrow a book and leave with a friend.”",
            "도서관은":
                "Every Saturday the library holds a story hour. Only three people came at first, but now so many turn up that there aren’t enough chairs.",
            "다음": "At the next meeting the grandmothers are going to sing old songs.", "함께": "Read more",
            "강가": "The old bakery by the river", "섬으로": "The postman who moved to an island", "밤에만": "The bookshop that only opens at night",
        ])

    private static func bold(_ element: Element) -> Element {
        var copy = element
        copy.isBold = true
        return copy
    }

    /// Two columns of small type with a summary above them, a formula and a footnote.
    public static let paper = ScreenFixture(
        name: "paper", size: CGSize(width: 660, height: 580), reads: [.japanese],
        elements: centred(["雨の日に人が歩く速さの変化について"], x: 330, y: 22, size: 19, isBold: true)
            + centred(["山田花子　田中一郎"], x: 330, y: 54, size: 11)
            + centred(["要旨"], x: 330, y: 80, size: 11, isBold: true)
            + column(
                [
                    "雨の日に駅前を歩く人の速さを三か月にわたって測った。傘を持つ人は晴れの日より", "ゆっくり歩き、信号の前で立ち止まる時間も長かった。風が強い日にはこの差がさらに",
                    "大きくなることがわかった。",
                ], x: 110, y: 100, step: 16, size: 11)
            + column(["はじめに"], x: 40, y: 164, step: 0, size: 12).map(bold)
            + column(
                [
                    "天気は人の動きに大きな影響を与える。しかし、雨が", "歩く速さをどのくらい変えるのかを調べた研究は多く", "ない。本稿では小さな町の駅前で行った観察をもとに",
                    "この問いに答える。観察は朝と夕方の二回行い、毎回", "百人の歩く速さを記録した。",
                ], x: 40, y: 186, step: 16, size: 11)
            + column(["方法"], x: 40, y: 280, step: 0, size: 12).map(bold)
            + column(
                [
                    "二本の線の間を歩く時間を測り、距離を時間で割って", "速さを求めた。走っている人と自転車に乗っている人は", "数えなかった。",
                ], x: 40, y: 302, step: 16, size: 11)
            + centred(["v = d / t"], x: 165, y: 362, size: 12)
            + column(["距離は二本の線の間を、時間は一人ずつ測った。"], x: 40, y: 392, step: 0, size: 11)
            + column(["結果"], x: 346, y: 164, step: 0, size: 12).map(bold)
            + column(
                [
                    "晴れの日の平均は毎秒一・四メートルだった。雨の日", "には毎秒一・二メートルまで下がった。荷物を持つ人", "ではさらに遅くなった。",
                ], x: 346, y: 186, step: 16, size: 11)
            + column(["図は天気と歩く速さの関係を示す"], x: 346, y: 356, step: 0, size: 11)
            + column(["おわりに"], x: 346, y: 388, step: 0, size: 12).map(bold)
            + column(["駅前の信号は雨の日に少し長くするとよい。今後は雪", "の日についても調べる予定である。"], x: 346, y: 410, step: 16, size: 11)
            + column(["＊観察は市の許可を得て行った。"], x: 40, y: 506, step: 0, size: 11) + centred(["12"], x: 330, y: 552, size: 11),
        plates: [Plate(frame: CGRect(x: 346, y: 246, width: 276, height: 100), color: PixelColor(red: 0.78, green: 0.84, blue: 0.92), radius: 0)],
        answers: [
            "雨の日に人": "How walking speed changes on rainy days", "山田": "Hanako Yamada, Ichiro Tanaka", "要旨": "Summary",
            "雨の日に駅":
                "For three months we measured how fast people walk in front of a station on rainy days. People with umbrellas walked more slowly than on sunny days and waited longer at the lights. On windy days the difference was larger still.",
            "はじめに": "Introduction",
            "天気":
                "The weather has a strong influence on how people move. Few studies, however, have asked how much rain changes the speed at which they walk. We answer this question with observations from the station of a small town, made every morning and evening, with one hundred people each time.",
            "方法": "Method",
            "二本":
                "We measured the time people needed between two lines and divided the distance by it. Runners and cyclists were not counted.",
            "距離は": "The distance is the one between the two lines, the time was taken for each person.", "結果": "Results",
            "晴れ": "On sunny days the mean was 1.4 metres per second. It fell to 1.2 metres per second in the rain, and further for people with bags.",
            "図は": "Weather and walking speed", "おわ": "Conclusion",
            "駅前": "The lights in front of the station should stay green a little longer in the rain. We plan to study snowy days next.",
            "＊観": "* The city gave permission for the observations.",
        ])

    /// The front page of a news site: a bar of sections, a main story, three cards, a numbered list and a line of breaking news.
    public static let news: ScreenFixture = {
        let sections = ["정치", "경제", "사회", "문화", "과학", "날씨", "운동"]
        let cards = [["새로운 다리가 내년", "봄에 문을 연다"], ["올겨울 첫눈은 다음", "주에 내릴 듯"], ["시장 상인들이 만든", "작은 음악회"]]
        let most = ["바다 위의 태양광 마을", "아이들이 고른 올해의 책", "버스 시간표가 바뀝니다", "하루 만 보 걷기의 효과", "오래된 영화관의 마지막 밤"]
        let pictures: [CGRect] = [CGRect(x: 24, y: 86, width: 230, height: 136)] + cards.indices.map { CGRect(x: 24 + CGFloat($0) * 164, y: 246, width: 150, height: 76) }
        let red = PixelColor(red: 0.75, green: 0.1, blue: 0.1)
        // One step at a time, because the compiler on Linux gives up on one long sum.
        var elements: [Element] = [Element(text: "아침바다신문", origin: CGPoint(x: 24, y: 10), size: 22, isBold: true)]
        elements += sections.enumerated().map { Element(text: $1, origin: CGPoint(x: 30 + CGFloat($0) * 58, y: 52), color: .white) }
        elements += column(["강변 공원이 두 배로", "넓어진다"], x: 268, y: 86, step: 30, size: 22).map(bold)
        elements += column(
            ["시는 오래된 공장 터를 공원으로 바꾸기로", "했다. 공사는 내년 여름에 시작하며 나무", "천 그루를 새로 심을 계획이다."], x: 268, y: 152, step: 20, size: 13)
        elements += column(["두 시간 전"], x: 268, y: 214, step: 0, size: 12)
        for (index, time) in ["어제", "오늘 아침", "사흘 전"].enumerated() {
            let x = 24 + CGFloat(index) * 164
            elements += column(cards[index], x: x, y: 330, step: 19, size: 14).map(bold)
            elements += column([time], x: x, y: 372, step: 0, size: 12)
        }
        elements.append(Element(text: "많이 본 뉴스", origin: CGPoint(x: 548, y: 86), size: 15, isBold: true))
        elements += column(most, x: 570, y: 118, step: 32)
        elements += column(["1", "2", "3", "4", "5"], x: 548, y: 115, step: 32, size: 17).map(bold)
        elements.append(Element(text: "속보", origin: CGPoint(x: 34, y: 409), isBold: true, color: .white))
        elements.append(Element(text: "남쪽 해안에 강한 바람, 배편 일부 취소", origin: CGPoint(x: 90, y: 409)))

        var plates: [Plate] = [Plate(frame: CGRect(x: 0, y: 46, width: 760, height: 28), color: PixelColor(red: 0.1, green: 0.2, blue: 0.4), radius: 0)]
        plates += pictures.map { Plate(frame: $0, color: PixelColor(red: 0.6, green: 0.7, blue: 0.75), radius: 0) }
        plates.append(Plate(frame: CGRect(x: 24, y: 402, width: 712, height: 28), color: gray(0.92), radius: 0))
        plates.append(Plate(frame: CGRect(x: 24, y: 402, width: 54, height: 28), color: red, radius: 0))
        return ScreenFixture(
            name: "news", size: CGSize(width: 760, height: 440), elements: elements, plates: plates,
            answers: [
                "아침": "The Morning Sea Newspaper", "정치": "Politics", "경제": "Economy", "사회": "Society", "문화": "Culture", "과학": "Science",
                "날씨": "Weather", "운동": "Sports", "강변": "The riverside park is going to be twice as large",
                "시는":
                    "The city has decided to turn the site of an old factory into a park. Work begins next summer, and a thousand new trees are to be planted.",
                "두 시간": "Two hours ago", "새로운": "The new bridge opens to the public next spring", "올겨울": "This winter’s first snow is expected next week",
                "시장": "A small concert put together by the market’s traders", "어제": "Yesterday", "오늘": "This morning", "사흘": "Three days ago",
                "많이": "Most read", "바다": "The solar village on the sea", "아이들": "The books of the year, chosen by children",
                "버스": "The bus timetable is changing", "하루": "What ten thousand steps a day do for you", "오래된": "The last night of an old cinema",
                "속보": "Breaking", "남쪽": "Strong winds on the south coast, some ferries cancelled",
            ])
    }()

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
