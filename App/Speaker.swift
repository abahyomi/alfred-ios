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

    // MARK: - Voces

    private static let choiceKey = "voice"

    /// La voz elegida por la persona, o nil para que Alfred use la mejor.
    static var chosenVoice: String? {
        get { UserDefaults.standard.string(forKey: choiceKey) }
        set { UserDefaults.standard.set(newValue, forKey: choiceKey) }
    }

    /// Las voces en español del dispositivo, primero las que mejor le van a Alfred.
    static var voices: [AVSpeechSynthesisVoice] {
        let language = Locale.preferredLanguages.first { $0.hasPrefix("es") } ?? "es-ES"
        func score(_ voice: AVSpeechSynthesisVoice) -> Int {
            var score = 0
            if voice.gender == .male { score += 100 }
            // Las voces Eloquence son las más robóticas.
            if !voice.identifier.contains("eloquence") { score += 50 }
            score += voice.quality.rawValue * 10
            if voice.language == language { score += 5 }
            return score
        }
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("es") }
            .sorted { (score($0), $1.name) > (score($1), $0.name) }
    }

    private static var voice: AVSpeechSynthesisVoice? {
        // La elegida puede haberse borrado en Ajustes.
        chosenVoice.flatMap(AVSpeechSynthesisVoice.init(identifier:))
            ?? voices.first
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
