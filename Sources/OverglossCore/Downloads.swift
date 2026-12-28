import Foundation

/// Sizes the way macOS writes them: 1.9 GB, 11 MB.
public enum ByteText {
    public static func short(_ bytes: Int64) -> String {
        let value = Double(max(0, bytes))
        if value >= 999_500_000 { return String(format: "%.1f GB", value / 1e9) }
        if value >= 999_500 { return "\(Int((value / 1e6).rounded())) MB" }
        return "\(Int((value / 1e3).rounded(.up))) KB"
    }
}

/// Why a download stopped, in words for the user.
public enum DownloadProblem: Error, Sendable, Equatable {
    /// `needed` is what is still missing, and some room to spare.
    case notEnoughSpace(needed: Int64, free: Int64)
    case interrupted
    /// The file wasn't the one we expect, and was deleted.
    case damaged
    case serverRefused
    case disk
    /// Another copy of the app is at it.
    case inUse

    public func message(for name: String) -> String {
        switch self {
        case .notEnoughSpace(let needed, let free):
            tr("\(name) needs \(ByteText.short(needed)) of free space. You have \(ByteText.short(free)).")
        case .interrupted: tr("The download was interrupted. Check your connection, then resume.")
        case .damaged: tr("The downloaded file was damaged and has been deleted. Try again.")
        case .serverRefused: tr("The download server didn’t send the file. Try again later.")
        case .disk: tr("The file couldn’t be saved on this Mac.")
        case .inUse: tr("Another copy of Overgloss is downloading this file.")
        }
    }
}

public enum DownloadState: Sendable, Equatable {
    case notDownloaded
    case downloading(received: Int64, total: Int64)
    /// Comparing the finished file with its checksum.
    case checking
    /// Stopped, with a part of the file kept. `problem` is nil when the user paused it.
    case paused(received: Int64, total: Int64, problem: DownloadProblem?)
    case failed(DownloadProblem)
    case ready

    /// From 0 to 100. Never 100 before the last byte is there.
    public static func percent(_ received: Int64, of total: Int64) -> Int {
        guard total > 0 else { return 0 }
        return Int((Double(min(received, total)) / Double(total) * 100).rounded(.down))
    }

    /// One line under the model's name.
    public var text: String {
        switch self {
        case .notDownloaded: tr("Not downloaded")
        case .downloading(let received, let total):
            tr("\(Self.percent(received, of: total))%, \(ByteText.short(received)) of \(ByteText.short(total))")
        case .checking: tr("Checking the file…")
        case .paused(let received, let total, _): tr("Download paused at \(Self.percent(received, of: total))%")
        case .failed: tr("Download failed")
        case .ready: tr("Ready")
        }
    }

    public var isBusy: Bool {
        switch self {
        case .downloading, .checking: true
        default: false
        }
    }

    /// Something's own file and one it shares with others, as one download. What others do with the shared file
    /// shows only once its own is there or on its way.
    public static func together(
        own: DownloadState, _ ownBytes: Int64, shared: DownloadState, _ sharedBytes: Int64
    ) -> DownloadState {
        if own == .notDownloaded || own == .ready && shared == .ready { return own }
        var received: Int64 = 0, problem: DownloadProblem?
        for (state, bytes) in [(own, ownBytes), (shared, sharedBytes)] {
            switch state {
            case .ready, .checking: received += bytes
            case .downloading(let part, _): received += part
            case .paused(let part, _, let why): (received, problem) = (received + part, problem ?? why)
            case .failed(let why): problem = problem ?? why
            case .notDownloaded: break
            }
        }
        let total = ownBytes + sharedBytes
        if own.isBusy || own == .ready && shared.isBusy { return .downloading(received: received, total: total) }
        if received == 0, let problem { return .failed(problem) }
        return .paused(received: received, total: total, problem: problem)
    }
}
