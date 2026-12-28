import AlfredCore
import AVFoundation
import SherpaOnnx

/// El oído propio de Alfred: el Zipformer en español de Kroko, incluido en la app. A diferencia del reconocimiento de Apple,
/// sigue funcionando en segundo plano y nunca usa internet.
final class Ear: @unchecked Sendable {
    /// Todo lo de dentro se usa solo en esta cola.
    private let queue = DispatchQueue(label: "alfred.oido", qos: .userInitiated)
    private var recognizer: SherpaOnnxRecognizer?
    private var gate = SoundGate(sampleRate: Ear.rate)
    private var isForName = false
    private var last = ""
    /// Nil cuando no está escuchando.
    private var onText: (@Sendable (String) -> Void)?

    private static let rate = 16_000
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Ear.rate), channels: 1, interleaved: false)!
    /// Solo lo usa el hilo que entrega el sonido.
    private var converter: AVAudioConverter?

    static let isAvailable = files != nil

    /// Carga el modelo por adelantado: tarda alrededor de un segundo.
    func prepare() { queue.async { _ = self.loaded() } }

    /// `forName`: cada frase empieza de cero hasta que se llame a `awake`.
    func start(forName: Bool, onText: @escaping @Sendable (String) -> Void) {
        queue.async {
            self.gate = SoundGate(sampleRate: Self.rate)
            self.isForName = forName
            self.onText = onText
            self.restart()
        }
    }

    func stop() { queue.async { self.onText = nil } }

    /// El nombre ya se ha oído: a partir de aquí la frase no se corta.
    func awake() { queue.async { self.isForName = false } }

    /// Entrega las últimas palabras, que el modelo retiene hasta oír algo después.
    func flush() async -> String {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.onText != nil, let recognizer = self.loaded() else { return continuation.resume(returning: "") }
                self.feed([Float](repeating: 0, count: Self.rate * 6 / 5), to: recognizer)
                continuation.resume(returning: recognizer.getResult().text)
            }
        }
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        guard let samples = resampled(buffer), !samples.isEmpty else { return }
        queue.async { self.listen(to: samples) }
    }

    private func listen(to samples: [Float]) {
        guard let onText, let recognizer = loaded() else { return }
        for chunk in gate.pass(samples) { feed(chunk, to: recognizer) }
        let text = recognizer.getResult().text
        if text != last {
            last = text
            onText(text)
        }
        if isForName, gate.hasJustClosed || recognizer.isEndpoint() { restart() }
    }

    private func feed(_ samples: [Float], to recognizer: SherpaOnnxRecognizer) {
        recognizer.acceptWaveform(samples: samples, sampleRate: Self.rate)
        while recognizer.isReady() { recognizer.decode() }
    }

    private func restart() {
        recognizer?.reset()
        last = ""
    }

    private func loaded() -> SherpaOnnxRecognizer? {
        if let recognizer { return recognizer }
        guard let files = Self.files else { return nil }
        let model = sherpaOnnxOnlineModelConfig(
            tokens: files[3], transducer: sherpaOnnxOnlineTransducerModelConfig(encoder: files[0], decoder: files[1], joiner: files[2]))
        var config = sherpaOnnxOnlineRecognizerConfig(
            featConfig: sherpaOnnxFeatureConfig(), modelConfig: model, enableEndpoint: true,
            rule1MinTrailingSilence: 2.4, rule2MinTrailingSilence: 1.4, rule3MinUtteranceLength: 20)
        recognizer = SherpaOnnxRecognizer(config: &config)
        return recognizer
    }

    /// El micrófono cambia de formato al conectar unos auriculares, y la biblioteca cierra la app si le cambia la frecuencia.
    private func resampled(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var isDelivered = false
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = isDelivered ? .noDataNow : .haveData
            defer { isDelivered = true }
            return isDelivered ? nil : buffer
        }
        guard let data = output.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }

    /// Las rutas de los archivos, solo si están todos: la biblioteca cierra la app si falta alguno.
    private static let files: [String]? = {
        guard let folder = Bundle.main.url(forResource: "Voice", withExtension: nil)?.appendingPathComponent("oido") else { return nil }
        let paths = ["encoder.onnx", "decoder.onnx", "joiner.onnx", "tokens.txt"].map { folder.appendingPathComponent($0).path }
        return paths.allSatisfy(FileManager.default.fileExists(atPath:)) ? paths : nil
    }()
}
