import AppKit
import EngineCloud
import Foundation
import OverglossTestSupport
import SwiftUI
import Testing

@testable import OverglossApp
@testable import OverglossCore
@testable import OverglossMac

/// Not a key of anybody. Put together here, so that no scanner takes it for one.
private let testKey = "sk-" + "ant-" + "test-" + String(repeating: "x", count: 24)

private final class MemoryStore: CloudKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var key: CloudKey?
    let isBroken: Bool

    init(_ key: CloudKey? = nil, isBroken: Bool = false) {
        self.key = key
        self.isBroken = isBroken
    }

    func read() throws -> CloudKey? { lock.withLock { key } }
    func hasKey() -> Bool { lock.withLock { key != nil } }
    func save(_ key: CloudKey) throws {
        if isBroken { throw OverglossError.cloud(.keyNotSaved) }
        lock.withLock { self.key = key }
    }
    func remove() throws { lock.withLock { key = nil } }
}

/// Answers like the documented service, from a list of translations. Nothing goes over a network.
private final class CannedClaude: CloudTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [Data] = []
    private let status: Int
    private let answers: [String: String]

    init(status: Int = 200, answers: [String: String] = [:]) {
        self.status = status
        self.answers = answers
    }

    var sent: [String] { lock.withLock { bodies }.map { String(decoding: $0, as: UTF8.self) } }

    func send(_ body: Data, key: CloudKey, mayLeave: @escaping @Sendable () -> Bool) -> AsyncThrowingStream<CloudAnswer, any Error> {
        guard mayLeave() else { return AsyncThrowingStream { $0.finish(throwing: OverglossError.cloud(.withdrawn(wasSent: false))) } }
        lock.withLock { bodies.append(body) }
        let data = Data((status == 200 ? answer(body) : #"{"type":"error","error":{"type":"error","message":"no"}}"#).utf8)
        return AsyncThrowingStream { output in
            output.yield(.started(CloudStatus(code: status)))
            output.yield(.data(data))
            output.finish()
        }
    }

    private func answer(_ body: Data) -> String {
        struct Message: Decodable { let content: String }
        struct Body: Decodable { let messages: [Message] }
        struct Block: Codable { let id: Int, text: String }
        struct Content: Decodable { let blocks: [Block] }
        guard let content = try? JSONDecoder().decode(Body.self, from: body).messages.first?.content,
            let blocks = try? JSONDecoder().decode(Content.self, from: Data(content.utf8)).blocks,
            let text = try? JSONEncoder().encode(["blocks": blocks.map { Block(id: $0.id, text: answers[$0.text] ?? "Translated \($0.id)") }]),
            let quoted = try? JSONEncoder().encode(String(decoding: text, as: UTF8.self))
        else { return "" }
        return [
            #"{"type":"message_start","message":{"usage":{"input_tokens":412,"output_tokens":1}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":\#(String(decoding: quoted, as: UTF8.self))}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":96}}"#, #"{"type":"message_stop"}"#,
        ].map { "data: \($0)\n\n" }.joined()
    }
}

extension WindowTests {
    @Suite("The cloud engine in the app", .serialized, .timeLimit(.minutes(5)))
    @MainActor
    struct CloudViewTests {
        private static let answers = [
            "변경한 내용을 저장할까요?": "Do you want to save the changes?",
            "저장하지 않으면 마지막으로 저장한 뒤에 바꾼 내용이 모두 사라집니다.":
                "If you don’t save, everything you changed since the last save will be lost.",
            "저장 안 함": "Don’t Save", "취소": "Cancel", "저장": "Save",
        ]

        private func makeModel(
            _ transport: CannedClaude, store: MemoryStore = MemoryStore(), isOn: Bool = false, engine: FakeEngine = FakeEngine()
        ) async throws -> AppModel {
            let name = "app.overgloss.tests.cloud"
            let defaults = try #require(UserDefaults(suiteName: name))
            defaults.removePersistentDomain(forName: name)
            let model = AppModel(
                store: SettingsStore(defaults: defaults), engine: engine,
                cloud: CloudAccount(store: store, transport: transport, log: NoLog()), checkPermission: { true })
            model.settings.target = .english
            model.settings.reads = [.korean]
            if isOn {
                try store.save(CloudKey(pasted: testKey))
                model.turnOnCloud(.opus)
            }
            await model.refresh()
            return model
        }

        /// The Korean dialog, in windows of these apps.
        private func sample(_ apps: [String?] = ["com.apple.TextEdit"], isDark: Bool = false) throws -> CapturedImage {
            let image = try #require(SampleImage.make(SampleText.all[0], dark: isDark))
            return CapturedImage(
                source: image.source, placement: image.placement,
                windows: apps.map { AppArea(frame: CGRect(origin: .zero, size: image.size), app: $0) })
        }

        private func run(_ model: AppModel, _ image: CapturedImage, on router: EngineRouter? = nil) async throws -> JobSnapshot {
            let coordinator = AppModel.makeCoordinator(router: router ?? model.captureRouter, recognizer: VisionTextRecognizer(), log: NoLog())
            var last: JobSnapshot?
            for await next in await coordinator.start(preferences: model.settings.preferences, capture: { [image] }) { last = next }
            return try #require(last)
        }

        private func keep(_ view: some View, _ name: String, _ isDark: Bool, size: CGSize? = nil) throws {
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: size ?? host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
            let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            print("SIZE \(name) \(Int(host.bounds.width))x\(Int(host.bounds.height))")
            guard let folder = ProcessInfo.processInfo.environment["OVERGLOSS_PICTURES"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try picture.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }

        // MARK: - The key

        @Test("85: the key is in the login keychain under its own name, not synced, and gone when removed")
        func keychain() throws {
            let name = "app.overgloss.tests.\(UUID().uuidString)"
            let store = KeychainStore(service: name)
            defer { try? store.remove() }
            #expect(!store.hasKey())
            #expect(try store.read() == nil)
            // Nothing to remove is fine.
            try store.remove()
            try store.save(CloudKey(pasted: testKey))
            #expect(store.hasKey())
            #expect(try store.read()?.use { $0 } == testKey)
            // Saving again replaces it.
            let other = testKey + "yy"
            try store.save(CloudKey(pasted: other))
            #expect(try store.read()?.use { $0 } == other)
            #expect(try security(name) == 0, "the tool of macOS sees it in the login keychain, which isn't synced")
            try store.remove()
            #expect(!store.hasKey())
            #expect(try security(name) != 0)
        }

        /// Asks for the item's attributes only, and doesn't print them.
        private func security(_ name: String) throws -> Int32 {
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            tool.arguments = ["find-generic-password", "-s", name]
            tool.standardOutput = FileHandle.nullDevice
            tool.standardError = FileHandle.nullDevice
            try tool.run()
            tool.waitUntilExit()
            return tool.terminationStatus
        }

        @Test("86: only a key that works is stored, and removing it turns the engine off")
        func turnOnAndOff() async throws {
            let store = MemoryStore(), claude = CannedClaude(answers: [ClaudeEngine.testSentence: "닫기 전에 변경 사항을 저장하세요."])
            let model = try await makeModel(claude, store: store)
            #expect(!model.captureRouter.hasCloudEngine && !model.settings.usesCloud)

            // Not a Claude key: nothing is sent, nothing is stored.
            #expect(await !model.cloud.tryKey("hello", model: .opus, target: .korean))
            #expect(claude.sent.isEmpty && !store.hasKey())

            #expect(await model.cloud.tryKey(testKey, model: .opus, target: .korean))
            #expect(model.cloud.check == .works("닫기 전에 변경 사항을 저장하세요."))
            #expect(store.hasKey() && claude.sent.count == 1 && claude.sent[0].contains(ClaudeEngine.testSentence))
            // A key alone turns nothing on.
            #expect(!model.settings.usesCloud)
            model.turnOnCloud(.opus)
            #expect(model.settings.usesCloud && model.captureRouter.hasCloudEngine)

            await model.turnOffCloud()
            #expect(!store.hasKey() && !model.settings.usesCloud && model.settings.engine == .automatic)
            #expect(!model.captureRouter.hasCloudEngine)

            // Refused by the service, and refused by the keychain.
            let refused = try await makeModel(CannedClaude(status: 401), store: store)
            #expect(await !refused.cloud.tryKey(testKey, model: .opus, target: .korean))
            #expect(!store.hasKey() && refused.cloud.check == .failed(CloudProblem.keyRejected.userMessage))
            let locked = try await makeModel(claude, store: MemoryStore(isBroken: true))
            #expect(await !locked.cloud.tryKey(testKey, model: .opus, target: .korean))
            #expect(locked.cloud.check == .failed(CloudProblem.keyNotSaved.userMessage))
        }

        @Test("86: a key deleted in Keychain Access turns the engine off too")
        func deletedElsewhere() async throws {
            let store = MemoryStore(), model = try await makeModel(CannedClaude(), store: store, isOn: true)
            #expect(model.settings.usesCloud)
            try store.remove()
            await model.refresh()
            #expect(!model.settings.cloud.isOn && !model.settings.usesCloud)
        }

        // MARK: - What is sent

        @Test("87: a capture goes to Claude, live mode's router never does")
        func routers() async throws {
            let claude = CannedClaude(answers: Self.answers), model = try await makeModel(claude, isOn: true)
            let live = try await run(model, sample(), on: model.router)
            #expect(live.cloudProvider == nil && claude.sent.isEmpty)

            let snapshot = try await run(model, sample())
            #expect(snapshot.phase == .complete && snapshot.problem == nil && snapshot.cloudProvider == "Anthropic")
            #expect(claude.sent.count == 1)
            // The count arrives on the main actor a moment later.
            for _ in 0..<40 where model.settings.cloud.usage.total().requests == 0 { try await Task.sleep(for: .milliseconds(50)) }
            #expect(model.settings.cloud.usage.total().requests == 1 && model.settings.cloud.usage.total().inputTokens == 412)
        }

        @Test("94: while captures go to Claude, a live area is translated on the Mac, and nothing about it is sent")
        func liveArea() async throws {
            let claude = CannedClaude(answers: Self.answers), here = FakeEngine()
            let model = try await makeModel(claude, isOn: true, engine: here)
            let session = model.makeLiveSession(), image = try sample()
            // Even if somebody handed it the router of a capture.
            await session.use(model.captureRouter)
            let (frames, input) = AsyncThrowingStream.makeStream(of: LiveFrame.self)
            let running = Task { try await session.run(frames) }
            input.yield(try frame(image))
            for await snapshot in session.snapshots where snapshot.blocks.contains(where: { $0.translation != nil }) { break }
            input.finish()
            try await running.value
            #expect(claude.sent.isEmpty)
            #expect(await !here.jobs.isEmpty)
            // A capture of the same picture does go out: the answers from live mode are in the cache under another engine.
            await model.coordinator.use(model.captureRouter)
            var last: JobSnapshot?
            for await next in await model.coordinator.start(preferences: model.settings.preferences, capture: { [image] }) { last = next }
            #expect(last?.cloudProvider == "Anthropic")
            #expect(claude.sent.count == 1)
        }

        private func frame(_ image: CapturedImage) throws -> LiveFrame {
            let picture = try #require(image.source as? CGImagePixels).image, width = picture.width, height = picture.height
            let context = try #require(
                CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            let start = try #require(context.data)
            let plane = LumaPlane(
                bgra: UnsafeRawBufferPointer(start: start, count: width * 4 * height), width: width, height: height, bytesPerRow: width * 4)
            let luma = try #require(plane)
            return LiveFrame(luma: luma) { image }
        }

        @Test("118: a setting holds the moment it is changed, also for an engine from before")
        func atOnce() async throws {
            let claude = CannedClaude(answers: Self.answers), store = MemoryStore(), model = try await makeModel(claude, store: store, isOn: true)
            let old = model.captureRouter, image = try sample(), changes: [@MainActor (AppModel) -> Void] = [
                { $0.settings.toggleCloud() }, { $0.settings.cloud.neverSend.append("com.apple.TextEdit") }, { $0.settings.cloud.model = .haiku },
                { $0.settings.turnOffCloud() },
            ]
            for change in changes {
                model.turnOnCloud(.opus)
                model.settings.cloud.neverSend = []
                // As a capture that started before the change.
                let preferences = model.settings.preferences
                change(model)
                let coordinator = AppModel.makeCoordinator(router: old, recognizer: VisionTextRecognizer(), log: NoLog())
                var last: JobSnapshot?
                for await next in await coordinator.start(preferences: preferences, capture: { [image] }) { last = next }
                #expect(last?.problem == .cloud(.withdrawn(wasSent: false)) && last?.cloudProvider == nil)
            }
            #expect(claude.sent.isEmpty)
            // Deleted in Keychain Access: the key in memory isn't used either.
            model.turnOnCloud(.opus)
            _ = try await run(model, image)
            #expect(claude.sent.count == 1)
            try store.remove()
            #expect(try await run(model, sample(["com.apple.Notes"], isDark: true)).problem == .cloud(.keyMissing))
            #expect(claude.sent.count == 1)
        }

        @Test("114: with the cloud on, the Mac's own engines keep their order")
        func macOrder() async throws {
            let model = try await makeModel(CannedClaude())
            model.settings.engine = .preferAI
            model.turnOnCloud(.haiku)
            #expect(model.settings.usesCloud && model.needsAI)
            #expect(await model.router.route(from: .korean, to: .english) != .engine(.apple))
            await model.turnOffCloud()
            #expect(model.settings.engine == .preferAI)
        }

        @Test("87: Messages, a password manager or an unknown window keep it on the Mac", arguments: [
            ["com.apple.TextEdit", "com.apple.MobileSMS"], ["com.1password.1password"], [nil], [], ["com.apple.notificationcenterui", "com.apple.TextEdit"],
        ] as [[String?]])
        func stays(apps: [String?]) async throws {
            let claude = CannedClaude(), model = try await makeModel(claude, isOn: true)
            let snapshot = try await run(model, sample(apps))
            #expect(claude.sent.isEmpty && snapshot.cloudProvider == nil && snapshot.cloudSkip != nil)
            #expect(snapshot.phase == .complete)
        }

        @Test("88: windows of macOS itself don't keep a capture on the Mac, windows of unknown apps do")
        func systemWindows() {
            func window(_ layer: Int32, _ frame: CGRect, _ owner: String, _ pid: Int32) -> [String: Any] {
                [
                    kCGWindowNumber as String: NSNumber(value: 1), kCGWindowOwnerName as String: owner, kCGWindowOwnerPID as String: pid,
                    kCGWindowLayer as String: Int(layer), kCGWindowBounds as String: frame.dictionaryRepresentation as NSDictionary,
                ]
            }
            let display = CGRect(x: 0, y: 0, width: 800, height: 600)
            let status = CGWindowLevelForKey(.statusWindow), menu = CGWindowLevelForKey(.mainMenuWindow)
            let all = ScreenWindowList.parse(
                [
                    window(menu, CGRect(x: 0, y: 0, width: 800, height: 30), "Window Server", 1), window(status, CGRect(x: 700, y: 0, width: 30, height: 30), "Something", 2),
                    window(status, CGRect(x: 600, y: 30, width: 200, height: 300), "Something", 2), window(0, CGRect(x: 0, y: 0, width: 300, height: 40), "Something", 2),
                ], displays: [display], mainHeight: 600, ourselves: 9, app: { _ in nil })
            #expect(all.map(\.isSystem) == [true, true, false, false])
            let areas = ScreenWindowList.areas(all, on: DisplayGeometry(id: 1, frame: display, scale: 2))
            #expect(areas.map(\.isSystem) == [true, true, false, false])
        }

        @Test("119: sheets over a whole display and widgets on the desktop are kept for the guard, and for nothing else")
        func otherWindows() {
            func window(_ id: Int, _ layer: Int, _ frame: CGRect, _ pid: Int, owner: String = "Something", alpha: Double = 1) -> [String: Any] {
                [
                    kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerName as String: owner, kCGWindowOwnerPID as String: NSNumber(value: pid),
                    kCGWindowLayer as String: NSNumber(value: layer), kCGWindowAlpha as String: NSNumber(value: alpha),
                    kCGWindowBounds as String: frame.dictionaryRepresentation as NSDictionary,
                ]
            }
            let whole = CGRect(x: 0, y: 0, width: 800, height: 600), small = CGRect(x: 20, y: 40, width: 160, height: 160)
            let list = [
                window(1, 25, whole, 2), window(2, 25, whole, 2, alpha: 0), window(3, 25, whole, 3, owner: "Window Server"), window(4, 25, small, 2),
                window(5, 0, CGRect(x: 400, y: 0, width: 400, height: 600), 4), window(6, -100, small, 2), window(7, -100, CGRect(x: 500, y: 100, width: 160, height: 160), 2),
                window(8, -100, whole, 5), window(9, 25, whole, 9),
            ]
            let names = [Int32(2): CloudGuard.notifications, 4: "com.apple.Notes", 5: "com.apple.finder"]
            func read(_ parse: ([[String: Any]], [CGRect], CGFloat, Int32, (Int32) -> String?) -> [ScreenWindow]) -> [UInt32] {
                parse(list, [whole], 600, 9, { names[$0] }).map(\.id)
            }
            #expect(read { ScreenWindowList.others($0, displays: $1, mainHeight: $2, ourselves: $3, app: $4) } == [1, 6])
            #expect(read { ScreenWindowList.parse($0, displays: $1, mainHeight: $2, ourselves: $3, app: $4) } == [4, 5])

            // A notification that came while the picture was taken, and a window that moved.
            let notes = ScreenWindow(id: 5, frame: small, app: "com.apple.Notes"), moved = ScreenWindow(id: 5, frame: whole, app: "com.apple.Notes")
            let banner = ScreenWindow(id: 8, frame: small, app: CloudGuard.notifications)
            let seen = ScreenWindowList.Moment(windows: [notes], others: []).until(ScreenWindowList.Moment(windows: [banner, moved], others: []))
            #expect(seen.windows == [notes] && seen.others == [banner, moved])
            #expect(ScreenWindowList.Moment(windows: [notes], others: []).until(ScreenWindowList.Moment(windows: [notes], others: [])).others.isEmpty)
        }

        @Test("88: what the windows of this machine look like to the guard, also with a notification on the screen")
        func realWindows() async throws {
            // Whose they are, where and how high. Never a title.
            func show(_ when: String) {
                let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                for window in info {
                    let pid = window[kCGWindowOwnerPID as String] as? Int32 ?? 0, app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
                    let place = (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
                    print("WINDOW \(when) \(app) layer \(window[kCGWindowLayer as String] as? Int ?? 0) alpha \(window[kCGWindowAlpha as String] as? Double ?? 1) \(place)")
                }
                let moment = ScreenWindowList.moment()
                print("WINDOWS \(when) \(moment.windows.count), of macOS \(moment.windows.count(where: \.isSystem)), others \(moment.others.map { $0.app ?? "?" })")
            }
            show("quiet")
            let script = Process()
            script.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            script.arguments = ["-e", "display notification \"Test text\" with title \"Overgloss test\""]
            try script.run()
            for step in 1...4 {
                try await Task.sleep(for: .seconds(1))
                show("notification+\(step)s")
            }
            if script.isRunning { script.terminate() }
        }

        // MARK: - Pictures

        @Test("89: the badge says who got the text, and a failure offers this Mac", arguments: [false, true])
        func toolbar(isDark: Bool) async throws {
            let look = isDark ? "dark" : "light"
            func show(_ snapshot: JobSnapshot, _ name: String) throws -> ToolbarModel {
                let toolbar = ToolbarModel()
                toolbar.sourceChoices = [.korean]
                toolbar.targetChoices = [.english, .korean]
                toolbar.show(snapshot)
                try keep(ToolbarView(model: toolbar, perform: { _ in }), "window-cloud-toolbar-\(name)-\(look)", isDark)
                return toolbar
            }
            let model = try await makeModel(CannedClaude(answers: Self.answers), isOn: true)
            let done = try show(try await run(model, sample()), "done")
            #expect(done.detail == "Claude · Sent to Anthropic" && done.cloudProvider == "Anthropic")
            #expect(done.spokenResult.contains("Sent to Anthropic"))

            let stayed = try show(try await run(model, sample(["com.apple.MobileSMS"])), "stayed")
            #expect(stayed.cloudProvider == nil && stayed.stayedHere?.contains("nothing was sent") == true)
            #expect(stayed.detail.hasSuffix("On-device"))
            let noticed = try show(try await run(model, sample([CloudGuard.notifications, "com.apple.TextEdit"])), "notification")
            #expect(noticed.cloudProvider == nil && noticed.stayedHere?.hasPrefix("A notification or a widget") == true)

            for (name, status) in [("offline", 0), ("key", 401), ("retention", 400), ("limit", 429)] {
                let problem: CloudProblem =
                    switch name {
                    case "offline": .offline
                    case "key": .keyRejected
                    case "retention": .notAccepted(.opus)
                    default: .rateLimited(seconds: 40)
                    }
                var snapshot = JobSnapshot(generation: 1, target: .english)
                snapshot.phase = .failed(.cloud(problem))
                if status != 0 { snapshot.cloudProvider = "Anthropic" }
                _ = try show(snapshot, name)
            }

            // On the page, with the badge above it.
            let canvas = TranslationCanvas(image: try sample(isDark: isDark), index: 0)
            canvas.show(try await run(model, sample(isDark: isDark)))
            #expect(canvas.accessibilityChildren()?.count == 5)
        }

        @Test("89: consent and settings", arguments: [false, true])
        func pages(isDark: Bool) async throws {
            let look = isDark ? "dark" : "light"
            let model = try await makeModel(CannedClaude())
            try keep(CloudSetupView(model: model), "window-cloud-consent-\(look)", isDark)
            model.settings.cloud.model = .haiku
            model.cloud.check = .failed(CloudProblem.keyRejected.userMessage)
            try keep(Form { CloudOffer(model: model, isSettingUp: .constant(false)) }.formStyle(.grouped), "window-cloud-offer-\(look)", isDark, size: CGSize(width: 640, height: 200))

            let on = try await makeModel(CannedClaude(), isOn: true)
            on.settings.cloud.neverSend.append("com.apple.mail")
            on.settings.cloud.usage.add(CloudUsage.Count(requests: 48, characters: 61_240, inputTokens: 41_300, outputTokens: 33_800), model: .opus)
            try keep(SettingsView(model: on, page: .engines, openSetup: {}), "window-cloud-engines-\(look)", isDark)
            try keep(Form { CloudSections(model: on) }.formStyle(.grouped), "window-cloud-settings-\(look)", isDark, size: CGSize(width: 640, height: 560))
            try keep(SettingsView(model: on, page: .privacy, openSetup: {}), "window-cloud-privacy-\(look)", isDark)
        }

        @Test("89: the menu bar icon has a small cloud", arguments: [false, true])
        func menuBarIcon(isDark: Bool) throws {
            let plain = try #require(NSImage(systemSymbolName: "character.bubble", accessibilityDescription: nil))
            let badge = CloudBadge.menuBarIcon(plain)
            #expect(badge.isTemplate && badge.size.width <= 28 && badge.size.height <= 22)
            let row = HStack(spacing: 24) {
                Image(nsImage: plain).renderingMode(.template)
                Image(nsImage: badge).renderingMode(.template)
            }
            try keep(row.padding(12).scaleEffect(3).frame(width: 300, height: 120), "window-cloud-menubar-\(isDark ? "dark" : "light")", isDark)
        }
    }
}
