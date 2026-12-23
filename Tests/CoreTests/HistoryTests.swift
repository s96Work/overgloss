import Foundation
import OverglossTestSupport
import Testing

@testable import OverglossCore

/// A folder of its own and a clock the test turns.
private final class Bench: @unchecked Sendable {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("overgloss-history-\(UUID().uuidString)/History.noindex")
    private let lock = NSLock()
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { time } }
    func pass(days: Double) { lock.withLock { time += days * 86_400 } }

    func store(_ policy: HistoryPolicy = HistoryPolicy(isOn: true), maxBytes: Int = 5_000_000) -> HistoryStore {
        HistoryStore(folder: folder, policy: policy, maxBytes: maxBytes) { [self] in now }
    }

    func entry(_ original: String = "저장", _ translation: String = "Save", id: UUID = UUID()) -> HistoryEntry {
        HistoryEntry(id: id, date: now, source: .korean, target: .english, items: [HistoryItem(original: original, translation: translation)])
    }

    var file: URL { folder.appendingPathComponent("history.jsonl") }
    var text: String? { FileManager.default.contents(atPath: file.path).map { String(decoding: $0, as: UTF8.self) } }
    var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    deinit { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
}

@Suite("History")
struct HistoryTests {
    @Test("53: it is off to begin with, and nothing is written while it is off")
    func off() {
        #expect(!AppSettings().history.isOn)
        let bench = Bench(), store = bench.store(HistoryPolicy())
        #expect(!store.record(bench.entry()))
        #expect(store.entries().isEmpty)
        store.expire()
        store.deleteAll()
        #expect(!FileManager.default.fileExists(atPath: bench.folder.deletingLastPathComponent().path))
    }

    @Test("53: turned off, it takes nothing more; what is there stays until it is deleted or too old")
    func turnedOff() {
        let bench = Bench(), store = bench.store()
        #expect(store.record(bench.entry("하나", "One")))
        store.policy.isOn = false
        #expect(!store.record(bench.entry("둘", "Two")))
        #expect(bench.text?.contains("Two") == false)
        #expect(store.entries().count == 1)
        bench.pass(days: 8)
        store.expire()
        #expect(!store.hasEntries)
        #expect(bench.names == [])
    }

    @Test("53: only the history and the downloader write files")
    func onlyWriter() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let signs = [
            ".write(to", "createFile(", "forWritingTo", "forUpdating", "O_CREAT", "fopen", "createDirectory", "NSKeyedArchiver", "toFile:",
            "representation(using", "CGImageDestination", "UserDefaults", "FileWrapper", "NSSavePanel",
        ]
        var writers: [String: Set<String>] = [:]
        for file in try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap({ $0 as? URL })
        where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8)
            for sign in signs where code.contains(sign) { writers[file.lastPathComponent, default: []].insert(sign) }
        }
        #expect(writers["HistoryStore.swift"] == ["O_CREAT", "createDirectory"])
        writers["HistoryStore.swift"] = nil
        writers["Downloader.swift"] = nil
        // Settings, and the glossary where the user says so.
        #expect(writers["Settings.swift"] == ["UserDefaults"])
        writers["Settings.swift"] = nil
        // Settings of its own, for a test of the built app.
        #expect(writers["LiveSelfTest.swift"] == ["UserDefaults"])
        writers["LiveSelfTest.swift"] = nil
        #expect(Set(writers.keys).isSubset(of: ["GlossaryViews.swift"]), "\(writers)")
    }

    @Test("54: only this user can read the file, and it is text")
    func permissions() throws {
        let bench = Bench(), store = bench.store()
        store.record(bench.entry())
        func mode(_ url: URL) throws -> Int { try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber).intValue & 0o777 }
        #expect(try mode(bench.file) == 0o600)
        #expect(try mode(bench.folder) == 0o700)
        store.record(bench.entry("둘", "Two"))
        store.delete([try #require(store.entries().first).id])
        #expect(try mode(bench.file) == 0o600)
        #expect(bench.names == ["history.jsonl"])
        #expect(bench.text?.contains("저장") == true)
    }

    @Test("54: a link in its place is not followed")
    func link() throws {
        let bench = Bench(), store = bench.store()
        let other = bench.folder.deletingLastPathComponent().appendingPathComponent("other.txt")
        try FileManager.default.createDirectory(at: bench.folder, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: other)
        try FileManager.default.createSymbolicLink(at: bench.file, withDestinationURL: other)
        #expect(!store.record(bench.entry()))
        #expect(FileManager.default.contents(atPath: other.path) == Data("mine".utf8))
    }

    @Test("55: entries go when they are too old: while running, at the start, and at once when the time gets shorter")
    func expiry() {
        let bench = Bench()
        do {
            let store = bench.store(HistoryPolicy(isOn: true, days: 7))
            store.record(bench.entry("하나", "One"))
            bench.pass(days: 3)
            store.record(bench.entry("둘", "Two"))
            bench.pass(days: 4.1)
            // Never shown, even before anything cleaned up.
            #expect(store.entries().map(\.items[0].translation) == ["Two"])
            store.expire()
            #expect(bench.text?.contains("One") == false)
        }
        bench.pass(days: 3)
        #expect(bench.text?.contains("Two") == true)
        _ = bench.store(HistoryPolicy(isOn: true, days: 7))
        #expect(bench.names == [])

        let store = bench.store(HistoryPolicy(isOn: true, days: 30))
        store.record(bench.entry("셋", "Three"))
        bench.pass(days: 2)
        store.policy.days = 1
        #expect(store.entries().isEmpty)
        store.expire()
        #expect(bench.names == [])
    }

    @Test("55: a clock that was wrong neither deletes everything nor keeps anything forever")
    func clock() throws {
        let bench = Bench(), store = bench.store(HistoryPolicy(isOn: true, days: 7))
        bench.pass(days: 400)
        store.record(bench.entry("미래", "Future"))
        bench.pass(days: -400)
        #expect(store.entries().count == 1)
        store.expire()
        #expect(try #require(store.entries().first).date <= bench.now)
        bench.pass(days: 8)
        #expect(store.entries().isEmpty)
    }

    @Test("56: deleting one takes it out of the file, deleting all leaves nothing")
    func deleting() throws {
        let bench = Bench(), store = bench.store(), id = UUID()
        store.record(bench.entry("하나", "One", id: id))
        store.record(bench.entry("둘", "Two"))
        store.delete([id])
        #expect(store.entries().map(\.items[0].translation) == ["Two"])
        #expect(bench.text?.contains("One") == false)
        store.deleteAll()
        #expect(!FileManager.default.fileExists(atPath: bench.folder.path))
        #expect(store.record(bench.entry("셋", "Three")), "it goes on after that")
    }

    @Test("56: the same picture translated again replaces its entry")
    func replacing() {
        let bench = Bench(), store = bench.store(), id = UUID()
        store.record(bench.entry("은행", "Bank", id: id))
        store.record(bench.entry("둘", "Two"))
        store.record(bench.entry("은행", "Ginkgo nut", id: id))
        #expect(store.entries().map(\.items[0].translation) == ["Ginkgo nut", "Two"])
    }

    @Test("56: a damaged line, half a line and a left-over file cost nothing else")
    func damage() throws {
        let bench = Bench(), store = bench.store()
        store.record(bench.entry("하나", "One"))
        let handle = try FileHandle(forWritingTo: bench.file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("nonsense\n{\"id\":\"half".utf8))
        try handle.close()
        try Data("old text".utf8).write(to: bench.folder.appendingPathComponent("history.new"))
        store.record(bench.entry("둘", "Two"))
        #expect(store.entries().map(\.items[0].translation) == ["Two", "One"])
        _ = bench.store()
        #expect(bench.names == ["history.jsonl"])
    }

    @Test("56: it doesn't grow without end")
    func size() throws {
        let bench = Bench(), store = bench.store(maxBytes: 20_000)
        for number in 0..<200 {
            bench.pass(days: 0.001)
            store.record(bench.entry("하나 \(number)", String(repeating: "word ", count: 30)))
        }
        #expect(try #require(bench.text).utf8.count <= 20_000)
        let left = store.entries()
        #expect(left.count > 40 && left.first?.items[0].original == "하나 199")
    }

    @Test("57: only finished translations are kept, never of an app the user left out")
    func contents() throws {
        var snapshot = JobSnapshot(generation: 1, target: .english)
        let shot = picture()
        snapshot.images = [
            CapturedImage(
                source: shot.source, placement: shot.placement,
                windows: [AppArea(frame: CGRect(x: 0, y: 0, width: 800, height: 150), app: "bank"), AppArea(frame: CGRect(x: 0, y: 150, width: 800, height: 700), app: "notes")])
        ]
        snapshot.blocks = [
            BlockState(block: block(0, "잔액"), status: .translated("Balance", .apple)),
            BlockState(block: block(2, "저장"), status: .translated("Save", .hyMT3)),
            BlockState(block: block(3, "42"), status: .original), BlockState(block: block(4, "취소"), status: .failed(.engineFailed)),
            BlockState(block: block(5, "닫기"), status: .partial("Clo", .hyMT3)),
        ]
        func originals(_ rules: [AppRule]) -> [String]? { HistoryEntry(snapshot, date: Date(), rules: rules)?.items.map(\.original) }
        #expect(originals([]) == ["잔액", "저장"])
        #expect(originals([AppRule(app: "bank", isNeverTranslated: true)]) == ["저장"])
        #expect(originals([AppRule(app: "bank", isKeptOutOfHistory: true)]) == ["저장"])
        #expect(originals([AppRule(app: "bank", isKeptOutOfHistory: true), AppRule(app: "notes", isKeptOutOfHistory: true)]) == nil)
        // The app itself isn't written down.
        let entry = try #require(HistoryEntry(snapshot, date: Date(), rules: []))
        #expect(!String(decoding: try JSONEncoder().encode(entry), as: UTF8.self).contains("notes"))
    }

    @Test("53: once it is switched off, nothing arrives any more, not even what was being written")
    func switchedOffMeanwhile() async {
        for _ in 0..<30 {
            let bench = Bench(), store = bench.store()
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<4 { group.addTask { for _ in 0..<40 { store.record(bench.entry()) } } }
                group.addTask {
                    try? await Task.sleep(for: .milliseconds(1))
                    store.policy.isOn = false
                    let size = bench.text?.utf8.count
                    try? await Task.sleep(for: .milliseconds(5))
                    #expect(bench.text?.utf8.count == size)
                }
            }
        }
    }

    @Test("54: a link in place of the folder is not followed either")
    func linkedFolder() throws {
        let bench = Bench(), store = bench.store(), files = FileManager.default
        let other = bench.folder.deletingLastPathComponent().appendingPathComponent("Shared")
        try files.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: other.appendingPathComponent("history.jsonl"))
        try files.createSymbolicLink(at: bench.folder, withDestinationURL: other)
        #expect(store.record(bench.entry()))
        #expect(try files.contentsOfDirectory(atPath: other.path) == ["history.jsonl"])
        #expect(files.contents(atPath: other.appendingPathComponent("history.jsonl").path) == Data("mine".utf8))
        #expect(try files.attributesOfItem(atPath: bench.folder.path)[.type] as? FileAttributeType == .typeDirectory)
        #expect(store.entries().count == 1)
    }

    @Test("54: rights that something else opened up are closed again")
    func openedUp() throws {
        let bench = Bench(), store = bench.store(), files = FileManager.default
        store.record(bench.entry())
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bench.folder.path)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: bench.file.path)
        store.record(bench.entry("둘", "Two"))
        func mode(_ url: URL) throws -> Int { try #require(try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber).intValue & 0o777 }
        #expect(try mode(bench.file) == 0o600)
        #expect(try mode(bench.folder) == 0o700)
    }

    @Test("55: a damaged line and an entry that was replaced don't outlive the others")
    func leftovers() throws {
        let bench = Bench(), store = bench.store(), id = UUID()
        store.record(bench.entry("비밀", "Secret", id: id))
        store.record(bench.entry("하나", "One", id: id))
        let handle = try FileHandle(forWritingTo: bench.file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"id":"half of a password"#.utf8))
        try handle.close()
        store.expire()
        #expect(bench.text?.contains("Secret") == false && bench.text?.contains("password") == false)
        #expect(store.entries().map(\.items[0].translation) == ["One"])
        // Nothing to do: the file isn't written again and again.
        let before = try FileManager.default.attributesOfItem(atPath: bench.file.path)[.systemFileNumber] as? NSNumber
        store.expire()
        #expect(try FileManager.default.attributesOfItem(atPath: bench.file.path)[.systemFileNumber] as? NSNumber == before)
    }

    @Test("56: a crash after any byte costs at most the line that was being written")
    func cutAnywhere() throws {
        let bench = Bench(), store = bench.store()
        for text in ["하나", "둘\n\u{2028}\"", "셋"] { store.record(bench.entry(text, "t")) }
        let whole = try #require(FileManager.default.contents(atPath: bench.file.path))
        for cut in 1...whole.count {
            try whole.prefix(cut).write(to: bench.file)
            let left = store.entries().count, lines = whole.prefix(cut).count { $0 == 0x0A }
            // The last one is whole when only its line break is missing.
            #expect(left == lines || left == lines + 1)
            #expect(store.record(bench.entry("넷", "four")) && store.entries().count == left + 1)
            #expect(store.expire() && store.entries().count == left + 1)
        }
    }

    @Test("56: a file that can't be read right now is not taken for an empty one")
    func unreadable() throws {
        let bench = Bench(), store = bench.store()
        // Reading a folder fails, for any user.
        try FileManager.default.createDirectory(at: bench.file, withIntermediateDirectories: true)
        #expect(!store.expire())
        #expect(!store.delete([UUID()]))
        #expect(bench.names == ["history.jsonl"])
        #expect(store.deleteAll() && !FileManager.default.fileExists(atPath: bench.folder.path))
    }

    @Test("57: a block that reaches into an app that is left out isn't kept, wherever its middle is")
    func straddling() throws {
        var snapshot = JobSnapshot(generation: 1, target: .english)
        let shot = picture()
        snapshot.images = [
            CapturedImage(
                source: shot.source, placement: shot.placement,
                windows: [AppArea(frame: CGRect(x: 0, y: 0, width: 800, height: 100), app: "bank"), AppArea(frame: CGRect(x: 0, y: 100, width: 800, height: 700), app: "notes")])
        ]
        let lines = [(80.0, "잔액 1,234원"), (110.0, "메모"), (140.0, "메모 둘")].map { TextLine(text: $0.1, box: CGRect(x: 10, y: $0.0, width: 300, height: 18)) }
        let block = TextBlock(id: 1, lines: lines, text: "잔액 1,234원 메모 메모 둘", box: CGRect(x: 10, y: 80, width: 300, height: 78))
        snapshot.blocks = [BlockState(block: block, status: .translated("Balance", .apple))]
        #expect(HistoryEntry(snapshot, date: Date(), rules: []) != nil)
        #expect(HistoryEntry(snapshot, date: Date(), rules: [AppRule(app: "bank", isKeptOutOfHistory: true)]) == nil)
        // Two windows side by side, and one line read across both.
        snapshot.images = [
            CapturedImage(
                source: shot.source, placement: shot.placement,
                windows: [AppArea(frame: CGRect(x: 0, y: 0, width: 100, height: 800), app: "bank"), AppArea(frame: CGRect(x: 100, y: 0, width: 700, height: 800), app: "notes")])
        ]
        #expect(HistoryEntry(snapshot, date: Date(), rules: [AppRule(app: "bank", isKeptOutOfHistory: true)]) == nil)
    }

    @Test("57: search works as in the side panel")
    func search() {
        let bench = Bench()
        let all = [bench.entry("설정을 엽니다", "Open the Settings"), bench.entry("ｶﾌｪ", "Café")]
        #expect(all.matching("settings OPEN").count == 1)
        #expect(all.matching("カフェ").count == 1)
        #expect(all.matching(" ").count == 2)
        #expect(all.matching("open cafe").isEmpty)
    }

    @Test("settings and rules keep the choices")
    func settings() throws {
        var settings = AppSettings()
        settings.history = HistoryPolicy(isOn: true, days: 30)
        settings.appRules = [AppRule(app: "bank", isKeptOutOfHistory: true)]
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)) == settings)
        // Nobody chose these, so the careful ones count.
        let odd = Data(#"{"history":{"isOn":"yes","days":-3}}"#.utf8)
        #expect(try JSONDecoder().decode(AppSettings.self, from: odd).history == HistoryPolicy())
        #expect(!AppRule(app: "bank", isKeptOutOfHistory: true).isEmpty)
    }
}
