import Foundation
import AVFoundation

/// Mouth seam for the rehearsal coach: anything that can deliver an
/// intervention and be silenced on demand. The pacing policy decides WHAT to
/// say; the announcer decides HOW it is delivered.
///
/// Swappable implementations:
///   - `TaktVoiceCoachAnnouncer` — on-device AVSpeechSynthesizer (this file)
///   - TaktHapticCoachAnnouncer — taps + banner for silent venues
///   - TaktOpenClawCoachAnnouncer — ElevenLabs voice for the premium tier
protocol TaktCoachAnnouncing: Sendable {
    /// Speak (or otherwise deliver) an intervention. Replaces anything queued.
    func announce(_ intervention: TaktCoachIntervention)
    /// Stop all current and queued output immediately (engine stopped / slide jump).
    func hush()
}

/// On-device voice output. Zero network, zero cost, works in airplane mode.
/// Utterances are prefixed at a calm, slightly-slow rate so the coach sounds
/// like a coach, not an alarm.
final class TaktVoiceCoachAnnouncer: TaktCoachAnnouncing, @unchecked Sendable {
    private let synthesizer = AVSpeechSynthesizer()
    private let lock = NSLock()

    func announce(_ intervention: TaktCoachIntervention) {
        let text = TaktCoachPhrases.phrase(for: intervention)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier)
            ?? AVSpeechSynthesisVoice(language: "en-US")
        // Slightly under the default rate: corrections land better unhurried.
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        // Mix with the rehearsal audio session instead of ducking it hard.
        utterance.prefersAssistiveTechnologySettings = false

        lock.lock()
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
        lock.unlock()
    }

    func hush() {
        lock.lock()
        synthesizer.stopSpeaking(at: .immediate)
        lock.unlock()
    }
}
