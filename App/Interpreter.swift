import AlfredCore
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Entiende frases libres con el modelo de Apple Intelligence, que es gratuito y no saca nada del dispositivo.
/// Las convierte en peticiones que `CommandParser` conoce. Devuelve nil si no hay modelo.
enum Interpreter {
    enum Meaning {
        /// Una o varias cosas que Alfred sabe hacer.
        case requests([String])
        /// Un dato que la persona le cuenta para que lo recuerde.
        case fact(String)
        /// Conversación sin más: no hay nada que buscar.
        case chat
        /// Una pregunta sobre el mundo.
        case question
        /// Algo que Alfred no puede hacer.
        case unable
    }

    /// `context` es lo último que se ha dicho, para entender «mejor a las seis». `facts`, lo que la persona le ha enseñado.
    static func meaning(of text: String, context: String, facts: [Lesson]) async -> Meaning? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let session = LanguageModelSession(instructions: """
                Clasificas lo que una persona le dice en español a Alfred, su asistente de voz. No respondes a la pregunta. \
                Si pide varias cosas, o si lo que necesita se consigue juntando varias, pon una acción por cada una, como mucho cuatro. \
                Copia la fecha, la hora y el lugar con las mismas palabras de la persona y no inventes nada: si falta un dato, déjalo vacío. \
                Lo que sabes de la persona solo sirve para completar lo que ella nombra, por ejemplo la ciudad en la que vive alguien.
                """)
            var prompt = "Frase: \(text)"
            if !context.isEmpty { prompt = "Conversación anterior:\n\(context)\n\n\(prompt)" }
            let known = notes(facts)
            if !known.isEmpty { prompt = "Lo que sabes de la persona:\n\(known)\n\n\(prompt)" }
            guard let result = try? await session.respond(
                to: prompt, generating: Interpretation.self, options: GenerationOptions(temperature: 0)
            ).content else { return nil }
            return result.meaning(of: text)
        }
        #endif
        return nil
    }

    /// Los datos aprendidos, sin pasarse de lo que cabe en el modelo.
    static func notes(_ facts: [Lesson]) -> String {
        var text = ""
        for fact in facts.reversed() where fact.kind == .fact {
            let line = "- La persona dice: \(fact.text)\n"
            guard text.count + line.count < 1500 else { break }
            text += line
        }
        return text
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct Interpretation {
    @Generable
    enum Intent {
        case reminder, newEvent, alarm, alarms, tasks, events, agenda, weather, mail, whatsapp, time, date
        case tellsFact, generalKnowledge, smallTalk, endConversation, impossible
    }

    @Generable
    struct Action {
        @Guide(description: """
            reminder: quiere que se le recuerde o apunte algo. newEvent: quiere apuntar una cita. alarm: quiere que suene una alarma. \
            alarms: pregunta qué alarmas tiene. tasks: pregunta por sus tareas. events: pregunta por sus citas. \
            agenda: pregunta cómo tiene el día. weather: el tiempo que hace o hará, también si pregunta qué ropa ponerse o si llevar paraguas. \
            mail: sus correos. whatsapp: sus mensajes. time: la hora. date: la fecha. tellsFact: cuenta algo suyo para que se recuerde siempre. \
            generalKnowledge: cualquier dato del mundo, consejos o explicaciones. smallTalk: charla, saludos, emociones, chistes o textos inventados. \
            endConversation: quiere terminar. impossible: pide manejar luces, aparatos u otras apps, llamar por teléfono, comprar o mandar mensajes.
            """)
        var intent: Intent
        @Guide(description: "Para reminder y newEvent: el asunto, sin la fecha ni la hora. Por ejemplo, «llamar a Ana». Para tellsFact: el dato con sus palabras")
        var what: String
        @Guide(description: "La fecha y la hora con las palabras de la persona. Por ejemplo, «mañana a las cinco»")
        var when: String
        @Guide(description: "Solo para weather: la ciudad")
        var city: String

        var planned: PlannedAction? {
            let kind: PlannedAction.Kind? = switch intent {
            case .reminder: .reminder
            case .newEvent: .newEvent
            case .alarm: .alarm
            case .alarms: .alarms
            case .tasks: .tasks
            case .events: .events
            case .agenda: .agenda
            case .weather: .weather
            case .mail: .mail
            case .whatsapp: .chats
            case .time: .time
            case .date: .date
            case .tellsFact, .generalKnowledge, .smallTalk, .endConversation, .impossible: nil
            }
            return kind.map { PlannedAction(kind: $0, what: what, when: when, city: city) }
        }
    }

    @Guide(description: "Lo que hay que hacer, en orden. Casi siempre es una sola cosa", .count(1...4))
    var actions: [Action]

    func meaning(of text: String) -> Interpreter.Meaning {
        let planned = actions.compactMap(\.planned?.sentence)
        var seen: Set<String> = []
        // El modelo a veces repite la misma acción.
        if !planned.isEmpty { return .requests(planned.filter { seen.insert($0).inserted }) }
        switch actions.first?.intent {
        case .tellsFact:
            // Solo si son palabras de la persona: el modelo no puede inventarse un dato.
            let fact = actions[0].what
            let said = Set(Self.words(text))
            return !fact.isEmpty && Self.words(fact).allSatisfy(said.contains) ? .fact(fact) : .chat
        case .smallTalk: return .chat
        case .endConversation: return .requests(["para"])
        case .impossible: return .unable
        default: return .question
        }
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
#endif
