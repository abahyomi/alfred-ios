import AlfredCore
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Entiende frases libres con el modelo de Apple Intelligence, que es gratuito y no saca nada del dispositivo.
/// Devuelve la misma petición dicha de una forma que `CommandParser` conoce, o nil si no hay modelo.
enum Interpreter {
    enum Meaning {
        case request(String)
        /// Conversación sin más: no hay nada que buscar.
        case chat
    }

    /// `context` es lo último que se ha dicho, para entender «mejor a las seis».
    static func meaning(of text: String, context: String) async -> Meaning? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let session = LanguageModelSession(instructions: """
                Clasificas lo que una persona le dice en español a Alfred, su asistente de voz. No respondes a la pregunta. \
                Copia la fecha, la hora y el lugar con las mismas palabras de la persona y no inventes nada: si falta un dato, déjalo vacío.
                """)
            let prompt = context.isEmpty ? "Frase: \(text)" : "Conversación anterior:\n\(context)\n\nFrase: \(text)"
            guard let result = try? await session.respond(
                to: prompt, generating: Interpretation.self, options: GenerationOptions(temperature: 0)
            ).content else { return nil }
            return result.meaning(of: text)
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct Interpretation {
    @Generable
    enum Intent {
        case reminder, tasks, events, agenda, weather, generalKnowledge, smallTalk, endConversation
    }

    @Guide(description: """
        reminder: quiere que se le recuerde o apunte algo. tasks: pregunta por sus tareas. events: pregunta por sus citas. \
        agenda: pregunta cómo tiene el día. weather: el tiempo que hace o hará. generalKnowledge: cualquier dato del mundo. \
        smallTalk: charla, saludos o emociones. endConversation: quiere terminar.
        """)
    var intent: Intent
    @Guide(description: "Solo para reminder: qué hay que recordar, sin la fecha ni la hora. Por ejemplo, «llamar a Ana»")
    var errand: String
    @Guide(description: "La fecha y la hora con las palabras de la persona. Por ejemplo, «mañana a las cinco»")
    var when: String
    @Guide(description: "Solo para weather: la ciudad")
    var city: String

    func meaning(of text: String) -> Interpreter.Meaning {
        switch intent {
        case .reminder: .request("recuérdame \(errand) \(when)")
        case .tasks: .request("mis tareas \(when)")
        case .events: .request("mis eventos \(when)")
        case .agenda: .request("mi agenda resumen \(when)")
        case .weather: .request("qué tiempo hace \(when)\(city.isEmpty ? "" : " en \(city)")")
        case .generalKnowledge: .request("")
        case .smallTalk: .chat
        case .endConversation: .request("para")
        }
    }
}
#endif
