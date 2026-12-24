import Foundation
import OverglossCore

/// What an answer other than 200 means for the user. Decided by status, type and code. The API's own message is never
/// read: Anthropic may change its words, and it can quote the request.
enum ClaudeFailure {
    struct Detail: Decodable {
        struct Details: Decodable { let error_code: String? }
        let type: String
        let details: Details?
    }

    private struct Body: Decodable { let error: Detail? }

    static func problem(_ status: CloudStatus, body: Data, model: CloudModel) -> CloudProblem {
        let error = (try? JSONDecoder().decode(Body.self, from: body))?.error
        if error?.details?.error_code == "enforced_spend_limit_reached" { return .spendingLimit }
        switch status.code {
        case 400: return .notAccepted(model)
        case 401: return .keyRejected
        case 402: return .noCredit
        case 403: return .notAllowed
        case 404: return .modelMissing(model)
        case 408, 504: return .timedOut
        case 429: return .rateLimited(seconds: status.retryAfter.map { Int(min($0, 86_400).rounded(.up)) })
        case 529: return .overloaded
        case 500...: return .unavailable
        default: return .notAccepted(model)
        }
    }

    /// For an error in the middle of an answer, which has no status.
    static func problem(type: String, code: String?) -> CloudProblem {
        if code == "enforced_spend_limit_reached" { return .spendingLimit }
        switch type {
        case "overloaded_error": return .overloaded
        case "rate_limit_error": return .rateLimited(seconds: nil)
        case "timeout_error": return .timedOut
        case "authentication_error": return .keyRejected
        case "permission_error": return .notAllowed
        case "billing_error": return .noCredit
        default: return .unavailable
        }
    }
}
