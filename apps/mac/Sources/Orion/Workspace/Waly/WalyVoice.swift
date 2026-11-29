import AVFAudio
import Foundation

/// Optional: Waly reads its bubble or pill aloud with the Mac's built-in voice.
/// Off by default (Settings → Waly).
enum WalyVoice {
    static let defaultsKey = "waly.speakReplies"
    @MainActor private static let synthesizer = AVSpeechSynthesizer()

    @MainActor static var isEnabled: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }

    @MainActor static func speak(_ text: String) {
        guard isEnabled else { return }
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    /// Silences Waly at once (before the microphone opens, or on esc).
    @MainActor static func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
