@preconcurrency import AVFAudio
import Foundation
import OverglossCore

/// Reads text aloud. Tests use another one that only takes notes.
@MainActor
public protocol Speaking: AnyObject {
    func voices() -> [SpeechVoice]
    /// Ends what is being read. `finished` is called once, when the last text was read or stopped.
    func speak(_ utterances: [SpeechPlan.Utterance], finished: @escaping @MainActor () -> Void)
    func stop()
}

/// The system's speech synthesizer, on this Mac. `VoicePicker` decides which voices may be used.
@MainActor
public final class SystemSpeaker: NSObject, Speaking {
    private var synthesizer: AVSpeechSynthesizer?
    /// Held until the end, so that each can be told from the next.
    private var waiting: [AVSpeechUtterance] = []
    private var finished: (@MainActor () -> Void)?

    public override init() {}

    public func voices() -> [SpeechVoice] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            let quality: SpeechVoice.Quality =
                switch voice.quality {
                case .premium: .premium
                case .enhanced: .enhanced
                default: .basic
                }
            return SpeechVoice(
                id: voice.identifier, name: voice.name, language: LanguageTag(bcp47: voice.language), quality: quality,
                isNovelty: voice.voiceTraits.contains(.isNoveltyVoice), isPersonal: voice.voiceTraits.contains(.isPersonalVoice))
        }
    }

    public func speak(_ utterances: [SpeechPlan.Utterance], finished: @escaping @MainActor () -> Void) {
        stop()
        // A new one each time: what the old one still has to say about its end can't be mixed up then.
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        self.synthesizer = synthesizer
        self.finished = finished
        waiting = utterances.map { item in
            let utterance = AVSpeechUtterance(string: item.text)
            utterance.voice = AVSpeechSynthesisVoice(identifier: item.voice.id)
            utterance.postUtteranceDelay = 0.15
            return utterance
        }
        guard !waiting.isEmpty else { return end() }
        for utterance in waiting { synthesizer.speak(utterance) }
    }

    public func stop() {
        synthesizer?.stopSpeaking(at: .immediate)
        end()
    }

    private func end() {
        synthesizer = nil
        waiting = []
        let finished = finished
        self.finished = nil
        finished?()
    }

    private func ended(_ utterance: AVSpeechUtterance) {
        guard let last = waiting.last, last === utterance else { return }
        end()
    }
}

extension SystemSpeaker: AVSpeechSynthesizerDelegate {
    // The system calls these on a thread of its own. The utterance itself goes along, not only its address:
    // a new one could get the address of an old one that is gone, and would seem to have ended at once.
    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        nonisolated(unsafe) let utterance = utterance
        Task { @MainActor in self.ended(utterance) }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        nonisolated(unsafe) let utterance = utterance
        Task { @MainActor in self.ended(utterance) }
    }
}
