import Foundation
import OverglossCore

/// What a problem report says about the Mac: its chip and memory, not its name, owner or serial number.
public enum MacInfo {
    /// "Apple M3", for example.
    public static var chip: String {
        let name = "machdep.cpu.brand_string"
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return "Unknown chip" }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "Unknown chip" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// In GB.
    public static var memory: Int { Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) }

    public static func report(version: String, events: [String]) -> ProblemReport {
        ProblemReport(
            version: version, system: ProcessInfo.processInfo.operatingSystemVersionString, chip: chip, memory: memory,
            events: events)
    }
}
