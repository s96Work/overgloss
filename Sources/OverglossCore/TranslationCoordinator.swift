import Foundation

#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Runs one job at a time, from picture to translations.
///
/// Every job has a generation number. Starting a job ends the one before it, and anything
/// an older job still produces is dropped, so it can never draw over a newer one.
public actor TranslationCoordinator {
    private let recognizer: any TextRecognizing
    private let grouper: BlockGrouper
    private let resolver: LanguageResolver
    private var router: EngineRouter
    private let cache: TranslationCache
    private let words: any WordSplitting
    private let log: any DiagnosticLogging
    private let patience: Duration

    private var generation = 0
    private var job: Job?

    /// What belongs to the running, or the last, job.
    private struct Job {
        var snapshot: JobSnapshot
        let preferences: LanguagePreferences
        /// What the user corrected since the capture, oldest first.
        let corrections: [SourceCorrection]
        /// Used instead of waiting for another engine's download.
        let insteadOfDownload: EngineID?
        let glossary: GlossaryIndex
        let output: AsyncStream<JobSnapshot>.Continuation
        var task: Task<Void, Never>?
        /// The OCR lines of each picture.
        var lines: [[TextLine]] = []
        var readingFailed = false
        /// Some text belongs to an app the user never wants translated.
        var hasExcludedText = false
        /// Requests to a cloud engine that went out, or may still.
        var cloudRequests = 0
        var readingDone = false
        var nextID = 0
        let started = ContinuousClock.now
    }

    /// An engine that gives no sign of life for `patience` counts as failed. Start value.
    public init(
        recognizer: any TextRecognizing, grouper: BlockGrouper, resolver: LanguageResolver,
        router: EngineRouter, cache: TranslationCache = TranslationCache(),
        words: any WordSplitting = NoWordSplitter(), log: any DiagnosticLogging = NoLog(), patience: Duration = .seconds(60)
    ) {
        self.recognizer = recognizer
        self.grouper = grouper
        self.resolver = resolver
        self.router = router
        self.cache = cache
        self.words = words
        self.log = log
        self.patience = patience
    }

    /// For jobs that start from now on: the user changed the order of the engines.
    public func use(_ router: EngineRouter) { self.router = router }

    // MARK: - Starting and stopping

    /// Translates what `capture` returns. The stream ends with a finished phase, or without one
    /// when the job was cancelled or replaced.
    public func start(
        preferences: LanguagePreferences,
        capture: @escaping @Sendable () async throws -> [CapturedImage]
    ) -> AsyncStream<JobSnapshot> {
        begin(preferences: preferences, corrections: []) { coordinator, generation in
            await coordinator.captureAndRead(generation, capture)
        }
    }

    /// Translates the last job's text again, without reading the picture again: after a change of
    /// target, a corrected source language, or a finished download. Earlier corrections stay.
    /// `insteadOfDownload` is the engine to use where the first choice still needs a download.
    public func translateAgain(
        preferences: LanguagePreferences, correction: SourceCorrection? = nil, insteadOfDownload: EngineID? = nil
    ) -> AsyncStream<JobSnapshot> {
        let images = job?.snapshot.images ?? []
        let lines = job?.lines ?? []
        // "Everything is Bengali" and "detect again" take back what was said before.
        let earlier = correction?.isForAll == true ? [] : job?.corrections ?? []
        let corrections = earlier + (correction.map { [$0] } ?? [])
        if job?.readingDone != true, !images.isEmpty {
            // Interrupted while reading, so there is no complete text to reuse.
            return begin(preferences: preferences, corrections: corrections, insteadOfDownload) { coordinator, generation in
                await coordinator.captureAndRead(generation) { images }
            }
        }
        return begin(preferences: preferences, corrections: corrections, insteadOfDownload) { coordinator, generation in
            await coordinator.reuse(generation, images: images, lines: lines)
        }
    }

    /// Stops the running job and forgets its pictures and text. The cache stays.
    ///
    /// Pass the generation the caller was showing, so that a late call can't stop a newer job.
    public func cancel(generation only: Int? = nil) {
        guard let job, only == nil || only == generation else { return }
        if !job.snapshot.phase.isFinished { log.record(.cancelled) }
        generation += 1
        job.task?.cancel()
        job.output.finish()
        self.job = nil
    }

    public func clearCache() async { await cache.removeAll() }

    private func begin(
        preferences: LanguagePreferences, corrections: [SourceCorrection], _ insteadOfDownload: EngineID? = nil,
        _ work: @escaping @Sendable (TranslationCoordinator, Int) async -> Void
    ) -> AsyncStream<JobSnapshot> {
        cancel()
        generation += 1
        let number = generation
        let (stream, output) = AsyncStream.makeStream(of: JobSnapshot.self)
        job = Job(
            snapshot: JobSnapshot(generation: number, target: preferences.target),
            preferences: preferences, corrections: corrections, insteadOfDownload: insteadOfDownload,
            glossary: GlossaryIndex(preferences.glossary, target: preferences.target, words: words), output: output)
        let task = Task { await work(self, number) }
        job?.task = task
        output.onTermination = { reason in
            if case .cancelled = reason { task.cancel() }
        }
        publish(number) { _ in }
        return stream
    }

    /// Changes the job's state and sends it on, unless the job was replaced meanwhile.
    @discardableResult
    private func publish(_ number: Int, _ change: (inout Job) -> Void) -> Bool {
        guard number == generation, var current = job else { return false }
        change(&current)
        job = current
        current.output.yield(current.snapshot)
        return true
    }

    private func isCurrent(_ number: Int) -> Bool { number == generation && !Task.isCancelled }

    // MARK: - Reading

    private func captureAndRead(
        _ number: Int, _ capture: @Sendable () async throws -> [CapturedImage]
    ) async {
        let images: [CapturedImage]
        do {
            images = try await capture()
        } catch {
            finish(number, with: .wrapping(error, as: .captureFailed))
            return
        }
        guard isCurrent(number) else { return }
        guard !images.isEmpty else {
            finish(number, with: .captureFailed)
            return
        }
        log.record(.captured(images: images.count, milliseconds: elapsed()))
        publish(number) { job in
            job.snapshot.images = images
            job.snapshot.phase = .recognising
            job.lines = Array(repeating: [], count: images.count)
        }

        let hint = job?.preferences.reads ?? []
        let batches = Self.read(images, with: recognizer, hint: hint)
        await withTaskGroup(of: Void.self) { group in
            for await (image, result) in batches {
                guard isCurrent(number) else { break }
                switch result {
                case .success(let batch):
                    job?.lines[image].removeAll { batch.replaces($0) }
                    job?.lines[image] += batch.added
                    await regroup(number, image: image)
                    await translateWaiting(number, in: &group)
                case .failure(let error):
                    switch error {
                    case .readingDataMissing, .unreadText: job?.snapshot.readingProblem = error
                    default: job?.readingFailed = true
                    }
                }
            }
            if isCurrent(number) { job?.readingDone = true } else { group.cancelAll() }
        }
        finish(number)
    }

    private func reuse(_ number: Int, images: [CapturedImage], lines: [[TextLine]]) async {
        publish(number) { job in
            job.snapshot.images = images
            job.snapshot.phase = .recognising
            job.lines = lines
            job.readingDone = true
        }
        await withTaskGroup(of: Void.self) { group in
            for image in lines.indices { await regroup(number, image: image) }
            await translateWaiting(number, in: &group)
        }
        finish(number)
    }

    /// Reads all pictures at once and returns the batches as they come.
    private nonisolated static func read(
        _ images: [CapturedImage], with recognizer: any TextRecognizing, hint: [LanguageTag]
    ) -> AsyncStream<(Int, Result<RecognitionBatch, OverglossError>)> {
        AsyncStream { output in
            let task = Task {
                await withTaskGroup(of: Void.self) { group in
                    for (index, image) in images.enumerated() {
                        group.addTask {
                            do {
                                for try await batch in recognizer.recognize(image, hint: hint) {
                                    output.yield((index, .success(withColors(batch, from: image))))
                                }
                            } catch {
                                output.yield((index, .failure(.wrapping(error, as: .readingFailed))))
                            }
                        }
                    }
                }
                output.finish()
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    private nonisolated static func withColors(
        _ batch: RecognitionBatch, from image: CapturedImage
    ) -> RecognitionBatch {
        let lines = batch.added.filter { !image.isOnDock($0.box) }.flatMap { line -> [TextLine] in
            var line = line
            if line.colors == nil { line.colors = ColorSampler.colors(of: line.box, in: image.source) }
            return line.colors.map { WideGaps.split(line, colors: $0, in: image.source) } ?? [line]
        }.map { line in
            var line = line
            if line.appearance == nil, let colors = line.colors {
                line.appearance = AppearanceReader.read(
                    line.box, isVertical: line.isVertical, colors: colors, in: image.source)
            }
            return line
        }
        return RecognitionBatch(added: lines, replacedBoxes: batch.replacedBoxes)
    }

    /// Groups one picture's lines again. Blocks that didn't change keep their ID and translation.
    private func regroup(_ number: Int, image: Int) async {
        guard isCurrent(number), let current = job else { return }
        let picture = current.snapshot.images[image], rules = current.preferences.appRules
        let lines = current.lines[image].filter { line in
            rules.rule(for: picture.app(at: line.box))?.isNeverTranslated != true
        }
        if lines.count < current.lines[image].count { job?.hasExcludedText = true }
        let grouped = await grouper.group(lines, image: image)
        guard isCurrent(number) else { return }

        publish(number) { job in
            var old = job.snapshot.blocks.filter { $0.block.image == image }
            let fresh = grouped.map { block -> BlockState in
                if let match = old.firstIndex(where: { $0.block.text == block.text && $0.block.box == block.box }) {
                    return old.remove(at: match)
                }
                var block = block
                block.id = job.nextID
                job.nextID += 1
                return BlockState(block: block, status: .waiting)
            }
            let blocks =
                job.snapshot.blocks.filter { $0.block.image < image } + fresh
                + job.snapshot.blocks.filter { $0.block.image > image }
            job.snapshot.blocks = resolve(blocks, for: &job)
            job.snapshot.phase = Self.runningPhase(job.snapshot)
        }
        if let blocks = job?.snapshot.blocks.count {
            log.record(.read(lines: lines.count, blocks: blocks, milliseconds: elapsed()))
        }
    }

    /// Sets the source of every block, and starts a block over when its source changed.
    private func resolve(_ states: [BlockState], for job: inout Job) -> [BlockState] {
        let images = job.snapshot.images, rules = job.preferences.appRules
        let resolved = resolver.resolve(states.map(\.block), preferences: job.preferences) { block in
            rules.rule(for: images[block.image].app(at: block.box))?.source
        }
        let hasKnownText = resolved.contains { $0.source.language != nil }
        return zip(states, resolved).map { state, block in
            var block = block
            for correction in job.corrections where correction.covers(block.source.language) {
                guard let language = correction.to else { continue }
                block.source = LanguageGuess(language: language, confidence: 1, origin: .user)
            }
            let staysOriginal =
                !Translatable.isWorthTranslating(block.text) || AppArea.cuts(block, in: images[block.image].windows) || (hasKnownText && Self.isStray(block))
                || block.source.language?.isSameLanguage(as: job.preferences.target) == true
            // A button or label that is one of the user's own terms needs no engine.
            let answer = staysOriginal ? nil : job.glossary.answer(for: block.text)
            if case .translation(let text) = answer { return BlockState(block: block, status: .translated(text, .glossary)) }
            if !staysOriginal, answer == nil, state.status != .original, state.block.source.language == block.source.language {
                return BlockState(block: block, status: state.status)
            }
            // A new ID, so that a late result for the old guess can't land here.
            if inProgress.contains(block.id) {
                block.id = job.nextID
                job.nextID += 1
            }
            return BlockState(block: block, status: staysOriginal || answer == .keep ? .original : .waiting)
        }
    }

    /// One letter of no known language: most likely an icon that was misread.
    static func isStray(_ block: TextBlock) -> Bool {
        block.source.language == nil && ScriptProfile(block.text).letters == 1
    }

    // MARK: - Translating

    /// The engine's results, ending in a failure when none came for a long time. Closing the overlay
    /// always works, but nobody should have to guess that a silent engine is stuck.
    nonisolated static func results(
        of engine: any TranslationEngine, for job: TranslationJob, patience: Duration
    ) -> AsyncThrowingStream<TranslatedBlock, any Error> {
        AsyncThrowingStream { output in
            let signs = SignsOfLife()
            let work = Task {
                do {
                    for try await result in engine.translate(job) {
                        await signs.add()
                        output.yield(result)
                    }
                    output.finish()
                } catch {
                    output.finish(throwing: error)
                }
            }
            let watch = Task {
                var seen = -1
                while !Task.isCancelled {
                    let count = await signs.count
                    if count == seen { return output.finish(throwing: OverglossError.engineFailed) }
                    seen = count
                    try? await Task.sleep(for: patience)
                }
            }
            output.onTermination = { _ in
                work.cancel()
                watch.cancel()
            }
        }
    }

    private actor SignsOfLife {
        private(set) var count = 0
        func add() { count += 1 }
    }

    /// Hands every block nobody is working on to an engine, grouped by source language.
    private func translateWaiting(_ number: Int, in group: inout TaskGroup<Void>) async {
        guard isCurrent(number), let current = job else { return }
        var bySource: [LanguageTag?: [TranslationSegment]] = [:]
        var order: [LanguageTag?] = []
        for state in current.snapshot.blocks where state.status == .waiting && !inProgress.contains(state.id) {
            let source = state.block.source.language
            if bySource[source] == nil { order.append(source) }
            bySource[source, default: []].append(TranslationSegment(id: state.id, text: state.block.text))
            inProgress.insert(state.id)
        }
        let target = current.preferences.target
        for source in order {
            let segments = bySource[source] ?? []
            group.addTask {
                await self.translate(number, TranslationJob(source: source, target: target, segments: segments))
            }
        }
    }

    /// Blocks already given to an engine. IDs are only unique within a job, so it is emptied with it.
    private var inProgress: Set<Int> {
        get { inProgressOfJob.number == generation ? inProgressOfJob.ids : [] }
        set { inProgressOfJob = (generation, newValue) }
    }
    private var inProgressOfJob: (number: Int, ids: Set<Int>) = (0, [])

    /// Decided for the whole capture, not block by block: one window that must not be sent keeps all of it here.
    private func usableRouter() -> EngineRouter {
        guard router.hasCloudEngine, let current = job, !current.preferences.staysOnMac else { return router.onDevice }
        guard let skip = CloudGuard.reasonToStay(current.snapshot.images, neverSend: current.preferences.neverSend) else { return router }
        if current.snapshot.cloudSkip == nil { log.record(.problem(code: skip.logCode)) }
        job?.snapshot.cloudSkip = skip
        return router.onDevice
    }

    private func translate(_ number: Int, _ request: TranslationJob) async {
        guard isCurrent(number) else { return }
        let router = usableRouter()
        let route = await router.route(from: request.source, to: request.target)
        guard isCurrent(number) else { return }
        guard let id = chosen(route), let engine = router.engine(id) else {
            await offer(route, for: request, router, number)
            return
        }

        var isCloud = false
        if case .cloud(let provider) = engine.privacy {
            isCloud = true
            publish(number) {
                $0.snapshot.cloudProvider = provider
                $0.cloudRequests += 1
            }
        }
        // Fixed for the whole job, also when another model is chosen meanwhile.
        let version = engine.version, glossary = job?.glossary.version ?? 0
        func key(_ segment: TranslationSegment) -> TranslationCache.Key {
            TranslationCache.Key(
                text: segment.text, source: request.source, target: request.target, engine: id,
                engineVersion: version, context: segment.context, glossaryVersion: glossary)
        }
        let segments = withTerms(withContext(request.segments, for: engine), for: engine)
        var open: [Int: TranslationSegment] = [:]
        for segment in segments {
            if let known = await cache.value(for: key(segment)) {
                accept(number, segment.id, .translated(known, id))
            } else {
                open[segment.id] = segment
            }
        }
        let remaining = segments.filter { open[$0.id] != nil }
        guard !remaining.isEmpty, isCurrent(number) else { return }

        var failure = OverglossError.engineFailed
        do {
            let job = TranslationJob(
                source: request.source, target: request.target, segments: remaining, seen: isCloud ? job.map { ScreenApps($0.snapshot.images) } : nil)
            for try await result in Self.results(of: engine, for: job, patience: patience) {
                guard isCurrent(number) else { return }
                // Unknown IDs and anything after a final result are ignored.
                guard let original = open[result.id] else { continue }
                guard result.isFinal else {
                    accept(number, result.id, .partial(result.text, id))
                    continue
                }
                open[result.id] = nil
                let isUsable =
                    !result.text.allSatisfy(\.isWhitespace)
                    && Placeholders.survive(from: original.text, in: result.text)
                guard isUsable else {
                    fail(number, [result.id], with: isCloud ? .cloud(.badAnswer) : .badResponse)
                    continue
                }
                await cache.store(result.text, for: key(original))
                accept(number, result.id, .translated(result.text, id))
            }
        } catch {
            failure = .wrapping(error, as: .engineFailed)
            // This job still runs, so nobody asked the engine to stop.
            if failure == .cancelled { failure = .engineFailed }
        }
        if isCloud, failure == .engineFailed { failure = .cloud(.timedOut) }
        guard isCurrent(number) else { return }
        if case .cloud(let problem) = failure, problem.isBeforeSending {
            publish(number) {
                $0.cloudRequests -= 1
                if $0.cloudRequests == 0 { $0.snapshot.cloudProvider = nil }
            }
        }
        fail(number, remaining.map(\.id).filter { open[$0] != nil }, with: failure)
    }

    private func chosen(_ route: Route) -> EngineID? {
        switch route {
        case .engine(let id): return id
        case .offerDownload(_, let ready): return ready == job?.insteadOfDownload ? ready : nil
        case .noEngine: return nil
        }
    }

    /// Nothing can translate these blocks yet: says why, and what could.
    private func offer(_ route: Route, for request: TranslationJob, _ router: EngineRouter, _ number: Int) async {
        var error = request.source.map { OverglossError.unsupportedPair(from: $0, to: request.target) } ?? .unknownSource
        if case .offerDownload(let id, let ready) = route, request.source != nil, let engine = router.engine(id) {
            error = await engine.missing(from: request.source, to: request.target)
            guard isCurrent(number) else { return }
            if let ready { job?.snapshot.readyNow = ready }
        }
        // An "OK" that belongs to nothing is no question worth asking.
        let leftovers = Set(request.segments.filter { request.source == nil && isLeftover($0.text) }.map(\.id))
        leave(number, leftovers)
        fail(number, request.segments.map(\.id).filter { !leftovers.contains($0) }, with: error)
    }

    /// A few Latin letters, when neither the target nor a language the user reads is written with them.
    private func isLeftover(_ text: String) -> Bool {
        let profile = ScriptProfile(text)
        guard let preferences = job?.preferences, profile.dominant == .latin, profile.letters <= 5 else { return false }
        return !(preferences.reads + [preferences.target]).contains { $0.scripts.contains(.latin) }
    }

    /// Adds the text nearby to the segments that this engine translates better with it.
    private func withContext(_ segments: [TranslationSegment], for engine: any TranslationEngine) -> [TranslationSegment] {
        guard let snapshot = job?.snapshot else { return segments }
        return segments.map { segment in
            guard engine.usesContext(for: segment.text), let state = snapshot.blocks.first(where: { $0.id == segment.id }),
                snapshot.images.indices.contains(state.block.image)
            else { return segment }
            let context = NearbyText.around(
                state.block, in: snapshot.blocks.map(\.block), windows: snapshot.images[state.block.image].windows.map(\.frame))
            return TranslationSegment(id: segment.id, text: segment.text, context: context)
        }
    }

    /// Adds the glossary entries in a text, for engines that can use them inside a sentence.
    private func withTerms(_ segments: [TranslationSegment], for engine: any TranslationEngine) -> [TranslationSegment] {
        guard engine.usesTerms, let glossary = job?.glossary, !glossary.isEmpty else { return segments }
        return segments.map {
            TranslationSegment(id: $0.id, text: $0.text, context: $0.context, terms: glossary.terms(in: $0.text))
        }
    }

    private func accept(_ number: Int, _ id: Int, _ status: BlockStatus) {
        guard isCurrent(number) else { return }
        let isFirst = job?.snapshot.blocks.contains { $0.translation != nil } == false
        publish(number) { job in
            guard let index = job.snapshot.blocks.firstIndex(where: { $0.id == id }) else { return }
            job.snapshot.blocks[index].status = status
            job.snapshot.phase = .showing
        }
        if isFirst { log.record(.firstTranslation(milliseconds: elapsed())) }
    }

    private func leave(_ number: Int, _ ids: Set<Int>) {
        guard isCurrent(number), !ids.isEmpty else { return }
        publish(number) { job in
            for index in job.snapshot.blocks.indices where ids.contains(job.snapshot.blocks[index].id) {
                job.snapshot.blocks[index].status = .original
            }
        }
    }

    private func fail(_ number: Int, _ ids: [Int], with error: OverglossError) {
        guard isCurrent(number), !ids.isEmpty else { return }
        log.record(.problem(code: error.logCode))
        publish(number) { job in
            for index in job.snapshot.blocks.indices where ids.contains(job.snapshot.blocks[index].id) {
                job.snapshot.blocks[index].status = .failed(error)
            }
        }
    }

    // MARK: - Finishing

    private func finish(_ number: Int, with error: OverglossError) {
        guard isCurrent(number) else { return }
        // Called off by whoever takes the picture. The stream still has to end.
        guard error != .cancelled else { return cancel(generation: number) }
        log.record(.problem(code: error.logCode))
        publish(number) { $0.snapshot.phase = .failed(error) }
        job?.output.finish()
    }

    private func finish(_ number: Int) {
        guard isCurrent(number), let current = job else { return }
        let phase = Self.finalPhase(
            current.snapshot, readingFailed: current.readingFailed, hasExcludedText: current.hasExcludedText)
        publish(number) { $0.snapshot.phase = phase }
        let translated = current.snapshot.blocks.count { $0.translation != nil }
        let failed = current.snapshot.blocks.count { $0.error != nil }
        log.record(.finished(translated: translated, failed: failed, milliseconds: elapsed()))
        job?.output.finish()
    }

    private static func runningPhase(_ snapshot: JobSnapshot) -> JobPhase {
        snapshot.blocks.contains { $0.translation != nil } ? .showing : .translating
    }

    private static func finalPhase(
        _ snapshot: JobSnapshot, readingFailed: Bool, hasExcludedText: Bool
    ) -> JobPhase {
        let blocks = snapshot.blocks
        if blocks.isEmpty {
            if readingFailed { return .failed(.readingFailed) }
            // First: a language to read wouldn't bring back an app the user left out.
            if hasExcludedText { return .empty(.appExcluded) }
            if let problem = snapshot.readingProblem { return .empty(problem) }
            return !snapshot.images.isEmpty && snapshot.images.allSatisfy(\.isSolidBlack)
                ? .failed(.protectedContent) : .empty(.noText)
        }
        let hasProblem = readingFailed || snapshot.problem != nil || blocks.contains { $0.error != nil }
        if blocks.contains(where: { $0.translation != nil }) { return hasProblem ? .partial : .complete }
        if let error = snapshot.problem { return .failed(error) }
        let isInTarget = blocks.contains {
            $0.block.source.language?.isSameLanguage(as: snapshot.target) == true
                && Translatable.isWorthTranslating($0.block.text)
        }
        return .empty(isInTarget ? .alreadyInTarget(snapshot.target) : .nothingToTranslate)
    }

    private func elapsed() -> Int {
        guard let job else { return 0 }
        return Int((ContinuousClock.now - job.started) / .milliseconds(1))
    }
}
