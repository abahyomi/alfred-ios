import AlfredCore
import Foundation
import SherpaOnnx

/// Las voces propias de Alfred: modelos gratuitos incluidos en la app que funcionan sin internet.
actor NeuralVoice {
    static let shared = NeuralVoice()

    /// La voz de Alfred, basada en "davefx" de Piper. Las de 1 a 5 son de Supertonic 3.
    static let main = 0
    static let others = 1...5
    /// Supertonic trae diez voces; de la 5 a la 9 son masculinas.
    private static let firstMale = 5

    private var piper: SherpaOnnxOfflineTtsWrapper?
    private var supertonic: SherpaOnnxOfflineTtsWrapper?

    /// Carga el modelo por adelantado para que la primera respuesta no tarde.
    func prepare(voice: Int) { _ = voice == Self.main ? loadedPiper() : loadedSupertonic() }

    /// Convierte una frase en sonido con la voz indicada.
    func speak(_ sentence: String, voice: Int) -> SpeechClip? {
        guard !Task.isCancelled else { return nil }
        return voice == Self.main ? speakWithPiper(sentence) : speakWithSupertonic(sentence, voice: voice)
    }

    // MARK: - Voz de Alfred

    private func speakWithPiper(_ sentence: String) -> SpeechClip? {
        let phonemes = Phonemes.spanish(sentence).unicodeScalars.map { Int32($0.value) }
        guard !phonemes.isEmpty, let engine = loadedPiper() else { return nil }
        let config = SherpaOnnxGenerationConfigSwift(silenceScale: 0.35, phonemeCodepoints: [phonemes])
        let audio = engine.generateWithConfig(text: sentence, config: config, callback: nil, arg: nil)
        let rate = Int(audio.sampleRate)
        let samples = VoiceTone.soften(audio.samples, sampleRate: rate)
        guard !samples.isEmpty else { return nil }
        return SpeechClip(text: sentence, samples: samples, sampleRate: rate)
    }

    private func loadedPiper() -> SherpaOnnxOfflineTtsWrapper? {
        if let piper { return piper }
        guard let files = Self.files(["alfred/voz.onnx", "alfred/tokens.txt"]) else { return nil }
        let model = sherpaOnnxOfflineTtsVitsModelConfig(
            model: files[0], tokens: files[1], noiseScale: 0.5, noiseScaleW: 0.65, lengthScale: 1.15)
        var config = sherpaOnnxOfflineTtsConfig(model: sherpaOnnxOfflineTtsModelConfig(vits: model, numThreads: 2))
        piper = Self.load(&config)
        return piper
    }

    // MARK: - Supertonic

    private func speakWithSupertonic(_ sentence: String, voice: Int) -> SpeechClip? {
        guard let engine = loadedSupertonic() else { return nil }
        let config = SherpaOnnxGenerationConfigSwift(
            speed: 1.05, sid: Self.firstMale + voice - 1, numSteps: 8, extra: ["lang": "es"])
        let audio = engine.generateWithConfig(text: sentence, config: config, callback: nil, arg: nil)
        let samples = audio.samples
        guard !samples.isEmpty else { return nil }
        return SpeechClip(text: sentence, samples: samples, sampleRate: Int(audio.sampleRate))
    }

    private func loadedSupertonic() -> SherpaOnnxOfflineTtsWrapper? {
        if let supertonic { return supertonic }
        guard let files = Self.files([
            "duration_predictor.int8.onnx", "text_encoder.int8.onnx", "vector_estimator.int8.onnx",
            "vocoder.int8.onnx", "tts.json", "unicode_indexer.bin", "voice.bin",
        ]) else { return nil }
        let model = sherpaOnnxOfflineTtsSupertonicModelConfig(
            durationPredictor: files[0], textEncoder: files[1], vectorEstimator: files[2],
            vocoder: files[3], ttsJson: files[4], unicodeIndexer: files[5], voiceStyle: files[6])
        var config = sherpaOnnxOfflineTtsConfig(
            model: sherpaOnnxOfflineTtsModelConfig(numThreads: 2, supertonic: model))
        supertonic = Self.load(&config)
        return supertonic
    }

    // MARK: - Modelos

    /// Las rutas de los archivos, solo si están todos: la biblioteca cierra la app si falta alguno.
    private static func files(_ names: [String]) -> [String]? {
        guard let folder = Bundle.main.url(forResource: "Voice", withExtension: nil) else { return nil }
        let paths = names.map { folder.appendingPathComponent($0).path }
        return paths.allSatisfy(FileManager.default.fileExists(atPath:)) ? paths : nil
    }

    private static func load(_ config: inout SherpaOnnxOfflineTtsConfig) -> SherpaOnnxOfflineTtsWrapper? {
        let engine = SherpaOnnxOfflineTtsWrapper(config: &config)
        return engine.tts == nil ? nil : engine
    }
}
