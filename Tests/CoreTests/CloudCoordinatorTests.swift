import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import OverglossCore
import OverglossTestSupport
import Testing

@Suite("A capture and the cloud", .timeLimit(.minutes(1)))
struct CloudCoordinatorTests {
    private let korean = [line("파일을 저장할 수 없습니다", y: 0, width: 260), line("다시 시도", y: 100, width: 90)]
    private let apple = FakeEngine()

    private func cloud(_ behaviour: @escaping FakeEngine.Behaviour = FakeEngine.echo) -> FakeEngine {
        FakeEngine(id: .claude, privacy: .cloud(provider: "Anthropic"), needsSourceLanguage: false, behaviour: behaviour)
    }

    private func coordinator(_ cloud: FakeEngine, isSelected: Bool = true, log: any DiagnosticLogging = NoLog()) -> TranslationCoordinator {
        TranslationCoordinator(
            recognizer: FakeRecognizer(lines: korean), grouper: BlockGrouper(), resolver: LanguageResolver(detector: FakeDetector()),
            router: EngineRouter(order: [cloud, apple], selectedCloudEngine: isSelected ? .claude : nil), log: log)
    }

    private func shot(_ apps: [String?]) -> CapturedImage {
        CapturedImage(
            source: FakePixels(width: 800, height: 600), placement: ImagePlacement(display: retina),
            windows: apps.map { AppArea(frame: CGRect(x: 0, y: 0, width: 400, height: 400), app: $0) })
    }

    private let toEnglish = LanguagePreferences(target: .english)

    private func finish(_ stream: AsyncStream<JobSnapshot>) async -> JobSnapshot? {
        var last: JobSnapshot?
        for await snapshot in stream { last = snapshot }
        return last
    }

    @Test("68: a selected cloud engine gets the text, and the job says to whom it went")
    func sent() async {
        let cloud = cloud(), coordinator = coordinator(cloud)
        let last = await finish(await coordinator.start(preferences: toEnglish) { [shot(["com.apple.Notes"])] })
        #expect(last?.phase == .complete && last?.engines == [.claude])
        #expect(last?.cloudProvider == "Anthropic" && last?.cloudSkip == nil)
        #expect(await apple.jobs.isEmpty)
        // With the job goes whose windows it comes from, so that the engine can look at the rules again.
        #expect(await cloud.jobs.map(\.seen) == [ScreenApps([shot(["com.apple.Notes"])])])
    }

    @Test("68: without being selected it gets nothing, and the job says that nothing left the Mac")
    func notSelected() async {
        let cloud = cloud()
        let last = await finish(await coordinator(cloud, isSelected: false).start(preferences: toEnglish) { [shot(["com.apple.Notes"])] })
        #expect(last?.engines == [.apple] && last?.cloudProvider == nil && last?.cloudSkip == nil)
        #expect(await cloud.jobs.isEmpty)
    }

    @Test("64: a capture with Messages in it is translated on the Mac, and says why", arguments: [
        (["com.apple.Notes", "com.apple.MobileSMS"], CloudSkip.app("com.apple.MobileSMS")),
        (["com.1password.1password"], .app("com.1password.1password")),
        ([], .unknownWindows), (["com.apple.Notes", nil], .unknownWindows),
        (["com.apple.notificationcenterui", "com.apple.Notes"], .notification),
    ])
    func stays(apps: [String?], reason: CloudSkip) async {
        let cloud = cloud(), log = RecordingLog(), coordinator = coordinator(cloud, log: log)
        let last = await finish(await coordinator.start(preferences: toEnglish) { [shot(apps)] })
        #expect(last?.phase == .complete && last?.engines == [.apple])
        #expect(last?.cloudSkip == reason && last?.cloudProvider == nil)
        #expect(await cloud.jobs.isEmpty)
        // The log never says which app.
        #expect(log.events.filter { $0 == .problem(code: reason.logCode) }.count == 1)
        #expect(!log.events.contains { $0.line.contains("com.") })
        // Another target doesn't change that.
        let again = await finish(await coordinator.translateAgain(preferences: LanguagePreferences(target: tag("fr"))))
        #expect(again?.engines == [.apple] && again?.cloudSkip == reason)
        #expect(await cloud.jobs.isEmpty)
    }

    @Test("69: a failure stays a failure until the user asks for the Mac's own engine")
    func noFallback() async {
        let cloud = cloud { _, _ in throw OverglossError.cloud(.offline) }
        let coordinator = coordinator(cloud)
        let last = await finish(await coordinator.start(preferences: toEnglish) { [shot(["com.apple.Notes"])] })
        #expect(last?.phase == .failed(.cloud(.offline)) && last?.engines == [])
        #expect(await apple.jobs.isEmpty)
        var here = toEnglish
        here.staysOnMac = true
        let again = await finish(await coordinator.translateAgain(preferences: here))
        #expect(again?.phase == .complete && again?.engines == [.apple] && again?.cloudProvider == nil && again?.cloudSkip == nil)
        #expect(await cloud.jobs.count == 1)
    }

    @Test("68: when nothing went out, the job doesn't say that something was sent", arguments: [
        (CloudProblem.offline, true), (.keyMissing, true), (.keyUnreadable, true), (.tooMuchText(limit: 10_000), true), (.withdrawn(wasSent: false), true), (.withdrawn(wasSent: true), false), (.declined, false), (.timedOut, false),
    ])
    func nothingSent(problem: CloudProblem, isHere: Bool) async {
        let cloud = cloud { _, _ in throw OverglossError.cloud(problem) }
        let last = await finish(await coordinator(cloud).start(preferences: toEnglish) { [shot(["a.b"])] })
        #expect(last?.problem == .cloud(problem) && (last?.cloudProvider == nil) == isHere)
    }

    @Test("69: what was shown from an answer that ended badly goes away again")
    func takenBack() async {
        let cloud = cloud { job, output in
            output.yield(TranslatedBlock(id: job.segments[0].id, text: "The file", isFinal: false))
            throw OverglossError.cloud(.declined)
        }
        var shown = false, last: JobSnapshot?
        for await next in await coordinator(cloud).start(preferences: toEnglish, capture: { [shot(["a.b"])] }) {
            shown = shown || next.blocks.contains { $0.translation == "The file" }
            last = next
        }
        #expect(shown && last?.blocks.allSatisfy { $0.translation == nil } == true)
        #expect(last?.problem == .cloud(.declined))
    }

    @Test("70: every cloud failure has its own short words, a next step and a code, and none names an address")
    func words() {
        let all: [CloudProblem] = [
            .offline, .keyMissing, .keyUnreadable, .keyNotSaved, .keyRejected, .notAllowed, .modelMissing(.opus), .notAccepted(.opus), .notAccepted(.haiku),
            .noCredit, .spendingLimit, .rateLimited(seconds: 20), .rateLimited(seconds: nil), .overloaded, .unavailable, .timedOut,
            .declined, .cutOff, .badAnswer, .tooMuchText(limit: 10_000), .withdrawn(wasSent: false), .withdrawn(wasSent: true),
        ]
        #expect(Set(all.map(\.userMessage)).count == all.count)
        for problem in all {
            let error = OverglossError.cloud(problem)
            #expect(error.userMessage.count < 280 && !error.userMessage.contains("http") && !error.userMessage.contains("—"))
            #expect(error.logCode.hasPrefix("cloud.") && error.suggestedAction != nil)
        }
        #expect(CloudProblem.rateLimited(seconds: 20).userMessage.hasSuffix("Try again in 20 s."))
        #expect(CloudProblem.rateLimited(seconds: 3600).userMessage.hasSuffix("Try again in 60 minutes."))
        #expect(CloudProblem.notAccepted(.opus).userMessage.contains("zero data retention"))
        #expect(CloudProblem.notAccepted(.opus).suggestedAction == .useCheaperCloudModel)
    }
}
