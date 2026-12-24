import Foundation
import OverglossCore
import OverglossTestSupport
import Testing

@testable import Egress
@testable import EngineLlama

@Suite("Privacy of translating")
struct PrivacyTests {
    @Test("20: translating makes no request, also when the model is missing")
    func noRequests() async throws {
        let requests = Requests()
        let downloader = Downloader(folder: FileManager.default.temporaryDirectory) { requests.add($0) }
        let box = CGRect(x: 0, y: 0, width: 260, height: 20)
        let line = TextLine(text: "파일을 저장할 수 없습니다", box: box)
        let picture = CapturedImage(
            source: FakePixels(width: 800, height: 600),
            placement: ImagePlacement(display: DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 1)))
        for hasModel in [true, false] {
            let bench = TestBench(hasModel: hasModel)
            let coordinator = TranslationCoordinator(
                recognizer: FakeRecognizer(lines: [line]), grouper: BlockGrouper(),
                resolver: LanguageResolver(detector: FakeDetector()),
                router: EngineRouter(order: [FakeEngine(support: .unsupported), bench.engine]))
            var last: JobSnapshot?
            for await next in await coordinator.start(preferences: LanguagePreferences(target: tag("ja")), capture: { [picture] }) { last = next }
            #expect(last?.phase.isFinished == true)
            #expect(hasModel || last?.problem?.suggestedAction == .downloadModel)
        }
        #expect(requests.count == 0)
        withExtendedLifetime(downloader) {}
    }

    @Test("20: nothing that sees text can even reach the network code")
    func imports() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for module in ["OverglossCore", "OverglossMac", "EngineApple", "EngineCloud", "EngineLlama", "HelperCore", "LlamaNative", "LlamaRuntime", "Helper", "OCRTesseract", "TesseractRuntime", "TesseractNative"] {
            let folder = root.appendingPathComponent("Sources/\(module)")
            let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
            #expect(files.contains { ["swift", "cpp"].contains($0.pathExtension) })
            for file in files where file.pathExtension == "swift" {
                #expect(try !String(contentsOf: file, encoding: .utf8).contains("import Egress"), "\(file.lastPathComponent)")
            }
        }
    }

    @Test("20: in the app itself, only the files that manage downloads and the bridge to the cloud engine use the network code")
    func onlyModels() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OverglossApp")
        let users = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter {
            try $0.pathExtension == "swift" && String(contentsOf: $0, encoding: .utf8).contains("import Egress")
        }
        #expect(users.map(\.lastPathComponent).sorted() == ["CloudAccess.swift", "LocalAI.swift", "ReadingLibrary.swift"])
        for user in users {
            let code = try String(contentsOf: user, encoding: .utf8)
            for word in ["JobSnapshot", "TranslationSegment", "TextBlock", "CapturedImage", "GrayImage", "TextLine"] {
                #expect(!code.contains(word), "\(user.lastPathComponent)")
            }
        }
    }

    private final class Requests: @unchecked Sendable {
        private let lock = NSLock()
        private var number = 0
        var count: Int { lock.withLock { number } }
        func add(_ record: EgressRecord) { lock.withLock { number += 1 } }
    }
}
