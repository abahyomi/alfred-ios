import AVFoundation
import Speech

/// Convierte la voz en texto y termina sola tras un silencio.
/// Todo su estado se usa desde el hilo principal; solo el bloque del micrófono corre en el hilo de audio.
@MainActor
final class SpeechListener {
    var onPartial: (String) -> Void = { _ in }
    var onFinish: (String) -> Void = { _ in }

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var silence: Task<Void, Never>?
    private var text = ""
    /// Descarta los avisos que lleguen tarde de una escucha anterior.
    private var session = 0

    func start() async throws {
        cancel()
        let current = session
        guard await Self.requestSpeechPermission() else {
            throw AssistantError("No tengo permiso para reconocer tu voz. Actívalo en Ajustes, Apps, Alfred.")
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            throw AssistantError("No tengo permiso para usar el micrófono. Actívalo en Ajustes, Apps, Alfred.")
        }
        // Se pudo cancelar mientras se pedían los permisos.
        guard current == session else { return }

        guard let recognizer = SFSpeechRecognizer(locale: Self.spanish), recognizer.isAvailable else {
            throw AssistantError("El reconocimiento de voz no está disponible ahora. Puedes escribirme la pregunta.")
        }
        do {
            try listen(with: recognizer)
        } catch {
            cancel()
            throw AssistantError("No he podido abrir el micrófono. Cierra otras apps que lo usen e inténtalo de nuevo.")
        }
    }

    /// Da por terminada la frase y entrega lo entendido.
    func finish() {
        let result = text
        cancel()
        onFinish(result)
    }

    func cancel() {
        session += 1
        silence?.cancel()
        recognition?.cancel()
        request?.endAudio()
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        recognition = nil
        request = nil
        text = ""
    }

    private func listen(with recognizer: SFSpeechRecognizer) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker])
        try audio.setActive(true, options: .notifyOthersOnDeactivation)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Con el idioma descargado, la voz no sale del iPhone.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request

        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AssistantError("Sin micrófono") }
        Self.installTap(on: engine.inputNode, format: format, feeding: request)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            throw error
        }

        let current = session
        recognition = Self.recognize(request, with: recognizer) { [weak self] heard, isDone in
            Task { @MainActor in self?.received(heard, isDone: isDone, session: current) }
        }
        waitForSilence(seconds: 6)
    }

    private func received(_ heard: String?, isDone: Bool, session: Int) {
        guard session == self.session else { return }
        if let heard, !heard.isEmpty {
            text = heard
            onPartial(heard)
            waitForSilence(seconds: 1.6)
        }
        if isDone { finish() }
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

    /// El español del iPhone si es uno de sus idiomas; si no, el de España.
    private nonisolated static var spanish: Locale {
        let supported = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier(.bcp47) })
        let preferred = Locale.preferredLanguages.first { $0.hasPrefix("es") && supported.contains($0) }
        return Locale(identifier: preferred ?? "es-ES")
    }

    private nonisolated static func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private nonisolated static func installTap(
        on node: AVAudioInputNode, format: AVAudioFormat, feeding request: SFSpeechAudioBufferRecognitionRequest
    ) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
    }

    private nonisolated static func recognize(
        _ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer,
        update: @escaping @Sendable (String?, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            update(result?.bestTranscription.formattedString, error != nil || result?.isFinal == true)
        }
    }
}
