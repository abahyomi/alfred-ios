import AlfredCore
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Preguntas libres con el modelo de Apple Intelligence, que es gratuito y funciona dentro del iPhone.
/// Solo existe en iOS 26 o posterior y en modelos compatibles; en el resto devuelve nil.
enum OpenQuestions {
    /// `context` es lo que se ha encontrado en internet, si hay algo.
    static func answer(_ question: String, context: String?, after previous: Exchange?, facts: [Lesson] = []) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let session = LanguageModelSession(instructions: """
                Eres Alfred, un asistente personal de voz. Responde en español, en dos o tres frases y sin \
                listas ni formato. Si te doy información, básate en ella solo si responde a la pregunta. Si no sabes algo o depende \
                de datos actuales, dilo.
                """)
            var prompt = "Pregunta: \(question)"
            if let previous { prompt += "\n\nPregunta anterior: \(previous.question)\nTu respuesta: \(previous.answer.prefix(300))" }
            let known = Interpreter.notes(facts)
            if !known.isEmpty { prompt += "\n\nLo que la persona te ha enseñado, por si viene al caso:\n\(known)" }
            if let context, !context.isEmpty { prompt += "\n\nInformación de Wikipedia:\n\(context)" }
            return try? await session.respond(to: prompt).content
        }
        #endif
        return nil
    }
}
