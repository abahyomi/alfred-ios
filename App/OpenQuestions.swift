import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Preguntas libres con el modelo de Apple Intelligence, que es gratuito y funciona dentro del iPhone.
/// Solo existe en iOS 26 o posterior y en modelos compatibles; en el resto devuelve nil.
enum OpenQuestions {
    static func answer(_ question: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let session = LanguageModelSession(instructions: """
                Eres Alfred, un asistente personal de voz. Responde en español, en dos o tres frases y sin \
                listas ni formato. No tienes internet: si no sabes algo o depende de datos actuales, dilo.
                """)
            return try? await session.respond(to: question).content
        }
        #endif
        return nil
    }
}
