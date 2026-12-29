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
        /// Una pregunta sobre el mundo, entera aunque la persona haya dicho «¿y cuántos años tiene?».
        case question(String)
        /// Hay que pensar con su agenda, sus tareas y el tiempo: «¿me da tiempo a ir al gimnasio?».
        case advice
        /// Busca algo concreto entre lo que tiene apuntado.
        case find(String)
        /// Algo que Alfred no puede hacer.
        case unable
    }

    /// `context` es lo último que se ha dicho, para entender «mejor a las seis». `search`, lo último que se buscó en internet.
    /// `facts`, lo que la persona le ha enseñado.
    static func meaning(of text: String, context: String, search: Exchange? = nil, facts: [Lesson]) async -> Meaning? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let rules = """
                Interpretas lo que una persona le dice en español a Alfred, su asistente de voz. No respondes: eliges qué quiere que haga. \
                Guíate por el sentido y por la conversación anterior, no por las palabras exactas: cada persona llama a las cosas a su manera. \
                Si pide varias cosas, pon una acción por cada una, como mucho cuatro. Si no, pon solo una. \
                Copia la fecha, la hora y el lugar con las palabras de la persona y no inventes nada: si falta un dato, déjalo vacío. \
                Si se apoya en lo anterior, completa lo que falta con la conversación. \
                Lo que sabes de la persona solo sirve para completar lo que ella nombra, por ejemplo la ciudad en la que vive alguien.

                Ejemplos:
                «¿con quién he quedado el viernes?»: events, when «el viernes»
                «¿se me pasa algo por hacer?»: tasks
                «¿cómo pinta el día?»: agenda, when «hoy»
                «¿salgo con chaqueta?»: weather
                «tengo médico mañana a las once»: newEvent, what «médico», when «mañana a las once»
                «que no se me pase llamar a Luis esta tarde»: reminder, what «llamar a Luis», when «esta tarde»
                «necesito estar en pie a las siete»: alarm, when «a las siete»
                «al final no voy al dentista»: delete, what «dentista»
                «lo del médico al final es a las seis»: change, what «médico», when «a las seis»
                «ya he comprado el pan»: complete, what «comprar pan»
                «¿a qué hora era lo del médico?»: find, what «médico»
                «¿me ha llegado algo al buzón?»: mail
                «¿y cuántos años tiene?», después de hablar de Messi: generalKnowledge, what «cuántos años tiene Messi»
                «¿me da tiempo a ir al gimnasio antes de la reunión?»: advice
                «organízame el día»: advice
                «¿mañana es buen día para ir a la playa?»: advice
                «estoy cansado»: smallTalk
                «escríbeme una felicitación para mi hermana»: smallTalk
                """
            let session = LanguageModelSession(instructions: rules)
            var prompt = "Frase: \(text)"
            if !context.isEmpty { prompt = "Conversación anterior:\n\(context)\n\n\(prompt)" }
            let known = notes(facts)
            if !known.isEmpty { prompt = "Lo que sabes de la persona:\n\(known)\n\n\(prompt)" }
            let options = GenerationOptions(temperature: 0)
            var result = try? await session.respond(to: prompt, generating: Interpretation.self, options: options).content
            if result == nil, !Task.isCancelled {
                // Puede que no cupiera todo: sin el contexto al menos entiende la frase.
                result = try? await LanguageModelSession(instructions: rules)
                    .respond(to: "Frase: \(text)", generating: Interpretation.self, options: options).content
            }
            guard let result else { return nil }
            return result.meaning(of: text, context: context, search: search)
        }
        #endif
        return nil
    }

    /// Carga el modelo mientras la persona habla, para que conteste antes.
    static func prepare() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability { LanguageModelSession().prewarm() }
        #endif
    }

    /// Por qué no está la inteligencia de Apple, con palabras para los ajustes. Nil si funciona.
    static var problem: String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.appleIntelligenceNotEnabled): return "Está apagada. Actívala en Ajustes, Apple Intelligence y Siri, para que Alfred te entienda mejor."
            case .unavailable(.modelNotReady): return "Se está descargando. Deja el dispositivo con wifi y cargando un rato."
            default: break
            }
        }
        #endif
        return "Este dispositivo no la tiene. Alfred te entiende con sus propias reglas."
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
        case find, change, delete, complete
        case advice, tellsFact, generalKnowledge, smallTalk, endConversation, impossible
    }

    @Generable
    struct Action {
        @Guide(description: """
            reminder: quiere que se le recuerde o apunte algo. newEvent: quiere apuntar una cita. alarm: quiere que suene una alarma. \
            alarms: pregunta qué alarmas tiene. tasks: pregunta por sus tareas. events: pregunta por sus citas. \
            agenda: pregunta cómo tiene el día. weather: el tiempo que hace o hará, también si pregunta qué ropa ponerse o si llevar paraguas. \
            mail: sus correos. whatsapp: sus mensajes. time: la hora. date: la fecha. tellsFact: cuenta algo suyo para que se recuerde siempre. \
            find: pregunta por una cosa concreta que tiene apuntada. change: cambia la fecha o la hora de algo apuntado. \
            delete: ya no quiere o ya no va a algo apuntado. complete: ya ha hecho una tarea. \
            advice: hay que pensar con sus citas, sus tareas o el tiempo para aconsejarle, comparar u organizarle el día. \
            generalKnowledge: cualquier dato del mundo o explicación. \
            smallTalk: charla, saludos, emociones, chistes, ideas, cuentas, traducir, o escribir y corregir textos. \
            endConversation: quiere terminar. impossible: pide manejar luces, aparatos u otras apps, llamar por teléfono, comprar o mandar mensajes.
            """)
        var intent: Intent
        @Guide(description: "Para reminder, newEvent, find, change, delete y complete: el asunto, sin la fecha ni la hora. Por ejemplo, «llamar a Ana». Para tellsFact: el dato con sus palabras. Para generalKnowledge: la pregunta completa")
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
            case .change: .change
            case .delete: .delete
            case .complete: .complete
            case .find, .advice, .tellsFact, .generalKnowledge, .smallTalk, .endConversation, .impossible: nil
            }
            return kind.map { PlannedAction(kind: $0, what: what, when: when, city: city) }
        }
    }

    @Guide(description: "Lo que hay que hacer, en orden. Casi siempre es una sola cosa", .count(1...4))
    var actions: [Action]

    func meaning(of text: String, context: String, search: Exchange?) -> Interpreter.Meaning {
        let said = Set(Self.words(text))
        // El modelo no puede inventarse de qué se habla: lo tiene que haber dicho alguien.
        let heard = said.union(Self.words(context))
        let planned = actions.filter { action in
            switch action.intent {
            case .change, .delete, .complete: !action.what.isEmpty && Self.isMostly(action.what, in: heard) && Self.isMostly(action.when, in: heard)
            case .reminder, .newEvent, .alarm: Self.isMostly(action.when, in: heard)
            default: true
            }
        }.compactMap(\.planned?.sentence)
        var seen: Set<String> = []
        // A veces repite la misma acción.
        if !planned.isEmpty { return .requests(planned.filter { seen.insert($0).inserted }) }
        if actions.contains(where: { $0.intent == .advice }) { return .advice }
        guard let first = actions.first else { return .question(text) }
        switch first.intent {
        case .find where !first.what.isEmpty: return .find(first.what)
        case .tellsFact:
            return !first.what.isEmpty && Self.words(first.what).allSatisfy(said.contains) ? .fact(first.what) : .chat
        case .smallTalk: return .chat
        case .endConversation: return .requests(["para"])
        case .impossible: return .unable
        case .generalKnowledge:
            // Lo que se busca sale del dispositivo: solo puede llevar palabras de esta frase o de la búsqueda anterior, no de la agenda.
            let allowed = said.union(Self.words("\(search?.question ?? "") \(search?.answer ?? "")"))
            let whole = Self.words(first.what)
            return .question(whole.count > 1 && whole.allSatisfy(allowed.contains) ? first.what : text)
        default: return .question(text)
        }
    }

    /// Admite alguna palabra distinta, como «comprar» en vez de «comprado».
    private static func isMostly(_ text: String, in known: Set<String>) -> Bool {
        let words = words(text).filter { $0.count > 2 || $0.contains(where: \.isNumber) }
        return words.filter { word in known.contains { $0 == word || (word.count > 4 && $0.hasPrefix(word.prefix(4))) } }.count * 2 >= words.count
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
#endif
