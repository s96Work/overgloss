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
    private let router: EngineRouter
    private let cache: TranslationCache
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
        let output: AsyncStream<JobSnapshot>.Continuation
        var task: Task<Void, Never>?
        /// The OCR lines of each picture.
        var lines: [[TextLine]] = []
        var readingFailed = false
        /// Some text belongs to an app the user never wants translated.
        var hasExcludedText = false
        var readingDone = false
        var nextID = 0
        let started = ContinuousClock.now
    }

    /// An engine that gives no sign of life for `patience` counts as failed. Start value.
    public init(
        recognizer: any TextRecognizing, grouper: BlockGrouper, resolver: LanguageResolver,
        router: EngineRouter, cache: TranslationCache = TranslationCache(),
        log: any DiagnosticLogging = NoLog(), patience: Duration = .seconds(60)
    ) {
        self.recognizer = recognizer
        self.grouper = grouper
        self.resolver = resolver
        self.router = router
        self.cache = cache
        self.log = log
        self.patience = patience
    }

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
    public func translateAgain(
        preferences: LanguagePreferences, correction: SourceCorrection? = nil
    ) -> AsyncStream<JobSnapshot> {
        let images = job?.snapshot.images ?? []
        let lines = job?.lines ?? []
        let corrections = (job?.corrections ?? []) + (correction.map { [$0] } ?? [])
        if job?.readingDone != true, !images.isEmpty {
            // Interrupted while reading, so there is no complete text to reuse.
            return begin(preferences: preferences, corrections: corrections) { coordinator, generation in
                await coordinator.captureAndRead(generation) { images }
            }
        }
        return begin(preferences: preferences, corrections: corrections) { coordinator, generation in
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
        preferences: LanguagePreferences, corrections: [SourceCorrection],
        _ work: @escaping @Sendable (TranslationCoordinator, Int) async -> Void
    ) -> AsyncStream<JobSnapshot> {
        cancel()
        generation += 1
        let number = generation
        let (stream, output) = AsyncStream.makeStream(of: JobSnapshot.self)
        job = Job(
            snapshot: JobSnapshot(generation: number, target: preferences.target),
            preferences: preferences, corrections: corrections, output: output)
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
                    job?.lines[image].removeAll { line in
                        batch.replacedBoxes.contains { $0.overlaps(line.box) }
                    }
                    job?.lines[image] += batch.added
                    await regroup(number, image: image)
                    await translateWaiting(number, in: &group)
                case .failure:
                    job?.readingFailed = true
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
        let lines = batch.added.map { line in
            var line = line
            if line.colors == nil { line.colors = ColorSampler.colors(of: line.box, in: image.source) }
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
            for correction in job.corrections where block.source.language == correction.from {
                block.source = LanguageGuess(language: correction.to, confidence: 1, origin: .user)
            }
            let staysOriginal =
                !Translatable.isWorthTranslating(block.text) || (hasKnownText && Self.isStray(block))
                || block.source.language?.isSameLanguage(as: job.preferences.target) == true
            if !staysOriginal, state.status != .original, state.block.source.language == block.source.language {
                return BlockState(block: block, status: state.status)
            }
            // A new ID, so that a late result for the old guess can't land here.
            if inProgress.contains(block.id) {
                block.id = job.nextID
                job.nextID += 1
            }
            return BlockState(block: block, status: staysOriginal ? .original : .waiting)
        }
    }

    /// One letter of no known language: most likely an icon that was misread.
    private static func isStray(_ block: TextBlock) -> Bool {
        block.source.language == nil && ScriptProfile(block.text).letters == 1
    }

    // MARK: - Translating

    /// The engine's results, ending in a failure when none came for a long time. Closing the overlay
    /// always works, but nobody should have to guess that a silent engine is stuck.
    private nonisolated static func results(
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

    private func translate(_ number: Int, _ request: TranslationJob) async {
        let route = await router.route(from: request.source, to: request.target)
        guard isCurrent(number) else { return }
        guard case .engine(let id) = route, let engine = router.engine(id) else {
            fail(number, request.segments.map(\.id), with: Self.error(for: route, request))
            return
        }

        func key(_ text: String) -> TranslationCache.Key {
            TranslationCache.Key(
                text: text, source: request.source, target: request.target, engine: id,
                engineVersion: engine.version)
        }
        var open: [Int: String] = [:]
        for segment in request.segments {
            if let known = await cache.value(for: key(segment.text)) {
                accept(number, segment.id, .translated(known, id))
            } else {
                open[segment.id] = segment.text
            }
        }
        let remaining = request.segments.filter { open[$0.id] != nil }
        guard !remaining.isEmpty, isCurrent(number) else { return }

        var failure = OverglossError.engineFailed
        do {
            let job = TranslationJob(source: request.source, target: request.target, segments: remaining)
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
                    && Placeholders.survive(from: original, in: result.text)
                guard isUsable else {
                    fail(number, [result.id], with: .badResponse)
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
        guard isCurrent(number) else { return }
        fail(number, remaining.map(\.id).filter { open[$0] != nil }, with: failure)
    }

    private static func error(for route: Route, _ request: TranslationJob) -> OverglossError {
        guard let source = request.source else { return .unknownSource }
        if case .offerDownload = route { return .pairNotDownloaded(from: source, to: request.target) }
        return .unsupportedPair(from: source, to: request.target)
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
            if hasExcludedText { return .empty(.appExcluded) }
            return !snapshot.images.isEmpty && snapshot.images.allSatisfy(\.isSolidBlack)
                ? .failed(.protectedContent) : .empty(.noText)
        }
        let hasProblem = readingFailed || blocks.contains { $0.error != nil }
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
