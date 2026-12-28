import Foundation

/// The cloud models the user can choose. Prices in dollars for a million tokens, as docs/02 has them.
public enum CloudModel: String, Sendable, Codable, CaseIterable {
    case opus = "claude-opus-5-6"
    case haiku = "claude-haiku-5-5"

    public var name: String {
        switch self {
        case .opus: "Claude Opus 5.6"
        case .haiku: "Claude Haiku 5.5"
        }
    }

    public var inputPrice: Double {
        switch self {
        case .opus: 4
        case .haiku: 0.10
        }
    }

    public var outputPrice: Double {
        switch self {
        case .opus: 20
        case .haiku: 0.50
        }
    }

    /// Anthropic only offers it to organisations that let it keep the text for 30 days. The others work without, but
    /// only by a special agreement: an ordinary account has 30 days for every model.
    public var needsRetention: Bool { self == .opus }
}

/// The cloud engine's settings. The key isn't here: it is in the Keychain and nowhere else.
public struct CloudSettings: Sendable, Equatable, Codable {
    /// Goes up when what the user agrees to changes, so that they are asked again.
    public static let terms = 1

    public private(set) var isOn = false
    /// The wording the user agreed to. 0 is none.
    public private(set) var agreedTo = 0
    /// The user also agreed to a model that needs retention. Only then may it be used.
    public private(set) var agreedToRetention = false
    public var model: CloudModel = .opus
    /// Bundle identifiers. Password managers always stay on the Mac, so they aren't listed.
    public var neverSend: [String] = Self.neverSendAtFirst
    public var usage = CloudUsage()

    public static let neverSendAtFirst = ["com.apple.MobileSMS"]

    public init() {}

    /// The user read what is sent and what this model needs, agreed, and the key works.
    public mutating func turnOn(_ model: CloudModel) {
        isOn = true
        agreedTo = Self.terms
        agreedToRetention = model.needsRetention
        self.model = model
    }

    /// The user was told that this model needs retention, and wants it.
    public mutating func agreeToRetention(with model: CloudModel) {
        agreedToRetention = true
        self.model = model
    }

    public mutating func turnOff() {
        isOn = false
        agreedTo = 0
        agreedToRetention = false
    }

    /// Everything the user has to say yes to before this model may get text.
    var isAgreed: Bool { isOn && agreedTo == Self.terms && (agreedToRetention || !model.needsRetention) }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isOn = (try? values.decode(Bool.self, forKey: .isOn)) ?? false
        agreedTo = (try? values.decode(Int.self, forKey: .agreedTo)) ?? 0
        agreedToRetention = (try? values.decode(Bool.self, forKey: .agreedToRetention)) ?? false
        let known = try? values.decode(CloudModel.self, forKey: .model)
        model = known ?? .opus
        neverSend = (try? values.decode([Tolerant<String>].self, forKey: .neverSend))?.compactMap(\.value) ?? Self.neverSendAtFirst
        usage = (try? values.decode(CloudUsage.self, forKey: .usage)) ?? CloudUsage()
        // Half on would be a dead end: the settings would say on, and nobody would be asked again.
        if known == nil || !isAgreed { turnOff() }
    }
}

extension AppSettings {
    /// Turned on, agreed to and selected. Nothing is ever sent without all three.
    public var usesCloud: Bool { engine == .cloud && cloud.isAgreed }

    public mutating func turnOffCloud() {
        cloud.turnOff()
        if engine == .cloud { engine = macEngine }
    }

    /// Back to the Mac's own engines as they were, and to the cloud again. For the menu.
    public mutating func toggleCloud() { engine = usesCloud || !cloud.isAgreed ? macEngine : .cloud }
}

/// What was sent this month. Numbers only.
public struct CloudUsage: Sendable, Equatable, Codable {
    public struct Count: Sendable, Equatable, Codable {
        public var requests: Int
        public var characters: Int
        public var inputTokens: Int
        public var outputTokens: Int

        public init(requests: Int = 0, characters: Int = 0, inputTokens: Int = 0, outputTokens: Int = 0) {
            self.requests = requests
            self.characters = characters
            self.inputTokens = inputTokens
            self.outputTokens = outputTokens
        }

        static func + (one: Count, other: Count) -> Count {
            Count(
                requests: one.requests + other.requests, characters: one.characters + other.characters,
                inputTokens: one.inputTokens + other.inputTokens, outputTokens: one.outputTokens + other.outputTokens)
        }
    }

    /// For example "2026-12".
    private var month = ""
    /// By model ID.
    private var counts: [String: Count] = [:]

    public init() {}

    public mutating func add(_ count: Count, model: CloudModel, month: String = month(of: Date())) {
        if month != self.month {
            self.month = month
            counts = [:]
        }
        counts[model.rawValue] = (counts[model.rawValue] ?? Count()) + count
    }

    public func total(in month: String = month(of: Date())) -> Count {
        month == self.month ? counts.values.reduce(Count(), +) : Count()
    }

    /// An estimate from the list prices. The bill is Anthropic's.
    public func dollars(in month: String = month(of: Date())) -> Double {
        guard month == self.month else { return 0 }
        return counts.reduce(0) { sum, entry in
            guard let model = CloudModel(rawValue: entry.key) else { return sum }
            return sum + (Double(entry.value.inputTokens) * model.inputPrice + Double(entry.value.outputTokens) * model.outputPrice) / 1_000_000
        }
    }

    public static func month(of date: Date, in zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month], from: date)
        let month = parts.month ?? 0
        return "\(parts.year ?? 0)-\(month < 10 ? "0" : "")\(month)"
    }

    public static func text(dollars: Double) -> String {
        if dollars <= 0 { return "$0.00" }
        if dollars < 0.01 { return tr("less than $0.01") }
        let cents = Int((dollars * 100).rounded())
        let amount = "$\(cents / 100).\(cents % 100 < 10 ? "0" : "")\(cents % 100)"
        return tr("about \(amount)")
    }
}
