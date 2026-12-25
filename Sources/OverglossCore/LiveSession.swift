import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What live mode shows at one moment. Every block keeps its ID for as long as its text stays the same.
public struct LiveSnapshot: Sendable {
    public internal(set) var blocks: [BlockState] = []
    /// Where the pictures are on the screen, and how large. Nil before the first one was read.
    public internal(set) var placement: ImagePlacement?
    public internal(set) var size = CGSize.zero
    public let target: LanguageTag
    /// Worth telling the user. A block that failed beside others that didn't is not.
    public internal(set) var problem: OverglossError?
    /// Goes up when all the text went because of another window. What comes then has nothing to do with it.
    var scene = 0

    init(target: LanguageTag) { self.target = target }

    /// The languages being translated, the one with the most text first.
    public var sources: [LanguageTag] {
        var weights: [LanguageTag: Int] = [:]
        for state in blocks where state.translation != nil {
            if let language = state.block.source.language { weights[language, default: 0] += state.block.text.count }
        }
        return weights.sorted { ($0.value, $1.key.bcp47) > ($1.value, $0.key.bcp47) }.map(\.key)
    }
}

/// How much work live mode did. Counts only.
public struct LiveWork: Sendable, Equatable {
    /// Frames that looked different from the one before.
    public internal(set) var changedFrames = 0
    /// Times it had to read, and the share of the picture that took, 1 being all of it once.
    public internal(set) var readings = 0
    public internal(set) var areaRead = 0.0
    public internal(set) var reading = Duration.zero
    /// Texts sent to an engine. Ones it had translated before don't count.
    public internal(set) var translations = 0
    /// Our own translations found in the picture, which should never happen.
    public internal(set) var echoes = 0

    public init() {}
}

/// Follows the text in one area of the screen: waits until the picture settles, reads what changed, and
/// translates what is new.
///
/// `run` does everything by the clock. Tests call `receive` and `work` with times of their own.
public actor LiveSession {
    private let recognizer: any TextRecognizing
    private let grouper: BlockGrouper
    private let resolver: LanguageResolver
    private var router: EngineRouter
    private let cache: TranslationCache
    private let log: any DiagnosticLogging
    private let patience: Duration
    private let rules: LiveSettler.Rules
    private var preferences: LanguagePreferences
    private var glossary: GlossaryIndex
    private let words: any WordSplitting

    /// The newest state. Older ones nobody looked at are dropped.
    public nonisolated let snapshots: AsyncStream<LiveSnapshot>
    private let output: AsyncStream<LiveSnapshot>.Continuation
    public private(set) var snapshot: LiveSnapshot
    public private(set) var done = LiveWork()

    private var settler: LiveSettler
    private var changes = ChangeDetector()
    private var text = LiveText()
    private var frame: LiveFrame?
    private var windows: [AppArea] = []
    /// Whose windows the newest frame shows, and when it came.
    private var front: [AppArea]?
    private var arrival = Duration.zero
    /// The windows of the frame before, when they were others. The picture can be a moment older than the list.
    private var former: [AppArea]?
    /// Where windows changed and the letters stayed. They have to stay for a while longer to count as the same text.
    private var watched: [Watch] = []
    private struct Watch {
        let box: CGRect
        let until: Duration
        let isInSight: Bool
    }
    /// Where text of an app that is never translated was read.
    private var withheld: [CGRect] = []
    /// Where the last text was.
    private var place: CGRect?
    /// Lines went without a reading, so the others have to be grouped again.
    private var isUngrouped = false
    private var doubtful: [CGRect] = []
    /// A line we know wasn't there in the last frame.
    private var isTextLost = false
    /// Goes up when everything is forgotten, so that a reading under way knows that it is late.
    private var age = 0
    private var nextID = 0
    private var jobs: [(ids: Set<Int>, task: Task<Void, Never>)] = []
    private var timer: Task<Void, Never>?
    private var isWorking = false
    /// Without frames to follow, somebody else decides when `work` runs.
    private var isRunning = false
    private let start = ContinuousClock.now

    public init(
        recognizer: any TextRecognizing, grouper: BlockGrouper, resolver: LanguageResolver, router: EngineRouter,
        cache: TranslationCache, preferences: LanguagePreferences, words: any WordSplitting = NoWordSplitter(),
        log: any DiagnosticLogging = NoLog(), rules: LiveSettler.Rules = .init(),
        patience: Duration = .seconds(60)
    ) {
        self.recognizer = recognizer
        self.grouper = grouper
        self.resolver = resolver
        self.router = router.onDevice
        self.cache = cache
        self.preferences = Self.withoutCloud(preferences)
        self.words = words
        glossary = GlossaryIndex(preferences.glossary, target: preferences.target, words: words)
        self.log = log
        self.rules = rules
        self.patience = patience
        settler = LiveSettler(rules: rules)
        snapshot = LiveSnapshot(target: preferences.target)
        (snapshots, output) = AsyncStream.makeStream(of: LiveSnapshot.self, bufferingPolicy: .bufferingNewest(1))
    }

    // MARK: - By the clock

    /// Follows the frames until they end or the task is cancelled, and forgets everything then.
    /// It can run again afterwards.
    public func run(_ frames: AsyncThrowingStream<LiveFrame, any Error>) async throws {
        isRunning = true
        defer {
            isRunning = false
            forget()
        }
        for try await frame in frames {
            receive(frame, at: ContinuousClock.now - start)
            schedule()
        }
    }

    /// Sleeps until something is due. With nothing due, nothing runs at all.
    private func schedule() {
        guard isRunning, !isWorking else { return }
        timer?.cancel()
        timer = nil
        guard let due else { return }
        let wait = due - (ContinuousClock.now - start)
        timer = Task {
            if wait > .zero { try? await Task.sleep(for: wait) }
            guard !Task.isCancelled else { return }
            await self.tick()
        }
    }

    private func tick() async {
        guard !isWorking else { return }
        isWorking = true
        await work(at: ContinuousClock.now - start)
        isWorking = false
        schedule()
    }

    /// Ends the snapshots too.
    public func close() {
        forget()
        output.finish()
    }

    /// Drops the picture, its text and whatever is being translated. The cache stays.
    public func forget() {
        age += 1
        timer?.cancel()
        timer = nil
        jobs.forEach { $0.task.cancel() }
        jobs = []
        settler = LiveSettler(rules: rules)
        changes = ChangeDetector()
        text = LiveText()
        frame = nil
        windows = []
        front = nil
        former = nil
        watched = []
        withheld = []
        place = nil
        isUngrouped = false
        doubtful = []
        isTextLost = false
        let scene = snapshot.scene + 1
        snapshot = LiveSnapshot(target: preferences.target)
        snapshot.scene = scene
        output.yield(snapshot)
    }

    // MARK: - Step by step

    /// When `work` has something to do. Nil until the picture changes again.
    public var due: Duration? { settler.due }

    /// Looks whether the picture changed. That takes no reading.
    public func receive(_ frame: LiveFrame, at now: Duration) {
        self.frame = frame
        arrival = now
        if let windows = frame.windows { follow(windows, frame.luma, at: now) }
        guard changes.add(frame.luma) else { return }
        done.changedFrames += 1
        settler.changed(at: now)
        dropLastPage(frame.luma, at: now)
        // Only news counts. A line that no reading can settle must not keep us reading.
        let wasLost = isTextLost
        isTextLost = text.isLost(in: frame.luma)
        if isTextLost, !wasLost { settler.lostText(at: now) }
    }

    /// Another window came to the front, or one moved or closed: the text that was there is gone or somewhere else, and
    /// its translation would lie over a window it has nothing to do with. So it goes at once, without waiting for the
    /// next reading. Text whose letters are all still there stays: the window got larger, or nobody sees the new one.
    private func follow(_ windows: [AppArea], _ plane: LumaPlane, at now: Duration) {
        let before = front ?? windows, hasOthers = before != windows
        front = windows
        former = hasOthers ? before : nil
        watched.removeAll { $0.until < now }
        guard hasOthers || !watched.isEmpty else { return }
        // A line that was cut off may be whole now.
        if hasOthers { isUngrouped = true }
        // Text that was left out because of its app may be another app's now, even when it looks the same.
        let freed = withheld.filter { AppArea.all(at: $0, in: before) != AppArea.all(at: $0, in: windows) }
        if !freed.isEmpty {
            withheld.removeAll(where: freed.contains)
            readAgain(at: freed, after: now)
        }
        let isExcluded = excluded(in: [windows])
        var gone: [CGRect] = []
        let hasLost = text.forget { line, verdict in
            if stays(line, from: [before], and: watched, verdict: { verdict(plane) }), !(hasOthers && isExcluded(line)) { return false }
            gone.append(line.box)
            return true
        }
        // Also between two subtitles, when there is no text to lose.
        if text.lines.isEmpty, let place, AppArea.seen(at: place, in: before) != AppArea.seen(at: place, in: windows) {
            snapshot.scene += 1
            self.place = nil
        }
        if hasLost { removeBlocks(at: gone, now) }
    }

    /// The page of a comic was turned, or another website opened: most of the picture is new and most lines are gone.
    /// Their translations would lie over the new page until it was read. Text that scrolls is still there.
    private func dropLastPage(_ plane: LumaPlane, at now: Duration) {
        guard text.lines.count >= Self.pageLines else { return }
        let tiles = changes.unread()
        guard tiles.count(where: { $0 }) * 2 > tiles.count, text.isMostlyLost(in: plane), !text.hasScrolled(in: plane) else { return }
        var gone: [CGRect] = []
        _ = text.forget { line, verdict in
            guard verdict(plane) != .same else { return false }
            gone.append(line.box)
            return true
        }
        removeBlocks(at: gone, now)
    }

    /// Fewer can be a subtitle over a moving picture: two lines, each read in two pieces.
    private static let pageLines = 5

    private func removeBlocks(at gone: [CGRect], _ now: Duration) {
        isUngrouped = true
        readAgain(at: gone, after: now)
        snapshot.blocks.removeAll { !isStillThere($0.block) }
        stopUnwantedJobs()
        setProblem(nil)
    }

    /// Also where the picture happens to look the same, or as it did before.
    private func readAgain(at places: [CGRect], after now: Duration) {
        doubtful += places
        changes.forget(places)
        settler.lookAgain(after: now)
    }

    /// Whether a line is still where it was when the windows were those of `lists`. When others are there now, its
    /// letters have to be there too, and to stay for a while: the picture can be a moment older than the list, and
    /// windows fade.
    private func stays(
        _ line: TextLine, from lists: [[AppArea]], and watched: [Watch] = [], verdict: () -> InkMask.Verdict?
    ) -> Bool {
        guard let front else { return true }
        let box = line.box, seen = AppArea.seen(at: box, in: front), all = AppArea.all(at: box, in: front)
        let isNew = lists.contains { AppArea.seen(at: box, in: $0) != seen }
        // A window that covers all of it can be a sheet of glass, and then what changes below it counts as well.
        let hasOthers = isNew || lists.contains { AppArea.all(at: box, in: $0) != all }
        let earlier = watched.filter { $0.box.overlaps(box) }
        guard hasOthers || !earlier.isEmpty else { return true }
        let isInSight = isNew || earlier.contains(where: \.isInSight)
        switch verdict() {
        case .same: break
        case .covered, .hidden, nil: if isInSight { return false }
        case .unsure, .gone: return false
        }
        if hasOthers { self.watched.append(Watch(box: box, until: arrival + Self.watching, isInSight: isNew)) }
        return true
    }

    /// Longer than a window takes to fade in or out. Start value.
    private static let watching = Duration.seconds(1)
    /// A frame that is older than this shows what its list of windows says. Start value.
    private static let lag = Duration.milliseconds(500)

    /// Reads what changed, if it is time, and starts translating what is new.
    public func work(at now: Duration) async {
        guard let due, due <= now, let frame else { return }
        settler.began()
        let plane = frame.luma, extra = doubtful
        doubtful = []
        let areas = ChangeDetector.areas(changes.unread(), in: plane, lines: text.lines.map(\.box), also: extra)
        guard !areas.isEmpty else { return }
        guard let image = frame.image() else {
            doubtful += extra
            return report(.captureFailed, at: now)
        }
        // The very frame that came with other windows may still show the ones before.
        let former = now - arrival < Self.lag ? former : nil
        let started = ContinuousClock.now, before = age
        var fresh: [(area: CGRect, lines: [TextLine])] = [], missing: OverglossError?
        do {
            for area in areas {
                let (lines, problem) = try await read(area, of: image)
                fresh.append((area, lines))
                missing = missing ?? problem
            }
        } catch {
            guard age == before else { return }
            doubtful += extra
            return report(.wrapping(error, as: .readingFailed), at: now)
        }
        guard age == before else { return }
        done.readings += 1
        done.reading += ContinuousClock.now - started
        done.areaRead += Double(areas.reduce(0) { $0 + $1.area } / max(1, plane.bounds.area))

        let newest = front ?? image.windows
        let isExcluded = excluded(in: [windows, image.windows, former ?? [], newest]), isExcludedNow = excluded(in: [newest])
        windows = image.windows
        var hasChanged = text.remove(where: isExcluded), hasExcludedText = false
        for (area, lines) in fresh {
            // While this was read, another window may have come to the front.
            let here = lines.filter { line in
                stays(line, from: [image.windows, former ?? image.windows]) {
                    self.frame.flatMap { InkMask(of: line.box, colors: line.colors, in: plane)?.verdict($0.luma) }
                }
            }
            var late = lines.filter { !here.contains($0) }.map(\.box)
            let allowed = here.filter { !isExcluded($0) }
            withheld.removeAll { $0.overlaps(area) }
            for line in here where isExcluded(line) {
                withheld.append(line.box)
                // An app that was here a moment ago may only have left this text behind. The next look tells.
                if isExcludedNow(line) { hasExcludedText = true } else { late.append(line.box) }
            }
            let outcome = text.merge(withoutEchoes(allowed), in: area, of: plane, at: now)
            changes.markRead(area, of: plane, hadNewText: outcome.hasChanged)
            changes.forget(late)
            doubtful += late
            doubtful += outcome.doubtful
            if outcome.hasChanged { hasChanged = true }
        }
        isTextLost = text.isLost(in: plane)
        // Only for lines that are new: this looks far around each of them.
        text.complete { line in
            guard line.appearance == nil, let colors = line.colors else { return }
            line.appearance = AppearanceReader.read(line.box, isVertical: line.isVertical, colors: colors, in: image.source)
        }
        if !doubtful.isEmpty { settler.lookAgain(after: now) }
        if hasChanged || isUngrouped || snapshot.placement == nil { await regroup(image, before, at: now) }
        guard age == before else { return }
        setProblem(text.lines.isEmpty ? (hasExcludedText ? .appExcluded : missing) : nil)
    }

    /// Waits for the engines, for tests.
    func settleTranslations() async {
        while let job = jobs.first { await job.task.value }
    }

    /// The user changed the order of the engines. What is translated already stays, and what failed gets another try.
    public func use(_ router: EngineRouter) {
        self.router = router.onDevice
        if snapshot.blocks.contains(where: { $0.error != nil }) { retry() }
    }

    /// New settings: the text on the screen is translated again where they matter.
    public func use(_ preferences: LanguagePreferences) {
        let preferences = Self.withoutCloud(preferences)
        guard preferences != self.preferences else { return }
        self.preferences = preferences
        glossary = GlossaryIndex(preferences.glossary, target: preferences.target, words: words)
        readAgain()
    }

    /// A live area never uses a cloud engine: it would send a stream of text and cost money. So what the user sets
    /// for the cloud changes nothing here either.
    private static func withoutCloud(_ preferences: LanguagePreferences) -> LanguagePreferences {
        var preferences = preferences
        preferences.staysOnMac = true
        preferences.neverSend = []
        return preferences
    }

    /// Reads everything once more, for example when the data for reading a language has arrived.
    public func readAgain() {
        let newest = frame
        forget()
        guard let newest else { return }
        // It has been standing still since it came, so nothing waits for it to settle once more.
        receive(newest, at: arrival)
        schedule()
    }

    /// Tries again what failed, after a download for example.
    public func retry() {
        for index in snapshot.blocks.indices where snapshot.blocks[index].error != nil {
            snapshot.blocks[index].status = .waiting
        }
        translateWaiting()
        setProblem(nil)
    }

    // MARK: - Reading

    /// The lines, and the language whose reading data isn't here, when that left lines unread.
    private func read(_ area: CGRect, of image: CapturedImage) async throws -> ([TextLine], OverglossError?) {
        let isAll = area.encloses(CGRect(origin: .zero, size: image.size))
        guard let piece = isAll ? image : image.cropped(to: area) else { throw OverglossError.readingFailed }
        var lines: [TextLine] = [], problem: OverglossError?
        // All of a reader's batches count as one: a line that is replaced a moment later would flicker.
        do {
            for try await batch in recognizer.recognize(piece, hint: preferences.reads) {
                lines.removeAll { batch.replaces($0) }
                lines += batch.added.flatMap { line -> [TextLine] in
                    var line = line
                    if line.colors == nil { line.colors = ColorSampler.colors(of: line.box, in: piece.source) }
                    return line.colors.map { WideGaps.split(line, colors: $0, in: piece.source) } ?? [line]
                }
            }
        } catch OverglossError.readingDataMissing(let language, let bytes) {
            // What was read still counts.
            problem = .readingDataMissing(language, bytes: bytes)
        } catch OverglossError.unreadText {
            // Over a video these can be patterns that only look like lines, so nobody is told.
        }
        return (lines.map { isAll ? $0 : $0.shifted(by: area.origin) }.filter { !image.isOnDock($0.box) }, problem)
    }

    /// Text of an app with the rule "never". More lists than the one of now count, because a window can move between
    /// the picture and the look at the windows.
    private func excluded(in lists: [[AppArea]]) -> (TextLine) -> Bool {
        let rules = preferences.appRules
        guard rules.contains(where: \.isNeverTranslated) else { return { _ in false } }
        return { line in
            lists.contains { areas in rules.rule(for: AppArea.app(at: line.box, in: areas))?.isNeverTranslated == true }
        }
    }

    /// Not compared as a whole: a line can get other colours meanwhile.
    private func isStillThere(_ block: TextBlock) -> Bool {
        block.lines.allSatisfy { line in text.lines.contains { $0.box == line.box && $0.text == line.text } }
    }

    /// The capture leaves our own windows out. Should that ever fail, our translations must still not be taken
    /// for new text: they would be read, vanish, and come back for ever.
    private func withoutEchoes(_ lines: [TextLine]) -> [TextLine] {
        var covered: [TextLine] = []
        let genuine = lines.filter { line in
            let source = snapshot.blocks.first { state in
                guard let translation = state.translation else { return false }
                let height = state.block.lineHeight
                return line.box.overlaps(state.block.box.insetBy(dx: -height, dy: -height))
                    && Self.isPart(line.text, of: translation) && !Self.isPart(line.text, of: state.block.text)
            }
            if let source {
                done.echoes += 1
                covered += source.block.lines.filter { !covered.contains($0) }
            }
            return source == nil
        }
        // Whatever is below the translation can't be seen, so it counts as unchanged.
        return genuine + covered
    }

    private static func isPart(_ line: String, of text: String) -> Bool {
        let part = line.lowercased().filter { $0.isLetter || $0.isNumber }
        return part.count >= 3 && text.lowercased().filter { $0.isLetter || $0.isNumber }.contains(part)
    }

    // MARK: - Blocks

    /// Groups the lines again. A block whose text is still there keeps its ID, language and translation.
    private func regroup(_ image: CapturedImage, _ before: Int, at now: Duration) async {
        isUngrouped = false
        let all = await grouper.group(text.lines, known: text.known(at: now))
        guard age == before else { return }
        // Lines can go while this waits. `follow` has asked for another reading then.
        let grouped = all.filter(isStillThere)
        text.note(grouped)
        // The nearest pair first: a chat can say the same thing twice.
        let old = snapshot.blocks
        var pairs: [(new: Int, old: Int, distance: CGFloat)] = []
        for (i, block) in grouped.enumerated() {
            for (j, state) in old.enumerated() where state.block.text == block.text {
                pairs.append((i, j, hypot(state.block.box.minX - block.box.minX, state.block.box.minY - block.box.minY)))
            }
        }
        var known: [Int: BlockState] = [:], used: Set<Int> = []
        for pair in pairs.sorted(by: { $0.distance < $1.distance }) where known[pair.new] == nil && used.insert(pair.old).inserted {
            known[pair.new] = old[pair.old]
        }
        let states = grouped.enumerated().map { index, block -> BlockState in
            var block = block
            if let state = known[index] {
                block.id = state.id
                block.source = state.block.source
                return BlockState(block: block, status: state.status)
            }
            nextID += 1
            block.id = nextID
            return BlockState(block: block, status: .waiting)
        }
        snapshot.blocks = resolved(states, image)
        if let first = grouped.first { place = grouped.dropFirst().reduce(first.box) { $0.union($1.box) } }
        snapshot.placement = image.placement
        snapshot.size = image.size
        stopUnwantedJobs()
        output.yield(snapshot)
        translateWaiting()
    }

    /// Nobody waits any more for the translation of text that is gone.
    private func stopUnwantedJobs() {
        let wanted = Set(snapshot.blocks.map(\.id))
        jobs.removeAll { job in
            guard job.ids.isDisjoint(with: wanted) else { return false }
            job.task.cancel()
            return true
        }
    }

    private func resolved(_ states: [BlockState], _ image: CapturedImage) -> [BlockState] {
        let blocks = resolver.resolve(states.map(\.block), preferences: preferences) { block in
            preferences.appRules.rule(for: image.app(at: block.box))?.source
        }
        let hasKnownText = blocks.contains { $0.source.language != nil }
        return zip(states, blocks).map { state, block in
            // New neighbours can change the guess for a short text. What is on the screen stays.
            if case .translated = state.status { return state }
            let isOpen = state.status == .waiting && jobs.contains { $0.ids.contains(state.id) }
            if isOpen, state.block.source.language == block.source.language { return state }
            let staysOriginal =
                !Translatable.isWorthTranslating(block.text) || AppArea.cuts(block, in: image.windows)
                || (hasKnownText && TranslationCoordinator.isStray(block))
                || block.source.language?.isSameLanguage(as: preferences.target) == true
            var block = block
            if isOpen {
                // A late result for the other language must not land here.
                nextID += 1
                block.id = nextID
            }
            if staysOriginal { return BlockState(block: block, status: .original) }
            // The user's own word for the whole text needs no engine.
            switch glossary.answer(for: block.text) {
            case .translation(let text): return BlockState(block: withNewestColors(block), status: .translated(text, .glossary))
            case .keep: return BlockState(block: block, status: .original)
            case nil: break
            }
            return BlockState(block: block, status: state.error != nil && state.block.source.language == block.source.language ? state.status : .waiting)
        }
    }

    // MARK: - Translating

    /// Hands every block that nobody works on to an engine, grouped by language.
    private func translateWaiting() {
        let busy = jobs.reduce(into: Set<Int>()) { $0.formUnion($1.ids) }
        var order: [LanguageTag?] = [], bySource: [LanguageTag?: [TextBlock]] = [:]
        for state in snapshot.blocks where state.status == .waiting && !busy.contains(state.id) {
            let source = state.block.source.language
            if bySource[source] == nil { order.append(source) }
            bySource[source, default: []].append(state.block)
        }
        for source in order {
            let blocks = bySource[source] ?? [], ids = Set(blocks.map(\.id))
            jobs.append((ids, Task {
                await self.translate(blocks, from: source)
                self.ended(ids)
            }))
        }
    }

    private func ended(_ ids: Set<Int>) { jobs.removeAll { $0.ids == ids } }

    private func translate(_ blocks: [TextBlock], from source: LanguageTag?) async {
        let target = preferences.target, glossary = glossary, ids = blocks.map(\.id)
        let route = await router.route(from: source, to: target)
        guard !Task.isCancelled else { return }
        guard case .engine(let id) = route, let engine = router.engine(id) else {
            var error = source.map { OverglossError.unsupportedPair(from: $0, to: target) } ?? .unknownSource
            if case .offerDownload(let missing, _) = route, source != nil, let engine = router.engine(missing) {
                error = await engine.missing(from: source, to: target)
            }
            return fail(ids, with: error)
        }
        let version = engine.version, all = snapshot.blocks.map(\.block), frames = windows.map(\.frame)
        let segments = blocks.map { block in
            TranslationSegment(
                id: block.id, text: block.text,
                context: engine.usesContext(for: block.text) ? NearbyText.around(block, in: all, windows: frames) : [],
                terms: engine.usesTerms ? glossary.terms(in: block.text) : [])
        }
        func key(_ segment: TranslationSegment) -> TranslationCache.Key {
            TranslationCache.Key(
                text: segment.text, source: source, target: target, engine: id, engineVersion: version, context: segment.context,
                glossaryVersion: glossary.version)
        }
        var open: [Int: TranslationSegment] = [:]
        for segment in segments {
            if let known = await cache.value(for: key(segment)) {
                accept(segment.id, known, id)
            } else {
                open[segment.id] = segment
            }
        }
        let remaining = segments.filter { open[$0.id] != nil }
        guard !remaining.isEmpty, !Task.isCancelled else { return }
        done.translations += remaining.count
        var failure = OverglossError.engineFailed
        do {
            let job = TranslationJob(source: source, target: target, segments: remaining)
            for try await result in TranslationCoordinator.results(of: engine, for: job, patience: patience) {
                // Words that are still being written would be drawn again and again. Live mode waits for the end.
                guard !Task.isCancelled else { return }
                guard result.isFinal, let original = open.removeValue(forKey: result.id) else { continue }
                guard !result.text.allSatisfy(\.isWhitespace), Placeholders.survive(from: original.text, in: result.text) else {
                    fail([result.id], with: .badResponse)
                    continue
                }
                await cache.store(result.text, for: key(original))
                accept(result.id, result.text, id)
            }
        } catch {
            failure = .wrapping(error, as: .engineFailed)
            if failure == .cancelled { failure = .engineFailed }
        }
        guard !Task.isCancelled else { return }
        fail(remaining.map(\.id).filter { open[$0] != nil }, with: failure)
    }

    private func accept(_ id: Int, _ text: String, _ engine: EngineID) {
        guard !Task.isCancelled, let index = snapshot.blocks.firstIndex(where: { $0.id == id }) else { return }
        snapshot.blocks[index] = BlockState(block: withNewestColors(snapshot.blocks[index].block), status: .translated(text, engine))
        setProblem(snapshot.problem)
    }

    /// For a block that is about to be drawn, and only once: its text may have been read while it faded in.
    private func withNewestColors(_ block: TextBlock) -> TextBlock {
        guard let plane = frame?.luma else { return block }
        return TextBlock(
            id: block.id, image: block.image, lines: text.refreshColors(of: block.lines, in: plane), text: block.text, box: block.box,
            source: block.source)
    }

    private func fail(_ ids: [Int], with error: OverglossError) {
        let failed = snapshot.blocks.indices.filter { ids.contains(snapshot.blocks[$0].id) }
        guard !Task.isCancelled, !failed.isEmpty else { return }
        log.record(.problem(code: error.logCode))
        for index in failed { snapshot.blocks[index].status = .failed(error) }
        setProblem(nil)
    }

    // MARK: - Problems

    private func report(_ error: OverglossError, at now: Duration) {
        guard error != .cancelled else { return }
        log.record(.problem(code: error.logCode))
        // The next frame may be fine, so try again, but not in a tight loop.
        settler.lookAgain(after: now + rules.longest)
        setProblem(error)
    }

    /// What is wrong with the blocks comes first: a missing download concerns everything that is still to come.
    /// Other failures matter only when nothing at all could be translated.
    private func setProblem(_ general: OverglossError?) {
        let errors = snapshot.blocks.compactMap(\.error)
        let isTranslating = snapshot.blocks.contains { $0.translation != nil }
        snapshot.problem =
            errors.first { $0.isAboutDownload } ?? (isTranslating ? nil : errors.first { $0 != .unknownSource } ?? general)
        output.yield(snapshot)
    }
}

extension AppArea {
    static func app(at box: CGRect, in areas: [AppArea]) -> String? {
        areas.first { $0.frame.contains(CGPoint(x: box.midX, y: box.midY)) }?.app
    }
}
