import Foundation

/// What may be reached, and nothing else. The lists are fixed in the source, so a changed
/// model list or a redirect can't add a host.
public struct EgressPolicy: Sendable {
    /// Hosts a request may start at, written out in full.
    let hosts: Set<String>
    /// Where a download may be redirected to. Matched from a dot, so "evil-hf.co" doesn't pass for ".hf.co".
    let downloadSuffixes: [String]
    /// Where something may be sent: these paths and no others. A policy with any allows nothing else, so the
    /// model downloads can't reach the cloud's host, and the cloud engine can't fetch.
    let postPaths: Set<String>
    /// "https", except in tests, which talk to a server on the same machine.
    let scheme: String

    /// Hugging Face, for AI models, sends files on to a storage host whose name depends on the region.
    /// GitHub, for the reading data, answers itself. scripts/check-network.sh has the same list.
    public static let models = EgressPolicy(
        hosts: ["huggingface.co", "raw.githubusercontent.com"], downloadSuffixes: [".hf.co", ".huggingface.co"])

    /// The optional cloud engine: one host and one path. Used only by `CloudGateway`.
    public static let anthropic = EgressPolicy(hosts: ["api.anthropic.com"], downloadSuffixes: [], postPaths: ["/v1/messages"])

    init(hosts: Set<String>, downloadSuffixes: [String], postPaths: Set<String> = [], scheme: String = "https") {
        self.hosts = hosts
        self.downloadSuffixes = downloadSuffixes
        self.postPaths = postPaths
        self.scheme = scheme
    }

    func allows(_ url: URL) -> Bool {
        guard postPaths.isEmpty, isClean(url), let host = Self.host(url) else { return false }
        return hosts.contains(host)
    }

    func allowsPost(_ url: URL) -> Bool {
        guard isClean(url), url.query == nil, url.fragment == nil, let host = Self.host(url) else { return false }
        return hosts.contains(host) && postPaths.contains(url.path(percentEncoded: true))
    }

    func allowsDownloadRedirect(to url: URL) -> Bool {
        guard postPaths.isEmpty, isClean(url), let host = Self.host(url) else { return false }
        return hosts.contains(host) || downloadSuffixes.contains { host.hasSuffix($0) }
    }

    /// Everything but a download stays on the host it started at.
    func allowsRedirect(from: URL, to url: URL) -> Bool {
        allows(url) && Self.host(from) == Self.host(url)
    }

    /// Right scheme and port, and no user name that could make an address look like another.
    private func isClean(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == scheme, url.user == nil, url.password == nil else { return false }
        return scheme != "https" || url.port == nil || url.port == 443
    }

    static func host(_ url: URL) -> String? { url.host?.lowercased() }
}

/// Why a request ended. Never holds an address, a header or a body.
public enum EgressError: Error, Sendable, Equatable {
    case hostNotAllowed
    case badStatus(Int)
    case timedOut
    case offline
    /// Both in bytes. `needed` is what is still missing, with the reserve.
    case notEnoughSpace(needed: Int64, free: Int64)
    case wrongSize
    case wrongChecksum
    case fileProblem
    /// Another copy of the app is downloading the same file.
    case inUse
    case tooLarge
    case cancelled
    /// Whoever asked for the request took it back before it went out.
    case withdrawn

    public var logCode: String {
        switch self {
        case .hostNotAllowed: "egress.host"
        case .badStatus(let status): "egress.status.\(status)"
        case .timedOut: "egress.timeout"
        case .offline: "egress.offline"
        case .notEnoughSpace: "egress.space"
        case .wrongSize: "egress.size"
        case .wrongChecksum: "egress.checksum"
        case .fileProblem: "egress.file"
        case .inUse: "egress.in-use"
        case .tooLarge: "egress.large"
        case .cancelled: "egress.cancelled"
        case .withdrawn: "egress.withdrawn"
        }
    }
}

/// One line per request: the host, how it ended, how long it took and how much came. Never more.
public struct EgressRecord: Sendable, Equatable {
    public let host: String
    /// 0 when no answer came.
    public let status: Int
    public let milliseconds: Int
    public let bytes: Int64
}

public typealias EgressLog = @Sendable (EgressRecord) -> Void
