import AVFoundation

/// Pronunciation (F6). v1 chain: embedded MDD audio → system TTS. This is the
/// TTS tier (`AVSpeechSynthesizer`), which covers 99% offline and needs no
/// permission. MDD `sound://` audio is played by the WebView layer through
/// `EmbeddedAudio` (MP3/WAV/AAC natively, Ogg/Speex via `SpeexAudio`). No
/// online pronunciation API is ever used (README F6).
final class Pronunciation {
    static let shared = Pronunciation()
    private let synth = AVSpeechSynthesizer()

    /// Speak `word`, choosing en-US / zh-CN by the headword's Unicode range,
    /// at 0.9× the default rate (README §6).
    func speak(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }

        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: Self.language(for: trimmed))
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        synth.speak(utterance)
    }

    /// Pick a BCP-47 language: any CJK ideograph → zh-CN, otherwise en-US.
    static func language(for word: String) -> String {
        for scalar in word.unicodeScalars {
            switch scalar.value {
            case 0x4E00...0x9FFF, // CJK Unified Ideographs
                 0x3400...0x4DBF, // Ext A
                 0xF900...0xFAFF: // Compatibility Ideographs
                return "zh-CN"
            default:
                continue
            }
        }
        return "en-US"
    }
}
