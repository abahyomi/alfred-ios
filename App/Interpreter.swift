import AlfredCore
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Entiende frases libres con el modelo de Apple Intelligence, que es gratuito y no saca nada del dispositivo.
/// Donde no existe, con el modelo propio de Alfred, si se ha descargado.
/// Las convierte en peticiones que `CommandParser` conoce. Devuelve nil si no hay ninguno.
enum Interpreter {
    /// `context` es lo último que se ha dicho, para entender «mejor a las seis». `search`, lo último que se buscó en internet.
    /// `facts`, lo que la persona le ha enseñado. `open`, la parte de `context` que puede salir del dispositivo.
    static func meaning(of text: String, context: String, open: String = "", search: Exchange? = nil, facts: [Lesson]) async -> Meaning? {
        let found = search.map { "\($0.question) \($0.answer)" } ?? ""
        if await CloudMind.shared.isReady, let instructions = await OwnMind.instructions,
           let reply = await CloudMind.shared.respond(to: CloudRequest(phrase: text, context: open, instructions: instructions)),
           let actions = CloudRequest.actions(in: reply) {
            return MeaningAction.meaning(of: actions, text: text, context: context, search: found)
        }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), hasApple {
            let rules = """
                Interpretas lo que una persona le dice en español a Alfred, su asistente de voz. No respondes: eliges qué quiere que haga. \
                Guíate por el sentido y por la conversación anterior, no por las palabras exactas: cada persona llama a las cosas a su manera. \
                Si pide varias cosas, pon una acción por cada una, como mucho cuatro. Si no, pon solo una. \
                Copia la fecha, la hora y el lugar con las palabras de la persona y no inventes nada: si falta un dato, déjalo vacío. \
                Si se apoya en lo anterior, completa lo que falta con la conversación. \
                Lo anterior ya está hecho: si la frase habla de otra cosa, no lo repitas. \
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
                «¿eres capaz de hacer cosas distintas?»: help
                «estoy cansado»: smallTalk
                «escríbeme una felicitación para mi hermana»: smallTalk
                """
            let session = LanguageModelSession(instructions: rules)
            var prompt = "Frase: \(text)"
            if !context.isEmpty { prompt = "Conversación anterior, ya atendida:\n\(context)\n\n\(prompt)" }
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
            return MeaningAction.meaning(of: result.actions.map(\.plain), text: text, context: context, search: found)
        }
        #endif
        guard let request = await OwnMind.understanding(text, context: context, facts: notes(facts)),
              let reply = await OwnMind.shared.respond(to: request), let actions = MindRequest.actions(in: reply) else { return nil }
        return MeaningAction.meaning(of: actions, text: text, context: context, search: found)
    }

    /// Carga el modelo mientras la persona habla, para que conteste antes.
    static func prepare() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), hasApple { return LanguageModelSession().prewarm() }
        #endif
        Task { @MainActor in OwnMind.shared.prepare() }
    }

    /// La inteligencia de Apple está lista para usarse. Las pruebas pueden apagarla.
    static var hasApple: Bool {
        #if canImport(FoundationModels)
        guard ProcessInfo.processInfo.environment["SIN_APPLE"] == nil else { return false }
        if #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    /// Este dispositivo no puede tener la inteligencia de Apple, ni encendiéndola.
    static var isUnsupported: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            #if targetEnvironment(simulator)
            return !hasApple
            #else
            if case .unavailable(.deviceNotEligible) = SystemLanguageModel.default.availability { return true }
            return false
            #endif
        }
        #endif
        return true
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
        case advice, tellsFact, generalKnowledge, smallTalk, help, endConversation, impossible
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
            help: pregunta por Alfred, qué sabe hacer o si puede hacer algo. endConversation: quiere terminar. impossible: pide manejar luces, aparatos u otras apps, llamar por teléfono, comprar o mandar mensajes.
            """)
        var intent: Intent
        @Guide(description: "Para reminder, newEvent, find, change, delete y complete: el asunto, sin la fecha ni la hora. Por ejemplo, «llamar a Ana». Para tellsFact: el dato con sus palabras. Para generalKnowledge: la pregunta completa")
        var what: String
        @Guide(description: "La fecha y la hora con las palabras de la persona. Por ejemplo, «mañana a las cinco»")
        var when: String
        @Guide(description: "Solo para weather: la ciudad")
        var city: String

        /// Con los nombres de meaning.json, que comparten el modelo propio y Windows.
        var plain: MeaningAction {
            let name = switch intent {
            case .generalKnowledge: "knowledge"
            case .smallTalk: "chat"
            case .endConversation: "end"
            default: String(describing: intent)
            }
            return MeaningAction(intent: name, what: what, when: when, city: city)
        }
    }

    @Guide(description: "Lo que hay que hacer, en orden. Casi siempre es una sola cosa", .count(1...4))
    var actions: [Action]
}
#endif
