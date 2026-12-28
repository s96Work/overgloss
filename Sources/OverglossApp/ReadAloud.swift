import Foundation
import Observation
import OverglossCore
import OverglossMac
import SwiftUI

/// Reading aloud, as the toolbar and the side panel see it. One thing at a time.
@MainActor
@Observable
final class ReadAloudModel {
    private(set) var isReading = false
    /// Why something wasn't read. Gone with the next try.
    private(set) var problem: SpeechPlan.Problem?
    @ObservationIgnored private let speaker: any Speaking
    @ObservationIgnored private var turn = 0

    init(speaker: any Speaking = SystemSpeaker()) { self.speaker = speaker }

    /// Starts, or stops what is being read.
    func toggle(_ parts: [SpeechPart]) { if isReading { stop() } else { read(parts) } }

    func read(_ parts: [SpeechPart]) {
        stop()
        let regions = [Locale.current.region?.identifier] + Locale.preferredLanguages.map { LanguageTag(bcp47: $0).region }
        let plan = SpeechPlan(parts, VoicePicker(speaker.voices(), regions: regions.compactMap(\.self)))
        problem = plan.problem
        if let problem { announce(problem.userMessage) }
        guard !plan.utterances.isEmpty else { return }
        turn += 1
        let turn = turn
        isReading = true
        speaker.speak(plan.utterances) { [weak self] in
            if self?.turn == turn { self?.isReading = false }
        }
    }

    func stop() {
        problem = nil
        turn += 1
        guard isReading else { return }
        isReading = false
        speaker.stop()
    }
}

/// The speaker button in the toolbar and the side panel. While something is read, it is a stop button.
struct ReadAloudMenu: View {
    let speech: ReadAloudModel
    /// True for the original.
    let read: (Bool) -> Void

    var body: some View {
        if speech.isReading {
            Button { speech.stop() } label: { Image(systemName: "stop.fill") }
                .help(tr("Stop reading (Esc)"))
                .accessibilityLabel(tr("Stop reading"))
        } else {
            Menu {
                Button(tr("Read Translation Aloud")) { read(false) }.keyboardShortcut("r")
                Button(tr("Read Original Aloud")) { read(true) }.keyboardShortcut("r", modifiers: [.command, .shift])
            } label: {
                Label(tr("Read aloud"), systemImage: "speaker.wave.2").labelStyle(.iconOnly)
            } primaryAction: {
                read(false)
            }
            .fixedSize()
            .help(tr("Read the translation aloud (⌘R)"))
            .accessibilityLabel(tr("Read aloud"))
        }
    }
}
