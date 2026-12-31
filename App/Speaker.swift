import AlfredCore
import AVFoundation

/// Lee las respuestas en voz alta con una voz propia de Alfred o con una del sistema.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    var onMouth: (MouthShape) -> Void = { _ in }
    var onFinish: () -> Void = {}

    /// Con el micrófono abierto para escuchar en segundo plano, hablar no puede cerrarlo.
    var keepsMicrophone = false

    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var player: AVAudioPlayer?
    private var speech: Task<Void, Never>?
    private var mouthMovement: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        stop()
        if keepsMicrophone {
            try? SpeechListener.shareSound(ducking: true)
        } else {
            let audio = AVAudioSession.sharedInstance()
            try? audio.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try? audio.setActive(true)
        }

        switch Self.choice {
        case .alfred(let number):
            speech = Task {
                guard await speakWithOwnVoice(text, voice: number) else { return }
                finished()
            }
        case .system(let identifier):
            speakWithSystemVoice(text, identifier: identifier)
        }
    }

    func stop() {
        speech?.cancel()
        mouthMovement?.cancel()
        player?.stop()
        player = nil
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
        onMouth(.closed)
    }

    private func finished() {
        mouthMovement?.cancel()
        onMouth(.closed)
        if keepsMicrophone {
            try? SpeechListener.shareSound(ducking: false)
        } else {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        onFinish()
    }

    // MARK: - Voz propia

    /// Devuelve `false` si se interrumpe o si otra voz toma el relevo.
    private func speakWithOwnVoice(_ text: String, voice: Int) async -> Bool {
        let sentences = SpokenText.sentences(in: text)
        func clip(_ index: Int) -> Task<SpeechClip?, Never>? {
            guard sentences.indices.contains(index) else { return nil }
            return Task.detached(priority: .userInitiated) {
                await NeuralVoice.shared.speak(sentences[index], voice: voice)
            }
        }
        var next = clip(0)
        for index in sentences.indices {
            let ready = await next?.value
            guard !Task.isCancelled else { return false }
            guard let ready else {
                #if DEBUG
                if ProcessInfo.processInfo.environment["VOZ_ESTRICTA"] != nil { fatalError("La voz propia no funciona") }
                #endif
                speakWithSystemVoice(sentences[index...].joined(separator: " "), identifier: nil)
                return false
            }
            // La frase siguiente se prepara mientras suena esta.
            next = clip(index + 1)
            await play(ready)
            guard !Task.isCancelled else {
                next?.cancel()
                return false
            }
        }
        return true
    }

    private func play(_ clip: SpeechClip) async {
        guard let player = try? AVAudioPlayer(data: clip.wav), player.play() else { return }
        self.player = player
        while player.isPlaying, !Task.isCancelled {
            onMouth(clip.mouth(at: player.currentTime))
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: - Voces del sistema

    private func speakWithSystemVoice(_ text: String, identifier: String?) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = identifier.flatMap(AVSpeechSynthesisVoice.init(identifier:))
            ?? Self.systemVoices.first
            ?? AVSpeechSynthesisVoice(language: "es-ES")
        current = utterance
        synthesizer.speak(utterance)
    }

    private func moveMouth(saying word: String) {
        mouthMovement?.cancel()
        mouthMovement = Task {
            for shape in MouthShape.shapes(for: word) {
                onMouth(shape)
                try? await Task.sleep(for: .milliseconds(95))
                guard !Task.isCancelled else { return }
            }
            onMouth(.closed)
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance
    ) {
        let word = (utterance.speechString as NSString).substring(with: range)
        let speaking = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let current, ObjectIdentifier(current) == speaking else { return }
            moveMouth(saying: word)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let ended = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let current, ObjectIdentifier(current) == ended else { return }
            self.current = nil
            finished()
        }
    }

    // MARK: - Elección

    enum Voice: Hashable {
        case alfred(Int)
        case system(String)
    }

    /// Las versiones anteriores usaban "voice"; así todas empiezan con la voz nueva de Alfred.
    private static let choiceKey = "alfredVoice"

    static var choice: Voice {
        get {
            guard let saved = UserDefaults.standard.string(forKey: choiceKey) else { return .alfred(NeuralVoice.main) }
            if let number = Int(saved) { return .alfred(number) }
            return .system(saved)
        }
        set {
            let saved = switch newValue {
            case .alfred(let number): String(number)
            case .system(let identifier): identifier
            }
            UserDefaults.standard.set(saved, forKey: choiceKey)
        }
    }

    /// Las voces en español del dispositivo, primero las que mejor le van a Alfred.
    static var systemVoices: [AVSpeechSynthesisVoice] {
        func score(_ voice: AVSpeechSynthesisVoice) -> Int {
            // Las voces Eloquence son las más robóticas.
            (voice.gender == .male ? 100 : 0) + (voice.identifier.contains("eloquence") ? 0 : 50) + voice.quality.rawValue * 10
        }
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("es") }
            .sorted { (score($0), $1.name) > (score($1), $0.name) }
    }
}
