import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Preguntas libres con el modelo de Apple Intelligence, que es gratuito y funciona dentro del iPhone.
/// Solo existe en iOS 26 o posterior y en modelos compatibles; en el resto devuelve nil.
enum OpenQuestions {
    /// `context` es lo que se ha encontrado en internet, si hay algo.
    static func answer(_ question: String, context: String?) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let session = LanguageModelSession(instructions: """
                Eres Alfred, un asistente personal de voz. Responde en español, en dos o tres frases y sin \
                listas ni formato. Si te doy información, básate en ella solo si responde a la pregunta. Si no sabes algo o depende \
                de datos actuales, dilo.
                """)
            let prompt = context.map { "Pregunta: \(question)\n\nInformación de Wikipedia: \($0)" } ?? question
            return try? await session.respond(to: prompt).content
        }
        #endif
        return nil
    }
}
