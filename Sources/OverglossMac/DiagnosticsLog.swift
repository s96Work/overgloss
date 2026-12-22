import Foundation
import OverglossCore
import os

/// Writes events to the system log, and keeps the last ones for "Copy diagnostics".
/// Only `DiagnosticEvent` can be recorded, and that has no room for screen text.
public final class DiagnosticsLog: DiagnosticLogging {
    private let logger = Logger(subsystem: "app.overgloss.mac", category: "jobs")
    private let recent = OSAllocatedUnfairLock<[String]>(initialState: [])
    private static let limit = 200

    public init() {}

    public func record(_ event: DiagnosticEvent) {
        let line = event.line
        logger.log("\(line, privacy: .public)")
        let stamp = Date.now.formatted(.iso8601)
        recent.withLock { lines in
            lines.append("\(stamp) \(line)")
            if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
        }
    }

    public var lines: [String] { recent.withLock { $0 } }
}
