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
        var parts: [String] = []
        if let previous { parts.append("Pregunta anterior: \(previous.question)\nTu respuesta: \(previous.answer.prefix(300))") }
        parts.append(notes(facts))
        if !Interpreter.hasApple {
            // El modelo propio es pequeño y de memoria se inventaría cosas: solo lee lo encontrado.
            guard let context, !context.isEmpty else { return nil }
            let text = await own("Información de Wikipedia:\n\(context.prefix(3500))\n\nPregunta: \(question)", instructions: """
                Responde en una o dos frases solo con la información que te doy. Si la respuesta no está en ella, contesta únicamente: NO ESTÁ.
                """)
            return text?.uppercased().contains("NO ESTÁ") == true ? nil : text
        }
        if let context, !context.isEmpty { parts.append("Información de Wikipedia:\n\(context)") }
        return await respond(to: question, with: parts, instructions: """
            Responde en dos o tres frases. Si te doy información, básate en ella solo si responde a la pregunta. Si no sabes algo o depende \
            de datos actuales, dilo.
            """)
    }

    /// Charlar, dar ideas, escribir un texto, traducir. `talk` es lo que se acaba de hablar.
    static func chat(_ text: String, talk: String, facts: [Lesson]) async -> String? {
        await respond(to: text, with: [notes(facts), talk.isEmpty ? "" : "Lo que acabáis de hablar:\n\(talk)"], instructions: """
            Sigue la conversación con naturalidad, simpatía y brevedad. Si te cuenta cómo está o cómo le ha ido, créele, ponte en su lugar \
            y dile algo amable. Si te pide un texto, una idea, un cálculo o una traducción, dáselo entero. \
            No digas que has hecho algo en su agenda ni en sus aparatos, porque aquí solo conversas.
            """)
    }

    /// Piensa sobre la agenda, las tareas y el tiempo de la persona: «¿me da tiempo a ir al gimnasio?», «organízame el día».
    static func advise(_ question: String, agenda: String, talk: String, facts: [Lesson]) async -> String? {
        await respond(to: question, with: ["Los datos de la persona:\n\(agenda)", notes(facts), talk.isEmpty ? "" : "Lo que acabáis de hablar:\n\(talk)"], instructions: """
            La persona te pide consejo sobre su día. Piensa con sus datos y contesta primero a lo que pregunta, en tres o cuatro frases, \
            nombrando las horas y las cosas que cuentan. Usa solo esos datos: no inventes citas, tareas ni horas. Si falta un dato para decidir, dilo. \
            No digas que has apuntado o cambiado nada.
            """, needsParts: true)
    }

    private static func notes(_ facts: [Lesson]) -> String {
        let known = Interpreter.notes(facts)
        return known.isEmpty ? "" : "Lo que la persona te ha enseñado, por si viene al caso:\n\(known)"
    }

    private static let role = "Eres Alfred, un asistente personal de voz. Hablas de tú y respondes en español, sin listas ni formato, porque se lee en voz alta."

    /// Con el modelo propio de Alfred, si se ha descargado.
    private static func own(_ prompt: String, instructions: String) async -> String? {
        let reply = await OwnMind.shared.respond(to: MindRequest(system: "\(role) \(instructions)", prompt: prompt))
        let text = reply?.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    private static func respond(to question: String, with parts: [String], instructions: String, needsParts: Bool = false) async -> String? {
        let given = parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), Interpreter.hasApple {
            // Si con todo no puede, porque no cabe o por prudencia, lo intenta solo con la pregunta.
            for prompt in given.isEmpty ? [question] : ["\(given)\n\nPregunta: \(question)", "Pregunta: \(question)"].prefix(needsParts ? 1 : 2) {
                if Task.isCancelled { return nil }
                if let text = try? await LanguageModelSession(instructions: "\(role) \(instructions)").respond(to: prompt).content, !text.isEmpty {
                    return text.replacingOccurrences(of: "*", with: "")
                }
            }
            return nil
        }
        #endif
        guard var text = await own("\(given)\n\nLa persona dice: \(question)", instructions: instructions) else { return nil }
        // A veces repite la pregunta antes de contestar.
        if text.hasPrefix(question), text.count > question.count + 20 {
            text = text.dropFirst(question.count).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }
}
