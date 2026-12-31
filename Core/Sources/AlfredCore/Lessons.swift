import Foundation

/// Algo que la persona le ha enseñado a Alfred hablando. Equivale a Windows/core/lessons.js.
public struct Lesson: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// "Mi madre se llama Ana".
        case fact
        /// "Cuando diga modo trabajo, dime mis eventos".
        case order
    }

    public let id: String
    public let kind: Kind
    /// Solo en las órdenes: lo que dice la persona.
    public var trigger: String
    /// El dato, o lo que hay que hacer.
    public var text: String
    public var isDeleted: Bool
    public var changedAt: Date

    public init(id: String = UUID().uuidString.lowercased(), kind: Kind, trigger: String = "", text: String, isDeleted: Bool = false, changedAt: Date = .distantPast) {
        self.id = id
        self.kind = kind
        self.trigger = trigger
        self.text = text
        self.isDeleted = isDeleted
        self.changedAt = changedAt
    }
}

/// Lo que la persona quiere hacer con lo aprendido.
public enum LessonRequest: Equatable, Sendable {
    /// Sin `isSure` no ha pedido que lo aprenda, solo lo ha contado: "mi madre se llama Ana".
    case fact(String, isSure: Bool)
    /// `trigger` es "eso" cuando habla de lo que acaba de decir. Sin `action` falta decir qué hacer.
    case order(trigger: String, action: String)
    /// "¿Qué has aprendido?"
    case list
    /// Vacío, lo último: "olvida eso".
    case forget(String)
    case forgetAll
    /// Quiere enseñarle algo, pero no ha dicho qué, o pregunta cómo se hace.
    case howTo
}

/// Un paso de una orden aprendida.
public enum LessonStep: Equatable, Sendable {
    case say(String)
    /// Una petición que Alfred sabe atender.
    case ask(String)
    /// No sabe hacerlo.
    case unknown(String)
    /// Borrar o cambiar algo, o terminar la conversación: no se aprende.
    case forbidden(String)
}

/// Entiende lo que se le enseña y lo encuentra después. Todo ocurre en el dispositivo.
public struct Lessons {
    let parser: CommandParser

    public init(parser: CommandParser = CommandParser()) { self.parser = parser }

    /// Una palabra y si detrás había una coma o dos puntos.
    private struct Piece { let raw: String; let key: String; let pauses: Bool }

    private static let marks = CharacterSet(charactersIn: ".,;:!¡?¿\"“”()«»")

    private static func pieces(_ text: String) -> [Piece] {
        text.split(whereSeparator: \.isWhitespace).compactMap { part in
            let raw = part.trimmingCharacters(in: marks)
            guard !raw.isEmpty else { return nil }
            return Piece(raw: raw, key: CommandParser.normalize(raw), pauses: part.last.map { ",;:".contains($0) } ?? false)
        }
    }

    private static func join(_ pieces: some Sequence<Piece>) -> String {
        var text = ""
        for piece in pieces { text += piece.raw + (piece.pauses ? ", " : " ") }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
    }

    private static func has(_ keys: [String], _ phrase: String) -> Bool {
        " \(keys.joined(separator: " ")) ".contains(" \(phrase) ")
    }

    private static func drop(_ phrases: [String], from pieces: inout [Piece]) -> Bool {
        for phrase in phrases {
            let keys = phrase.split(separator: " ").map(String.init)
            if pieces.map(\.key).starts(with: keys) {
                pieces.removeFirst(keys.count)
                return true
            }
        }
        return false
    }

    // MARK: - Entender lo que enseña

    private static let courtesies = ["oye", "hola", "alfred", "alfredo", "por favor", "vale", "bueno", "pues", "mira", "y", "ahora"]
    private static let teaching = [
        "quiero que aprendas", "quiero que sepas", "quiero que memorices", "tienes que aprender", "tienes que saber", "debes saber",
        "para que lo sepas", "que sepas", "ten en cuenta", "aprendete", "aprende", "memoriza", "te enseno",
    ]
    /// También sirven para pedir recordatorios.
    private static let remembering = ["recuerda", "acuerdate de", "no olvides", "no te olvides de"]
    private static let conditions = ["cada vez que", "siempre que", "cuando", "si"]
    /// Lo que puede ir antes de «cuando diga…».
    private static let wishes = ["quiero que", "me gustaria que", "necesito que", "a partir de ahora", "que"]
    private static let sayings: Set = ["diga", "digo", "pida", "pido", "pregunte", "pregunto", "mencione", "oigas", "escuches"]
    /// Con esto se le pregunta a Alfred si sabe hacer algo.
    private static let able: Set = ["puedes", "podrias", "podras", "sabes", "sabrias", "capaz", "capacidad", "vas"]
    private static let statives: Set = [
        "es", "son", "era", "llama", "llaman", "llamo", "vive", "viven", "vivo", "gusta", "gustan", "encanta", "encantan", "trabaja", "trabajo",
        "tiene", "tienen", "soy", "nacio", "naci", "estudia", "odio", "prefiero", "cumple", "cumplo", "significa", "esta", "estan",
    ]
    private static let anniversaries: Set = ["cumpleanos", "cumple", "aniversario", "santo", "nacio", "naci"]

    public func request(in text: String) -> LessonRequest? {
        var pieces = Self.pieces(text)
        while pieces.count > 1, Self.drop(Self.courtesies, from: &pieces) {}
        while pieces.count > 1, let last = pieces.last?.key, ["alfred", "alfredo", "gracias", "favor", "vale"].contains(last) {
            pieces.removeLast()
            if last == "favor", pieces.last?.key == "por" { pieces.removeLast() }
        }
        let keys = pieces.map(\.key)
        guard let first = keys.first else { return nil }

        if keys.count < 9, ["has aprendido", "te he ensenado", "sabes de mi", "sabes sobre mi", "recuerdas de mi"].contains(where: { Self.has(keys, $0) }),
           ["que", "cuantas", "dime", "cuentame", "ensename", "lo"].contains(first) || keys.starts(with: ["todo", "lo"]) { return .list }
        if keys.count < 8, keys.contains("ensenarte"), ["puedo", "como", "podria", "quiero"].contains(first) { return .howTo }
        // «¿Puedes aprender cosas nuevas?» pregunta por él; «¿puedes aprender que…?» ya le enseña algo.
        if let learn = keys.firstIndex(where: { $0 == "aprender" || $0 == "aprendes" }), keys.count < 16,
           !["recuerdame", "avisame", "apunta", "apuntame"].contains(first), keys[learn] == "aprendes" || keys[..<learn].contains(where: Self.able.contains) {
            guard keys.dropFirst(learn + 1).first == "que" else { return .howTo }
            pieces.replaceSubrange(0...learn, with: [Piece(raw: "aprende", key: "aprende", pauses: false)])
        }

        if ["olvida", "olvidate", "desaprende"].contains(first) {
            pieces.removeFirst()
            if keys.contains("todo"), keys.count < 9 { return .forgetAll }
            while Self.drop(["de lo de", "lo de", "la orden", "el dato", "de", "que", "eso", "esto", "lo que te he dicho"], from: &pieces) {}
            return .forget(Self.join(pieces))
        }

        let isTeaching = Self.drop(Self.teaching, from: &pieces)
        if isTeaching {
            _ = Self.drop(["esto", "una cosa", "algo nuevo", "cosas nuevas", "algo"], from: &pieces)
            _ = Self.drop(["que"], from: &pieces)
            // "Aprende a cocinar"
            if pieces.count < 2 || pieces[0].key == "a" { return .howTo }
        }
        if let order = order(pieces, isTeaching: isTeaching) { return order }
        if isTeaching {
            return meaning(pieces) ?? .fact(Self.capital(Self.join(pieces)), isSure: true)
        }

        let isRemembering = Self.drop(Self.remembering, from: &pieces)
        if isRemembering, !Self.drop(["que"], from: &pieces) { return nil }
        guard isFact(pieces, original: text, isRemembering: isRemembering) else { return nil }
        return .fact(Self.capital(Self.join(pieces)), isSure: isRemembering)
    }

    private static let corrections = [
        "me refiero a", "me referia a", "queria decir", "quiero decir", "lo que quiero es", "lo que queria es", "lo que queria era", "te he pedido", "te estoy pidiendo",
        "te pregunto por", "te preguntaba por", "te he preguntado por",
    ]

    /// "No, me refiero a mis citas": lo que la persona quería de verdad. Devuelve nil si no está corrigiendo a Alfred.
    public func correction(in text: String) -> String? {
        var pieces = Self.pieces(text)
        while pieces.count > 1, Self.drop(["no", "que no", "alfred", "oye", "eso no", "perdona", "yo", "pero"], from: &pieces) {}
        guard Self.drop(Self.corrections, from: &pieces) else { return nil }
        // "Que me digas la hora", pero no "qué hora es".
        if pieces.count > 1, pieces[0].raw.lowercased() == "que" { pieces.removeFirst() }
        return pieces.isEmpty ? nil : Self.imperative(pieces)
    }

    /// "Mi madre se llama Ana": algo que es así siempre, y no una pregunta ni algo que recordar un día.
    private func isFact(_ pieces: [Piece], original: String, isRemembering: Bool) -> Bool {
        let keys = pieces.map(\.key)
        guard keys.count > 1, !original.contains("?"), let verb = keys.firstIndex(where: Self.statives.contains), verb < keys.count - 1,
              !["que", "quien", "cual", "como", "cuando", "donde", "cuanto", "tengo"].contains(keys[0]) else { return false }
        if Set(keys).isDisjoint(with: Self.anniversaries) {
            var words = ReminderPhrases.simplify(pieces.map { .init(raw: $0.raw, key: $0.key) })
            if parser.extractDate(from: &words).date != nil { return false }
        }
        if isRemembering { return true }
        let opens = ["mi", "mis", "soy", "vivo", "odio", "prefiero"].contains(keys[0])
            || ["me llamo", "me gusta", "me gustan", "me encanta", "me encantan"].contains(keys.prefix(2).joined(separator: " "))
        guard opens, case .question = parser.parse(original) else { return false }
        return true
    }

    /// "Modo trabajo significa dime mis eventos".
    private func meaning(_ pieces: [Piece]) -> LessonRequest? {
        for (index, piece) in pieces.enumerated() where index > 0 && index < pieces.count - 1 {
            let isPhrase = piece.key == "quiere" && pieces[index + 1].key == "decir"
            guard isPhrase || piece.key == "significa" else { continue }
            let action = Self.imperative(Array(pieces[(index + (isPhrase ? 2 : 1))...]))
            let steps = steps(of: action)
            guard !steps.isEmpty, steps.allSatisfy({ if case .ask = $0 { true } else { false } }) else { return nil }
            return .order(trigger: Self.join(pieces[..<index]), action: action)
        }
        return nil
    }

    private func order(_ all: [Piece], isTeaching: Bool) -> LessonRequest? {
        var pieces = all
        while Self.drop(Self.wishes, from: &pieces) {}
        guard Self.drop(Self.conditions, from: &pieces) else { return nil }
        while Self.drop(["yo", "te"], from: &pieces) {}
        guard let first = pieces.first, Self.sayings.contains(first.key) else { return nil }
        pieces.removeFirst()
        _ = Self.drop(["la palabra", "la frase", "algo como"], from: &pieces)
        guard !pieces.isEmpty else { return .howTo }
        // «Cuando te diga si hay trabajo»: lo que dirá es «¿hay trabajo?».
        if pieces.count > 1, !pieces[0].pauses, ["si", "que"].contains(pieces[0].raw.lowercased()) { pieces.removeFirst() }
        let split = pieces.dropLast().firstIndex(where: \.pauses).map { $0 + 1 }
            ?? pieces.indices.dropFirst().first { Self.startsAction(pieces[$0...].map(\.key)) }
        guard let split else { return .order(trigger: Self.join(pieces), action: "") }
        return .order(trigger: Self.join(pieces[..<split]), action: Self.imperative(Array(pieces[split...])))
    }

    // MARK: - Lo que tiene que hacer

    private static let imperatives: Set = [
        "di", "dime", "responde", "respondeme", "contesta", "contestame", "haz", "hazme", "pon", "ponme", "busca", "buscame", "recuerdame",
        "avisame", "lee", "leeme", "dame", "cuentame", "crea", "creame", "apunta", "apuntame", "anade", "ensename", "abre", "enciende", "apaga",
        "manda", "llama", "borra", "cancela", "cambia", "quita", "elimina", "reproduce", "cierra", "envia", "escribe",
        "ve", "mira", "mirame", "revisa", "comprueba", "consulta",
    ]
    /// Las otras formas de mandar, con y sin "me": "quiero que me digas", "tú me dices".
    private static let forms: [String: (String, String)] = {
        var forms: [String: (String, String)] = [:]
        for (keys, plain, mine) in [
            ("digas dices", "di", "dime"), ("respondas respondes", "responde", "respóndeme"), ("contestes contestas", "contesta", "contéstame"),
            ("hagas haces", "haz", "hazme"), ("pongas pones", "pon", "ponme"), ("busques buscas", "busca", "búscame"), ("leas lees", "lee", "léeme"),
            ("recuerdes recuerdas", "recuérdame", "recuérdame"), ("avises avisas", "avísame", "avísame"), ("cuentes cuentas", "cuéntame", "cuéntame"),
            ("des das", "dame", "dame"), ("crees creas", "crea", "créame"), ("apuntes apuntas", "apunta", "apúntame"), ("abras abres", "abre", "ábreme"),
            ("borres borras", "borra", "borra"), ("enciendas enciendes", "enciende", "enciende"), ("apagues apagas", "apaga", "apaga"),
            // «Valla» es como se escribe muchas veces.
            ("vayas vaya valla vallas", "ve", "ve"), ("mires mire veas vea", "mira", "mira"), ("revises revise", "revisa", "revisa"),
            ("compruebes compruebe", "comprueba", "comprueba"), ("consultes consulte", "consulta", "consulta"),
        ] { for key in keys.split(separator: " ") { forms[String(key)] = (plain, mine) } }
        return forms
    }()
    /// Estas mandan aunque no lleven «quiero que»: «cuando diga X, vayas a mi correo».
    private static let going: Set = ["vayas", "vaya", "valla", "vallas", "mires", "mire", "revises", "revise", "compruebes", "consultes"]
    private static let duties = ["entonces", "tu", "quiero que", "tienes que", "debes", "has de"]

    private static func startsAction(_ keys: [String]) -> Bool {
        guard let first = keys.first else { return false }
        if imperatives.contains(first) || going.contains(first) || ["entonces", "tu"].contains(first) { return true }
        if keys.starts(with: ["quiero", "que"]) || keys.starts(with: ["tienes", "que"]) { return true }
        return first == "me" && keys.count > 1 && forms[keys[1]] != nil
    }

    /// "Quiero que me digas la hora" es "dime la hora".
    private static func imperative(_ pieces: [Piece]) -> String {
        var pieces = pieces
        while pieces.count > 1, drop(duties, from: &pieces) {}
        // "Que me digas la hora"
        let keys = pieces.prefix(3).map(\.key)
        if keys.count > 1, keys[0] == "que", forms[keys[1]] != nil || (keys.count > 2 && keys[1] == "me" && forms[keys[2]] != nil) { pieces.removeFirst() }
        let isMine = pieces.count > 1 && pieces[0].key == "me"
        if let form = forms[pieces[isMine ? 1 : 0].key] {
            let raw = isMine ? form.1 : form.0
            pieces.replaceSubrange(0...(isMine ? 1 : 0), with: [Piece(raw: raw, key: CommandParser.normalize(raw), pauses: false)])
        }
        return join(pieces)
    }

    private static let asking: Set = ["que", "quien", "quienes", "como", "cual", "cuales", "cuando", "donde", "cuanto", "cuantos", "cuanta", "cuantas"]

    /// Separa "dime mis eventos y el tiempo" en dos peticiones, pero deja entero "recuérdame comprar pan y leche".
    public func steps(of action: String) -> [LessonStep] {
        var chunks: [[Piece]] = [[]]
        var links: [[Piece]] = [[]]
        for piece in Self.pieces(action) {
            if ["y", "luego", "despues", "tambien", "e"].contains(piece.key), !(piece.key == "luego" && chunks.last!.isEmpty && links.count == 1) {
                if chunks.last!.isEmpty { links[links.count - 1].append(piece) } else {
                    chunks.append([])
                    links.append([piece])
                }
                continue
            }
            chunks[chunks.count - 1].append(piece)
            if piece.pauses { chunks.append([]); links.append([]) }
        }
        var parts: [[Piece]] = []
        for (chunk, link) in zip(chunks, links) {
            if chunk.isEmpty { continue }
            // «Ve a mi correo y mira si hay mensajes nuevos» es una sola cosa, no el correo y los WhatsApp.
            if let last = parts.last, isSameMail(last, chunk) {
                parts[parts.count - 1] += link + chunk
                continue
            }
            if let last = parts.last {
                let isSpeech = if case .say = step(last) { true } else { false }
                let isRequest = if case .ask = step(chunk) { true } else { false }
                if !Self.startsAction(chunk.map(\.key)), isSpeech || !isRequest {
                    parts[parts.count - 1] += link + chunk
                    continue
                }
            }
            parts.append(chunk)
        }
        return parts.map(step)
    }

    private static let mailTail: Set = [
        "mira", "mire", "mires", "ve", "vea", "veas", "dime", "digas", "me", "si", "hay", "tengo", "algo", "alguno", "nuevo", "nuevos", "nueva",
        "correo", "correos",
    ]

    private func isSameMail(_ last: [Piece], _ next: [Piece]) -> Bool {
        let keys = next.map(\.key)
        guard case .mail = parser.parse(Self.join(last)), !keys.contains(where: { $0.hasPrefix("whats") || $0.hasPrefix("wasap") || $0.hasPrefix("guasap") }) else { return false }
        return parser.parse(Self.imperative(next)) == .chats || keys.allSatisfy(Self.mailTail.contains)
    }

    private func step(_ pieces: [Piece]) -> LessonStep {
        let whole = Self.imperative(pieces)
        let pieces = Self.pieces(whole)
        guard let first = pieces.first?.key else { return .unknown("") }
        var rest = Array(pieces.dropFirst())
        if ["di", "responde", "respondeme", "contesta", "contestame"].contains(first), !rest.isEmpty {
            if rest.count > 1 { _ = Self.drop(["que", "con"], from: &rest) }
            return .say(Self.capital(Self.join(rest)))
        }
        let asked = first == "dime" && !rest.isEmpty ? Self.join(rest) : whole
        switch parser.parse(asked) {
        case .edit, .cannotWrite, .stop: return .forbidden(whole)
        case .greeting, .thanks, .acknowledgment: return .say(Self.capital(asked))
        case .question:
            if first == "dime", let next = rest.first {
                // "Dime que todo irá bien", sin tilde, es una frase; "dime qué hora es" pregunta.
                if next.raw.lowercased() == "que", rest.count > 1 { return .say(Self.capital(Self.join(rest.dropFirst()))) }
                let articles: Set = ["un", "una", "algo", "el", "la", "los", "las", "si"]
                return Self.asking.contains(next.key) || articles.contains(next.key) ? .ask(asked) : .say(Self.capital(asked))
            }
            let opens = Self.asking.union(["busca", "buscame", "googlea", "cuentame", "por"])
            return opens.contains(first) ? .ask(whole) : .unknown(whole)
        default: return .ask(asked)
        }
    }

    // MARK: - Cambiar de tema

    private static let openers: Set = [
        "que", "cual", "cuales", "mi", "mis", "tengo", "dime", "leeme", "ensename", "dame", "hay", "cuantos", "cuantas", "mira", "lee", "revisa",
        "comprueba", "ve",
    ]

    /// Si es una petición nueva y no la respuesta a lo que Alfred acaba de preguntar.
    public func changesTopic(_ text: String) -> Bool {
        guard let first = Self.pieces(text).first?.key else { return false }
        switch request(in: text) {
        case nil, .fact(_, isSure: false): break
        default: return true
        }
        let command = parser.parse(text)
        if case .edit(let query, let change) = command { return query.kind != nil || query.isAll || (query.isLast && change == .delete) }
        // «¿Qué quieres que te recuerde?» «Mirar el correo».
        if first.range(of: "..(ar|er|ir)(me|le|lo|la|les|los|las)?$", options: .regularExpression) != nil { return false }
        let asks = text.contains("?") || text.contains("¿")
        switch command {
        case .question: return CommandParser.isClearQuestion(text) || (asks && parser.reminderDate(in: text, day: nil) == nil) || Self.able.contains(first)
        case .tasks, .events, .summary, .weather, .mail, .chats: return Self.openers.contains(first) && (asks || parser.isCertain(command, for: text))
        case .createReminder(let title, _, _): return !title.isEmpty
        case .alarms, .time, .date, .help, .cannotWrite, .createAlarm, .greeting: return true
        default: return false
        }
    }

    // MARK: - Encontrar lo aprendido

    /// Una orden no puede llamarse como lo que hace falta para hablar con Alfred: "sí", "para", "gracias".
    public func canBeTrigger(_ text: String) -> Bool {
        let keys = Self.pieces(text).map(\.key)
        guard !keys.isEmpty, keys.count <= 12, !Self.triggerKeys(text).isEmpty, CommandParser.answer(in: text) == nil, request(in: text) == nil else { return false }
        return switch parser.parse(text) {
        case .stop, .thanks, .acknowledgment: false
        default: true
        }
    }

    private static func triggerKeys(_ text: String) -> [String] {
        var pieces = pieces(text)
        while drop(["oye", "alfred", "alfredo", "por favor"], from: &pieces) {}
        while let last = pieces.last?.key, ["alfred", "alfredo", "favor"].contains(last) {
            pieces.removeLast()
            if last == "favor", pieces.last?.key == "por" { pieces.removeLast() }
        }
        if pieces.count > 1, pieces[0].raw.lowercased() == "si" { pieces.removeFirst() }
        var short = pieces
        while short.count > 1, drop(["activa", "activar", "ejecuta", "pon", "el", "la"], from: &short) {}
        return short.map(\.key)
    }

    /// La orden que se ha dicho. Admite alguna letra distinta, porque el reconocimiento de voz no siempre escribe igual.
    public static func order(for text: String, in lessons: [Lesson]) -> Lesson? {
        let said = triggerKeys(text).joined(separator: " ")
        guard !said.isEmpty else { return nil }
        return lessons.filter { $0.kind == .order && !$0.isDeleted }
            .map { lesson in
                let trigger = triggerKeys(lesson.trigger).joined(separator: " ")
                return (lesson, distance(said, trigger), trigger.count / 8)
            }
            .filter { $0.1 <= $0.2 }
            .min { $0.1 < $1.1 }?.0
    }

    private static func distance(_ one: String, _ two: String) -> Int {
        let (a, b) = (Array(one), Array(two))
        if abs(a.count - b.count) > 3 { return .max }
        var row = Array(0...b.count)
        for i in a.indices {
            var corner = row[0]
            row[0] = i + 1
            for j in b.indices {
                let next = min(row[j + 1] + 1, row[j] + 1, corner + (a[i] == b[j] ? 0 : 1))
                corner = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }

    private static let empty: Set = [
        "que", "cual", "cuales", "quien", "quienes", "como", "cuando", "donde", "cuanto", "cuantos", "cuantas", "es", "son", "era", "esta", "estan",
        "de", "del", "la", "el", "los", "las", "un", "una", "mi", "mis", "me", "se", "te", "lo", "a", "al", "en", "por", "para", "y", "tu", "tus", "su",
        "yo", "mia", "mio", "tiene", "tienen", "sabes", "dime", "recuerdas", "alfred", "alfredo", "oye", "favor", "con", "tengo",
    ]

    /// La parte que no cambia: "llamo", "llama" y "nombre" son lo mismo.
    private static func roots(_ text: String) -> Set<String> {
        Set(pieces(text).map(\.key).filter { !empty.contains($0) }.map { key in
            if key == "nombre" { return "llam" }
            if key.hasPrefix("cumple") { return "cumpl" }
            if ["vivo", "vive", "vives", "viven"].contains(key) { return "viv" }
            var root = Substring(key)
            if root.count > 3, let last = root.last, "sn".contains(last) { root.removeLast() }
            if root.count > 4, let last = root.last, "aeo".contains(last) { root.removeLast() }
            return String(root)
        })
    }

    /// Los datos que contestan a la pregunta y, si ninguno la contesta del todo, los que hablan de lo mismo.
    public static func facts(for question: String, in lessons: [Lesson]) -> (answers: [Lesson], related: [Lesson]) {
        // "Mi nombre" es "me llamo", no "mi madre se llama".
        func plain(_ text: String) -> String {
            text.replacingOccurrences(of: #"\bmi nombre( es)?\b(?! de)"#, with: "me llamo", options: [.regularExpression, .caseInsensitive])
        }
        let question = plain(question)
        let asked = roots(question)
        guard !asked.isEmpty else { return ([], []) }
        let keys = Set(pieces(question).map(\.key))
        let facts = lessons.filter { $0.kind == .fact && !$0.isDeleted }
        let whole = facts.filter { asked.isSubset(of: roots($0.text)) }
            .map { fact in (fact, Set(pieces(plain(fact.text)).map(\.key)).intersection(keys).count) }
        if let best = whole.map(\.1).max() {
            return (Array(whole.filter { $0.1 == best }.map(\.0).prefix(5)), [])
        }
        let isPersonal = !keys.isDisjoint(with: ["mi", "mis", "me", "yo", "vivo", "soy"])
        return ([], isPersonal ? Array(facts.filter { fact in
            // Si falta más de una palabra, pregunta por otra cosa: "¿dónde compro un regalo para mi madre?"
            let known = roots(fact.text)
            return !known.isDisjoint(with: asked) && asked.subtracting(known).count < 2
        }.prefix(3)) : [])
    }

    /// "¿Cómo se llama mi perro?": solo lo puede saber si se lo han enseñado.
    public static func isAboutPerson(_ question: String) -> Bool {
        let keys = pieces(question).map(\.key)
        guard let first = keys.first, asking.contains(first), roots(question).count <= 2 else { return false }
        return Set(keys).isDisjoint(with: ["mi", "mis", "me", "vivo"]) == false && !Set(keys).isDisjoint(with: statives)
    }

    /// Lo que hay que olvidar con "olvida lo de mi madre".
    public static func matches(_ text: String, in lessons: [Lesson]) -> [Lesson] {
        if let order = order(for: text, in: lessons) { return [order] }
        let asked = roots(text)
        guard !asked.isEmpty else { return [] }
        let known = lessons.filter { !$0.isDeleted }
        let found = known.filter { asked.isSubset(of: roots("\($0.trigger) \($0.text)")) }
        return found
    }

    /// El dato que deja de valer con uno nuevo: "mi color favorito es azul" y luego "mi color favorito es rojo".
    public static func replaced(by text: String, in lessons: [Lesson]) -> Lesson? {
        func subject(_ text: String) -> [String]? {
            let keys = pieces(text).map(\.key)
            guard ["mi", "me", "vivo"].contains(keys.first ?? ""),
                  let verb = keys.firstIndex(where: ["es", "llama", "llamo", "vive", "vivo", "trabaja"].contains) else { return nil }
            return Array(keys[...verb])
        }
        guard let new = subject(text) else { return nil }
        return lessons.first { $0.kind == .fact && !$0.isDeleted && subject($0.text) == new }
    }

    // MARK: - Contarlo

    private static let mirrored: [String: String] = [
        "mi": "tu", "mis": "tus", "me": "te", "soy": "eres", "vivo": "vives", "tengo": "tienes", "llamo": "llamas", "yo": "tú", "estoy": "estás",
        "odio": "odias", "prefiero": "prefieres", "quiero": "quieres", "necesito": "necesitas", "puedo": "puedes", "voy": "vas", "nací": "naciste",
        "naci": "naciste", "conmigo": "contigo", "mí": "ti", "mío": "tuyo", "mía": "tuya", "cumplo": "cumples", "estudio": "estudias", "trabajo": "trabajas",
        "tu": "mi", "tus": "mis", "te": "me", "eres": "soy", "contigo": "conmigo",
    ]
    private static let nounsToo: Set = ["trabajo", "estudio", "odio"]

    /// "Mi madre se llama Ana" se contesta con "tu madre se llama Ana".
    public static func mirror(_ text: String) -> String {
        var before = ""
        return text.split(separator: " ").map { part in
            let word = part.trimmingCharacters(in: marks)
            let key = word.lowercased()
            defer { before = CommandParser.normalize(key) }
            guard let other = mirrored[key], !(nounsToo.contains(key) && ["mi", "el", "de", "un", "tu", "al", "del"].contains(before)) else { return String(part) }
            return part.replacingOccurrences(of: word, with: other)
        }.joined(separator: " ")
    }

    public static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
    private static func lower(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    /// "tu madre se llama Ana" o "con «modo trabajo», dime mis eventos".
    public static func describe(_ lesson: Lesson) -> String {
        lesson.kind == .fact ? lower(mirror(lesson.text)) : "cuando dices «\(lesson.trigger)», hago esto: «\(lesson.text)»"
    }

    public static func tell(_ facts: [Lesson]) -> String {
        facts.map { capital(mirror($0.text)) + "." }.joined(separator: " ")
    }

    public static func tellRelated(_ facts: [Lesson]) -> String {
        "Eso no me lo has enseñado todavía. Lo que sé es que \(facts.map(describe).joined(separator: "; ")). Si me lo cuentas, lo aprendo."
    }

    public static let unknownFact = "Eso no me lo has enseñado todavía. Cuéntamelo y lo aprendo: por ejemplo, «mi perro se llama Toby»."

    public static func learned(_ lesson: Lesson, instead old: Lesson?) -> String {
        if lesson.kind == .order { return "Aprendido. Cuando digas «\(lesson.trigger)», haré esto: «\(lesson.text)»." }
        guard let old, old.text != lesson.text else { return "Aprendido: \(describe(lesson))." }
        return "Aprendido: \(describe(lesson)). Olvido lo de antes: \(describe(old))."
    }

    public static func list(_ lessons: [Lesson]) -> String {
        let known = lessons.filter { !$0.isDeleted }
        if known.isEmpty { return "Todavía no me has enseñado nada. \(howTo)" }
        let shown = known.prefix(8).map(describe)
        let more = known.count > shown.count ? " Y \(known.count - shown.count) cosas más: las tienes todas en los ajustes." : ""
        return "He aprendido esto: \(shown.joined(separator: "; ")).\(more)"
    }

    public static let howTo = "Enséñame datos con «aprende que mi madre se llama Ana», o una orden nueva con «cuando diga modo trabajo, dime mis eventos y el tiempo»."

    public static func confirmForget(_ lessons: [Lesson]) -> String {
        lessons.count == 1 ? "¿Olvido que \(describe(lessons[0]))?" : "¿Olvido estas \(lessons.count) cosas? \(capital(lessons.prefix(5).map(describe).joined(separator: "; ")))\(lessons.count > 5 ? "; y \(lessons.count - 5) más" : "")."
    }

    /// Por qué no puede aprender una orden, o nil si puede.
    public static func problem(with steps: [LessonStep]) -> String? {
        for step in steps {
            switch step {
            case .forbidden(let text): return "Por seguridad no aprendo órdenes que borren, cambien o envíen algo, como «\(text)». Eso pídemelo cada vez."
            case .unknown(let text): return "No sé hacer «\(text)», así que no puedo aprender esa orden. Sí puedo juntar en una sola frase cosas que ya sé hacer, como decirte tus eventos, el tiempo o tus correos."
            default: break
            }
        }
        return steps.isEmpty ? howTo : nil
    }
}
