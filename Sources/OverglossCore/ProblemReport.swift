import Foundation

/// What a person can copy into a bug report. It is made of the version, the Mac and the recorded events, and an
/// event has no room for text from the screen (see `DiagnosticEvent`).
public struct ProblemReport: Sendable, Equatable {
    public var version: String
    public var system: String
    public var chip: String
    /// Of the Mac, in GB.
    public var memory: Int
    /// The recorded events, oldest first.
    public var events: [String]

    public init(version: String, system: String, chip: String, memory: Int, events: [String]) {
        self.version = version
        self.system = system
        self.chip = chip
        self.memory = memory
        self.events = events
    }

    public var text: String {
        let head = ["Overgloss \(version)", "macOS \(system)", "\(chip), \(memory) GB"]
        return (head + [""] + (events.isEmpty ? ["No events since Overgloss was opened."] : events)).joined(separator: "\n")
    }
}
