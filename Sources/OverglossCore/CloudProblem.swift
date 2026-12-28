import Foundation

/// What can go wrong with a cloud engine. Never holds an address, a key, or what the provider wrote:
/// its messages can quote the request.
public enum CloudProblem: Sendable, Equatable {
    case offline
    case keyMissing
    /// The Keychain has it, but macOS or the user didn't let the app read it.
    case keyUnreadable
    /// The Keychain didn't take it.
    case keyNotSaved
    case keyRejected
    /// The key is fine but may not do this.
    case notAllowed
    case modelMissing(CloudModel)
    /// Not accepted, for a reason the answer doesn't name in a way a program can rely on. With a model that needs
    /// retention, an organisation without it is the likely one.
    case notAccepted(CloudModel)
    case noCredit
    case spendingLimit
    case rateLimited(seconds: Int?)
    case overloaded
    case unavailable
    case timedOut
    case declined
    case cutOff
    /// Not in the agreed shape, or a check turned it down.
    case badAnswer
    /// More than one request may hold. Nothing was sent.
    case tooMuchText(limit: Int)
    /// The user turned the engine off, chose another model or put an app on the list while a capture was on its way.
    case withdrawn(wasSent: Bool)

    public var userMessage: String {
        switch self {
        case .offline: tr("You’re offline, so Claude can’t be reached.")
        case .keyMissing: tr("There’s no Claude key on this Mac.")
        case .keyUnreadable: tr("macOS didn’t let Overgloss read your Claude key. Try again and choose Allow, or enter the key again.")
        case .keyNotSaved: tr("The key works, but it couldn’t be saved in your keychain. Unlock the login keychain in Keychain Access, then try again.")
        case .keyRejected: tr("Your Claude key was rejected. It may have been deleted or have expired.")
        case .notAllowed: tr("Your Claude key isn’t allowed to do this. Check its rights in the Claude Console.")
        case .modelMissing(let model): tr("Your Claude key can’t use \(model.name).")
        case .notAccepted(let model):
            model.needsRetention
                ? tr("Anthropic didn’t accept this. With zero data retention, \(model.name) isn’t available, but \(CloudModel.haiku.name) is. It can also be a key that isn’t for one workspace, or a spending limit you set in the Claude Console.")
                : tr("Anthropic didn’t accept this. Use a key made for one workspace, and check the spending limits in the Claude Console.")
        case .noCredit: tr("Your Claude account has no credit left, or a payment failed. Check Billing in the Claude Console.")
        case .spendingLimit: tr("Your Claude account has reached its spending limit. You can change it in the Claude Console.")
        case .rateLimited(let seconds):
            seconds.map { tr("Too many requests to Claude. Try again in \(Self.time($0)).") } ?? tr("Too many requests to Claude. Try again in a minute.")
        case .overloaded: tr("Claude is very busy right now. Try again in a minute.")
        case .unavailable: tr("Claude has a problem right now. Try again in a minute.")
        case .timedOut: tr("Claude took too long to answer.")
        case .declined: tr("Claude declined to translate this text.")
        case .cutOff: tr("Claude’s answer was cut off. Choose a smaller area.")
        case .badAnswer: tr("A part of Claude’s answer looked wrong, so the original is shown.")
        case .tooMuchText(let limit): tr("This is too much text for one request (more than \(limit.formatted()) characters). Nothing was sent. Choose a smaller area.")
        case .withdrawn(wasSent: false): tr("The cloud settings changed, so this wasn’t sent.")
        case .withdrawn(wasSent: true): tr("The cloud settings changed, so this was stopped. Text that was already sent can’t be called back.")
        }
    }

    private static func time(_ seconds: Int) -> String {
        seconds < 100 ? tr("\(max(1, seconds)) s") : tr("\((seconds + 59) / 60) minutes")
    }

    /// Next to it there is always "Translate on This Mac".
    public var suggestedAction: OverglossError.Action {
        switch self {
        case .keyMissing, .keyNotSaved, .keyRejected, .notAllowed, .modelMissing: .openCloudSettings
        case .notAccepted(let model): model.needsRetention ? .useCheaperCloudModel : .openCloudSettings
        case .keyUnreadable, .rateLimited, .overloaded, .unavailable, .timedOut, .badAnswer, .withdrawn: .tryAgain
        case .offline, .noCredit, .spendingLimit, .declined, .cutOff, .tooMuchText: .translateOnThisMac
        }
    }

    /// It happened before anything left the Mac.
    public var isBeforeSending: Bool {
        switch self {
        case .offline, .keyMissing, .keyUnreadable, .tooMuchText, .withdrawn(wasSent: false): true
        default: false
        }
    }

    public var logCode: String {
        switch self {
        case .offline: "cloud.offline"
        case .keyMissing: "cloud.key.missing"
        case .keyUnreadable: "cloud.key.unreadable"
        case .keyNotSaved: "cloud.key.unsaved"
        case .keyRejected: "cloud.key.rejected"
        case .notAllowed: "cloud.forbidden"
        case .modelMissing: "cloud.model"
        case .notAccepted: "cloud.request"
        case .noCredit: "cloud.credit"
        case .spendingLimit: "cloud.limit"
        case .rateLimited: "cloud.rate"
        case .overloaded: "cloud.overloaded"
        case .unavailable: "cloud.unavailable"
        case .timedOut: "cloud.timeout"
        case .declined: "cloud.declined"
        case .cutOff: "cloud.cutoff"
        case .badAnswer: "cloud.response"
        case .tooMuchText: "cloud.size"
        case .withdrawn: "cloud.withdrawn"
        }
    }
}
