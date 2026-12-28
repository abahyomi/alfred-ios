import AVFoundation

/// Lee las respuestas en voz alta con las voces del iPhone.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    /// Avisa de cada palabra justo antes de decirla.
    var onWord: (String) -> Void = { _ in }
    var onFinish: () -> Void = {}

    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        stop()
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        try? audio.setActive(true)

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice
        current = utterance
        synthesizer.speak(utterance)
    }

    func stop() {
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// La voz en español de mejor calidad que haya descargada.
    private static var voice: AVSpeechSynthesisVoice? {
        let language = Locale.preferredLanguages.first { $0.hasPrefix("es") } ?? "es-ES"
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == language }
            .max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "es-ES")
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance
    ) {
        let word = (utterance.speechString as NSString).substring(with: range)
        let speaking = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let current, ObjectIdentifier(current) == speaking else { return }
            onWord(word)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finished = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let current, ObjectIdentifier(current) == finished else { return }
            self.current = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            onFinish()
        }
    }
}
