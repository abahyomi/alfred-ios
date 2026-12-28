import AlfredCore
import AVFoundation
import Speech

/// Escucha el micrófono: espera a oír «Alfred» o recoge directamente una pregunta,
/// y termina sola tras un silencio.
@MainActor
final class SpeechListener {
    enum Mode {
        /// Atento solo al nombre.
        case name
        /// Recoge lo que se diga y espera lo que haga falta.
        case conversation
    }

    /// Se ha oído el nombre.
    var onName: () -> Void = {}
    var onPartial: (String) -> Void = { _ in }
    /// Lo que se ha preguntado; vacío si no se ha dicho nada.
    var onFinish: (String) -> Void = { _ in }
    /// Otra app o un cambio de auriculares ha cortado el micrófono. `true` si ya se puede volver a abrir.
    var onInterruption: (Bool) -> Void = { _ in }

    private let engine = AVAudioEngine()
    private let feed = AudioFeed()
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var silence: Task<Void, Never>?
    private var renewal: Task<Void, Never>?

    private var mode = Mode.conversation
    /// Ya se está recogiendo la pregunta.
    private var isAwake = false
    private var text = ""
    private var failures = 0
    /// Descarta los avisos que lleguen tarde de una escucha anterior.
    private var round = 0

    init() { observeInterruptions() }

    /// Devuelve `false` si se canceló mientras se pedían los permisos.
    func start(_ mode: Mode) async throws -> Bool {
        cancel()
        self.mode = mode
        #if DEBUG
        if startSimulation() { return true }
        #endif
        let current = round
        guard await Self.requestSpeechPermission() else {
            throw AssistantError("No tengo permiso para reconocer tu voz. Actívalo en Ajustes, Apps, Alfred.")
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            throw AssistantError("No tengo permiso para usar el micrófono. Actívalo en Ajustes, Apps, Alfred.")
        }
        guard current == round else { return false }

        guard let recognizer = Self.spanishRecognizer(onDevice: mode == .name) else {
            throw AssistantError(mode == .name
                ? "Este dispositivo no puede esperar mi nombre sin conexión. Toca el micrófono para hablarme."
                : "El reconocimiento de voz no está disponible ahora. Puedes escribirme la pregunta.")
        }
        self.recognizer = recognizer
        do {
            try openMicrophone()
        } catch {
            cancel()
            throw AssistantError("No he podido abrir el micrófono. Cierra otras apps que lo usen e inténtalo de nuevo.")
        }
        isAwake = mode == .conversation
        listen()
        return true
    }

    /// Da por terminada la frase y entrega lo entendido.
    func finish() {
        let result = text
        cancel()
        onFinish(result)
    }

    func cancel() {
        round += 1
        silence?.cancel()
        renewal?.cancel()
        feed.send(to: nil)
        recognition?.cancel()
        recognition = nil
        if isMicrophoneOpen {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            isMicrophoneOpen = false
        }
        isAwake = false
        text = ""
        failures = 0
    }

    // MARK: - Micrófono

    private var isMicrophoneOpen = false

    private func openMicrophone() throws {
        let audio = AVAudioSession.sharedInstance()
        // Mientras espera su nombre no debe bajar la música que esté sonando.
        try audio.setCategory(.playAndRecord, mode: .default,
                              options: [mode == .name ? .mixWithOthers : .duckOthers, .defaultToSpeaker])
        try audio.setActive(true)

        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AssistantError("Sin micrófono") }
        Self.installTap(on: engine.inputNode, format: format, feeding: feed)
        isMicrophoneOpen = true
        engine.prepare()
        try engine.start()
    }

    private func observeInterruptions() {
        let center = NotificationCenter.default
        center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let hasEnded = raw == AVAudioSession.InterruptionType.ended.rawValue
            MainActor.assumeIsolated { self?.interrupted(canResume: hasEnded) }
        }
        center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isMicrophoneOpen, !self.engine.isRunning else { return }
                self.interrupted(canResume: true)
            }
        }
    }

    private func interrupted(canResume: Bool) {
        cancel()
        onInterruption(canResume)
    }

    // MARK: - Reconocimiento

    /// Abre una ronda de reconocimiento sin cortar el micrófono.
    private func listen() {
        guard let recognizer else { return }
        round += 1
        recognition?.cancel()
        let current = round
        let started = Date()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.contextualStrings = ["Alfred"]
        // Esperando el nombre se oye todo lo que se dice cerca: nunca debe salir del iPhone.
        request.requiresOnDeviceRecognition = mode == .name || recognizer.supportsOnDeviceRecognition
        feed.send(to: request)
        recognition = Self.recognize(request, with: recognizer) { [weak self] heard, isDone in
            Task { @MainActor in
                self?.received(heard, isDone: isDone, round: current, started: started)
            }
        }
        // Una ronda no puede durar más de un minuto.
        if text.isEmpty { renew(after: 50) }
    }

    private func received(_ heard: String?, isDone: Bool, round: Int, started: Date) {
        guard round == self.round else { return }
        if let heard, !heard.isEmpty { understood(heard) }
        guard isDone, round == self.round else { return }

        if isAwake, !text.isEmpty {
            finish()
        } else {
            // Terminó sin nada útil: se sigue escuchando, con calma si falla una y otra vez.
            failures = started.timeIntervalSinceNow < -3 ? 0 : failures + 1
            renew(after: failures < 4 ? 0.2 : 5)
        }
    }

    private func understood(_ heard: String) {
        let command = mode == .name ? WakeWord.command(in: heard) : nil
        var hasChanged = false
        if !isAwake {
            guard command != nil else { return }
            isAwake = true
            hasChanged = true
            onName()
        }
        // Tras una pausa el reconocimiento puede empezar de cero, ya sin el nombre.
        let newText = command ?? heard
        hasChanged = hasChanged || newText != text
        guard hasChanged else { return }
        renewal?.cancel()
        text = newText
        onPartial(newText)
        // Tras "recuérdame que..." se espera más: la frase no ha terminado.
        waitForSilence(seconds: newText.isEmpty || CommandParser.seemsUnfinished(newText) ? 3.5 : 1.6)
    }

    private func renew(after seconds: Double) {
        renewal?.cancel()
        renewal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.listen()
        }
    }

    private func waitForSilence(seconds: Double) {
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    // MARK: - Fuera del hilo principal

    /// Prefiere el español del iPhone y, si hace falta, otro que funcione sin conexión.
    private nonisolated static func spanishRecognizer(onDevice: Bool) -> SFSpeechRecognizer? {
        let preferred = Locale.preferredLanguages.filter { $0.hasPrefix("es") }
        let recognizers = (preferred + ["es-ES", "es-MX", "es-US"])
            .compactMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }
        return recognizers.first { $0.supportsOnDeviceRecognition }
            ?? (onDevice ? nil : recognizers.first { $0.isAvailable })
    }

    private nonisolated static func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private nonisolated static func installTap(on node: AVAudioInputNode, format: AVAudioFormat, feeding feed: AudioFeed) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in feed.append(buffer) }
    }

    private nonisolated static func recognize(
        _ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer,
        update: @escaping @Sendable (String?, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            update(result?.bestTranscription.formattedString, error != nil || result?.isFinal == true)
        }
    }

    // MARK: - Pruebas

    #if DEBUG
    private var simulatedPhrases = ProcessInfo.processInfo.environment["FRASES_SIMULADAS"]?.components(separatedBy: "|")

    /// El simulador no oye: las pruebas entregan cada frase palabra a palabra, como haría el reconocimiento.
    private func startSimulation() -> Bool {
        guard let phrases = simulatedPhrases else { return false }
        let phrase = phrases.first ?? ""
        simulatedPhrases = Array(phrases.dropFirst())
        isAwake = mode == .conversation
        let current = round
        Task {
            var heard = ""
            for word in phrase.split(separator: " ") {
                try? await Task.sleep(for: .seconds(1))
                heard += heard.isEmpty ? String(word) : " \(word)"
                received(heard, isDone: false, round: current, started: Date())
            }
        }
        return true
    }
    #endif
}

/// Lleva el sonido del hilo de audio a la ronda de reconocimiento en curso.
private final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func send(to newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        lock.withLock {
            request?.endAudio()
            request = newRequest
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { request?.append(buffer) }
    }
}
