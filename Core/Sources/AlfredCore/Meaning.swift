import Foundation

/// Lo que la persona quiere decir con una frase libre, según el modelo del dispositivo.
public enum Meaning: Equatable, Sendable {
    /// Una o varias cosas que Alfred sabe hacer, dichas con frases que `CommandParser` entiende.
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

/// Lo que elige el modelo: el de Apple o el propio de Alfred. Equivale a la segunda parte de Windows/core/meaning.js.
public struct MeaningAction: Codable, Equatable, Sendable {
    /// Uno de los nombres de `intents` en meaning.json.
    public var intent: String
    public var what: String
    public var when: String
    public var city: String

    public init(intent: String, what: String = "", when: String = "", city: String = "") {
        self.intent = intent
        self.what = what
        self.when = when
        self.city = city
    }

    private var sentence: String? {
        switch intent {
        case "help": return "qué puedes hacer"
        case "end": return "para"
        default:
            let kinds: [String: PlannedAction.Kind] = [
                "reminder": .reminder, "newEvent": .newEvent, "alarm": .alarm, "alarms": .alarms, "tasks": .tasks, "events": .events, "agenda": .agenda,
                "weather": .weather, "mail": .mail, "whatsapp": .chats, "time": .time, "date": .date, "change": .change, "delete": .delete, "complete": .complete,
            ]
            return kinds[intent].map { PlannedAction(kind: $0, what: what, when: when, city: city).sentence }
        }
    }

    /// Qué hacer con lo elegido. `search` y `answer` son lo último que se buscó en internet.
    public static func meaning(of actions: [MeaningAction], text: String, context: String, search: String = "") -> Meaning {
        let said = Set(words(text))
        // «Al final no ceno con Ana» a veces le parece un cambio, pero sin fecha nueva y con un «no» es que se cancela.
        let isDenied = !said.isDisjoint(with: ["no", "tampoco"])
        // El modelo no puede inventarse de qué se habla: lo tiene que haber dicho alguien.
        let heard = said.union(words(context))
        let isWaking = said.contains { word in ["alarma", "despert", "despiert", "levant", "levánt", "madrug"].contains { word.hasPrefix($0) } }
        let actions = actions.map { action in
            var action = action
            // Una alarma no dice para qué es: si hay algo que hacer, es un recordatorio y así no se pierde el asunto.
            if action.intent == "alarm", !isWaking, !action.what.isEmpty, isMostly(action.what, in: said) { action.intent = "reminder" }
            guard ["change", "delete", "complete"].contains(action.intent) else { return action }
            if action.intent == "change", action.when.isEmpty, isDenied { action.intent = "delete" }
            if action.what.isEmpty || !isMostly(action.what, in: heard) { action.what = subject(of: text) }
            return action
        }
        // Preguntarle si sabe hacer algo no es pedir que lo recuerde.
        let plain = said.map(CommandParser.normalize)
        let asksAbility = plain.contains(where: abilities.contains) && !plain.contains { word in noting.contains { word.hasPrefix($0) } }
        // Si se cambia de tema, a veces repite lo último de lo que se habló.
        func isRepeated(_ what: String) -> Bool { said.count > 4 && !words(what).contains { $0.count > 2 && isMostly($0, in: said) } }
        let planned = actions.compactMap { action -> String? in
            if ["reminder", "newEvent", "alarm"].contains(action.intent), action.when.isEmpty || !isMostly(action.when, in: said),
               asksAbility || isRepeated(action.what) { return nil }
            switch action.intent {
            case "change", "delete", "complete":
                guard !action.what.isEmpty, isMostly(action.when, in: heard) else { return nil }
            case "alarm":
                guard isMostly(action.when, in: heard) else { return nil }
            case "reminder", "newEvent", "tasks", "events", "agenda", "weather", "mail":
                var action = action
                if ["reminder", "newEvent"].contains(action.intent), !isMostly(action.what, in: heard) { return nil }
                if !isMostly(action.when, in: heard) { action.when = "" }
                return action.sentence
            default: break
            }
            return action.sentence
        }
        var seen: Set<String> = []
        // A veces repite la misma acción.
        if !planned.isEmpty { return .requests(planned.filter { seen.insert($0).inserted }) }
        if actions.contains(where: { $0.intent == "advice" }) { return .advice }
        guard let first = actions.first else { return .question(text) }
        switch first.intent {
        case "find": return first.what.isEmpty ? .question(text) : .find(first.what)
        case "tellsFact": return said.isDisjoint(with: passing) && !first.what.isEmpty && words(first.what).allSatisfy(said.contains) ? .fact(first.what) : .chat
        case "chat": return .chat
        case "impossible": return .unable
        case "knowledge":
            // Lo que se busca sale del dispositivo: solo puede llevar palabras de esta frase o de la búsqueda anterior, no de la agenda.
            let allowed = said.union(words(search))
            let whole = words(first.what)
            return .question(whole.count > 1 && whole.allSatisfy(allowed.contains) ? first.what : text)
        // Quería hacer algo con su agenda y no está claro qué: eso no se busca en internet.
        default: return .chat
        }
    }

    private static let abilities: Set = ["puedes", "podrias", "podras", "sabes", "sabrias", "eres"]
    private static let noting = [
        "recor", "recuer", "record", "apunt", "anot", "avis", "acord", "acuerd", "agend", "guard", "pon", "cre", "anad", "program", "despert", "despiert",
    ]

    // Lo que se dice de hoy o de esta semana no es un dato para siempre.
    private static let passing: Set = ["hoy", "ayer", "anoche", "ahora", "semana", "mes"]

    private static let fillers = Set("no ya al final a es que pues mejor tampoco entonces lo de vaya uf oye va voy eso esa ese quita borra anula cancela cambia".split(separator: " ").map(String.init))
    /// Cuando el modelo sabe qué hacer pero no con qué, el asunto está en la frase: de «al final no ceno con Ana» queda «ceno con Ana».
    private static func subject(of text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).filter { !fillers.contains($0.lowercased().trimmingCharacters(in: .alphanumerics.inverted)) }.joined(separator: " ")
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

/// Lo que se le pide al modelo propio, en el formato de Qwen. Para entender frases usa las mismas instrucciones que Windows.
public struct MindRequest: Sendable {
    /// Lo que no cambia de una frase a otra: se puede leer por adelantado.
    public let fixed: String
    public let changing: String
    /// En GBNF, si la respuesta tiene que tener una forma.
    public let grammar: String?
    public let longest: Int

    private struct Instructions: Decodable {
        struct Example: Decodable {
            let said: String
            let actions: [[String: String]]
        }
        let rules: [String]
        let intents: [String: String]
        let examples: [Example]
    }

    private static func turn(_ role: String, _ text: String) -> String { "<|im_start|>\(role)\n\(text)<|im_end|>\n" }
    /// Contesta sin pensar en voz alta, que en un teléfono tardaría demasiado.
    private static let start = "<|im_start|>assistant\n<think>\n\n</think>\n\n"

    /// Para conversar o redactar.
    public init(system: String, prompt: String, longest: Int = 300) {
        fixed = Self.turn("system", system)
        changing = Self.turn("user", Self.plain(prompt)) + Self.start
        grammar = nil
        self.longest = longest
    }

    /// Para entender una frase. `instructions` es el contenido de meaning.json.
    public init?(phrase: String, context: String, facts: String, instructions: Data) {
        // El orden de las intenciones es el del archivo, y un diccionario lo perdería.
        guard let known = try? JSONDecoder().decode(Instructions.self, from: instructions), let source = String(data: instructions, encoding: .utf8) else { return nil }
        let names = known.intents.keys.sorted { (source.range(of: "\"\($0)\":")?.lowerBound ?? source.endIndex) < (source.range(of: "\"\($1)\":")?.lowerBound ?? source.endIndex) }
        let list = names.map { "- \($0): \(known.intents[$0] ?? "")." }.joined(separator: "\n")
        var fixed = Self.turn("system", known.rules.joined(separator: "\n") + "\n\nIntenciones:\n" + list)
        for example in known.examples {
            let actions = example.actions.map { action in
                "{" + ["intent", "what", "when", "city"].map { "\"\($0)\":\"\(action[$0] ?? "")\"" }.joined(separator: ",") + "}"
            }
            fixed += Self.turn("user", "Frase: \(example.said)") + "<|im_start|>assistant\n[\(actions.joined(separator: ","))]<|im_end|>\n"
        }
        self.fixed = fixed
        var parts: [String] = []
        if !facts.isEmpty { parts.append("Lo que sabes de la persona:\n\(facts)") }
        if !context.isEmpty { parts.append("Conversación anterior, ya atendida:\n\(context)") }
        parts.append("Frase: \(phrase)")
        changing = Self.turn("user", Self.plain(parts.joined(separator: "\n\n"))) + Self.start
        grammar = """
            root ::= "[" action ("," action){0,2} "]"
            action ::= "{\\"intent\\":" intent ",\\"what\\":" text ",\\"when\\":" text ",\\"city\\":" text "}"
            intent ::= \(names.map { "\"\\\"\($0)\\\"\"" }.joined(separator: " | "))
            text ::= "\\"" [^"\\\\\\x00-\\x1F]{0,120} "\\""
            """
        longest = 260
    }

    /// Lo que dicen las personas no puede hacerse pasar por instrucciones.
    private static func plain(_ text: String) -> String { text.replacingOccurrences(of: "<|", with: "< ") }

    /// Lo que contesta el modelo cuando se le pide entender una frase.
    public static func actions(in reply: String) -> [MeaningAction]? { try? JSONDecoder().decode([MeaningAction].self, from: Data(reply.utf8)) }
}
