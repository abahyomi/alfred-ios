import AlfredCore
import Foundation
import SherpaOnnx

/// Las voces propias de Alfred: Supertonic 3, un modelo gratuito incluido en la app que funciona sin internet.
actor NeuralVoice {
    static let shared = NeuralVoice()

    /// El modelo trae diez voces; de la 5 a la 9 son masculinas.
    static let count = 5
    private static let firstMale = 5

    private var engine: SherpaOnnxOfflineTtsWrapper?

    /// Carga el modelo por adelantado para que la primera respuesta no tarde.
    func prepare() { _ = loadedEngine() }

    /// Convierte una frase en sonido con la voz indicada, de 1 a 5.
    func speak(_ sentence: String, voice: Int) -> SpeechClip? {
        guard !Task.isCancelled, let engine = loadedEngine() else { return nil }
        let config = SherpaOnnxGenerationConfigSwift(
            speed: 1.05, sid: Self.firstMale + voice - 1, numSteps: 8, extra: ["lang": "es"])
        let audio = engine.generateWithConfig(text: sentence, config: config, callback: nil, arg: nil)
        let samples = audio.samples
        guard !samples.isEmpty else { return nil }
        return SpeechClip(text: sentence, samples: samples, sampleRate: Int(audio.sampleRate))
    }

    private func loadedEngine() -> SherpaOnnxOfflineTtsWrapper? {
        if let engine { return engine }
        guard let folder = Bundle.main.url(forResource: "Voice", withExtension: nil) else { return nil }
        func file(_ name: String) -> String { folder.appendingPathComponent(name).path }
        // La biblioteca cierra la app si falta un archivo.
        let names = ["duration_predictor.int8.onnx", "text_encoder.int8.onnx", "vector_estimator.int8.onnx",
                     "vocoder.int8.onnx", "tts.json", "unicode_indexer.bin", "voice.bin"]
        guard names.allSatisfy({ FileManager.default.fileExists(atPath: file($0)) }) else { return nil }

        let model = sherpaOnnxOfflineTtsSupertonicModelConfig(
            durationPredictor: file(names[0]), textEncoder: file(names[1]), vectorEstimator: file(names[2]),
            vocoder: file(names[3]), ttsJson: file(names[4]), unicodeIndexer: file(names[5]), voiceStyle: file(names[6]))
        var config = sherpaOnnxOfflineTtsConfig(
            model: sherpaOnnxOfflineTtsModelConfig(numThreads: 2, supertonic: model))
        let loaded = SherpaOnnxOfflineTtsWrapper(config: &config)
        guard loaded.tts != nil else { return nil }
        engine = loaded
        return loaded
    }
}
