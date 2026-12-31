import Foundation

/// Un correo, solo con lo que hace falta para contarlo.
public struct MailItem: Equatable, Sendable {
    public let sender: String
    public let subject: String

    public init(sender: String, subject: String) {
        self.sender = sender
        self.subject = subject
    }
}

/// Lo que se ha encontrado en una cuenta. `items` son los más recientes; `total` y `important` los cuentan todos.
public struct MailSummary: Equatable, Sendable {
    public let address: String
    public let total: Int
    public let important: Int
    public let items: [MailItem]

    public init(address: String, total: Int, important: Int, items: [MailItem]) {
        self.address = address
        self.total = total
        self.important = important
        self.items = items
    }
}

/// Para qué es cada cuenta: «mi correo del trabajo».
public enum MailPlace: String, Codable, CaseIterable, Sendable {
    case work = "trabajo", personal

    public var name: String { self == .work ? "del trabajo" : "personal" }

    static func named(in keys: Set<String>) -> MailPlace? {
        if !keys.isDisjoint(with: ["trabajo", "laboral", "curro", "empresa", "profesional"]) { return .work }
        return keys.isDisjoint(with: ["personal", "particular", "privado"]) ? nil : .personal
    }

    /// «La segunda» o «la de ana.perez», entre varias direcciones. Nil si no queda claro.
    public static func choice(in text: String, among addresses: [String]) -> String? {
        if addresses.count == 1 { return CommandParser.answer(in: text) == true ? addresses[0] : nil }
        let keys = CommandParser.words(in: text).map(\.key)
        if let index = CommandParser.ordinal(in: keys, count: addresses.count) { return addresses[index] }
        let common: Set = ["gmail", "com", "correo", "cuenta", "trabajo", "personal", "las", "los", "del", "arroba", "punto"]
        let names = keys.filter { $0.count > 2 && !common.contains($0) }.map { String($0.prefix { $0 != "@" }) }
        let found = addresses.filter { address in
            let owner = CommandParser.normalize(String(address.prefix { $0 != "@" }))
            return names.contains { !$0.isEmpty && owner.contains($0) }
        }
        return found.count == 1 ? found[0] : nil
    }
}

/// Qué correos se piden. Sin día, los que están sin leer de la última semana.
public struct MailQuery: Equatable, Sendable {
    public static let cannotWrite = "Solo puedo leerte los correos y los mensajes. No puedo mandarlos ni borrarlos."

    public let importantOnly: Bool
    public let isToday: Bool
    /// De qué cuenta se habla, si hay varias.
    public let place: MailPlace?

    public init(importantOnly: Bool, isToday: Bool, place: MailPlace? = nil) {
        self.place = place
        self.importantOnly = importantOnly
        self.isToday = isToday
    }

    /// La búsqueda con las palabras de Gmail, que ya sabe qué es importante para la persona.
    func search(now: Date, calendar: Calendar) -> String {
        isToday ? "in:inbox after:\(Int(calendar.startOfDay(for: now).timeIntervalSince1970))" : "in:inbox is:unread newer_than:7d"
    }

    /// Redacta la respuesta para todas las cuentas.
    public func reply(_ accounts: [MailSummary]) -> String {
        accounts.map { account in
            let place = accounts.count > 1 ? "En \(account.address.prefix { $0 != "@" }), " : ""
            let text = sentence(account)
            return place.isEmpty ? text.prefix(1).uppercased() + text.dropFirst() : place + text
        }.joined(separator: " ")
    }

    private func sentence(_ account: MailSummary) -> String {
        let one = isToday ? "un correo de hoy" : "un correo sin leer"
        let many = isToday ? "correos de hoy" : "correos sin leer"
        guard account.total > 0 else { return isToday ? "hoy no te ha llegado ningún correo." : "no tienes correos sin leer de esta semana." }
        let list = account.items.map { "\($0.sender), «\($0.subject)»" }.joined(separator: "; ")
        let all = account.total == 1 ? one : "\(account.total) \(many)"
        func more(_ count: Int) -> String { count > account.items.count ? " Los más recientes: " : " " }
        if importantOnly, account.important == 0 {
            return "ninguno parece importante. Tienes \(all).\(more(account.total))\(list)."
        }
        if importantOnly {
            let count = account.important == 1 ? "un correo importante" : "\(account.important) correos importantes"
            return "tienes \(count).\(more(account.important))\(list)."
        }
        let important = account.important == 0 ? "" : account.important == 1 ? ", uno importante" : ", \(account.important) importantes"
        return "tienes \(all)\(important).\(more(account.total))\(list)."
    }
}

/// Por dónde se habla con el servidor de correo.
public protocol MailTransport: Sendable {
    func send(_ data: Data) async throws
    /// Los siguientes bytes, o `nil` si el servidor ha cerrado.
    func receive() async throws -> Data?
}

public enum MailError: Error, Equatable { case rejected, unavailable }

/// Lee Gmail por IMAP. Abre la bandeja en modo de solo lectura: no marca, mueve ni borra nada.
public struct MailSession {
    private static let shown = 5
    private let transport: any MailTransport
    private var buffer = Data()
    private var number = 0

    public init(_ transport: any MailTransport) { self.transport = transport }

    /// Solo comprueba que la cuenta deja entrar.
    public mutating func check(address: String, password: String) async throws {
        try await logIn(address: address, password: password)
        try? await transport.send(Data("z LOGOUT\r\n".utf8))
    }

    public mutating func read(address: String, password: String, query: MailQuery,
                              now: Date = Date(), calendar: Calendar = .current) async throws -> MailSummary {
        try await logIn(address: address, password: password)
        _ = try await run("EXAMINE INBOX")
        let search = query.search(now: now, calendar: calendar)
        let all = MailText.numbers(try await run("UID SEARCH X-GM-RAW \"\(search)\""))
        let important = all.isEmpty ? [] : MailText.numbers(try await run("UID SEARCH X-GM-RAW \"\(search) is:important\""))
        let chosen = (query.importantOnly && !important.isEmpty ? important : all).sorted(by: >).prefix(Self.shown)
        var items: [Int: MailItem] = [:]
        if !chosen.isEmpty {
            let list = chosen.map(String.init).joined(separator: ",")
            for response in try await run("UID FETCH \(list) (UID BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])") {
                if let (id, item) = MailText.item(response) { items[id] = item }
            }
        }
        try? await transport.send(Data("z LOGOUT\r\n".utf8))
        return MailSummary(address: address, total: all.count, important: important.count, items: chosen.compactMap { items[$0] })
    }

    private mutating func logIn(address: String, password: String) async throws {
        guard try await next().hasPrefix("* OK") else { throw MailError.unavailable }
        // Google enseña la contraseña de aplicación en cuatro grupos separados por espacios.
        let password = password.filter { !$0.isWhitespace }
        _ = try await run("LOGIN \(MailText.quoted(address)) \(MailText.quoted(password))", failure: .rejected)
    }

    /// Manda una orden y devuelve las respuestas anteriores a su «OK».
    private mutating func run(_ command: String, failure: MailError = .unavailable) async throws -> [String] {
        number += 1
        let tag = "a\(number) "
        try await transport.send(Data("\(tag)\(command)\r\n".utf8))
        var responses: [String] = []
        while true {
            let response = try await next()
            if response.hasPrefix(tag) {
                if response.dropFirst(tag.count).uppercased().hasPrefix("OK") { return responses }
                throw response.dropFirst(tag.count).uppercased().hasPrefix("NO") ? failure : MailError.unavailable
            }
            // El servidor se despide antes de tiempo.
            if response.uppercased().hasPrefix("* BYE") { throw MailError.unavailable }
            responses.append(response)
        }
    }

    private mutating func next() async throws -> String {
        while true {
            if let end = MailText.end(of: buffer) {
                let response = String(decoding: buffer.prefix(end), as: UTF8.self)
                buffer = Data(buffer.dropFirst(end))
                return response
            }
            guard buffer.count < 1_000_000, let more = try await transport.receive() else { throw MailError.unavailable }
            buffer.append(more)
        }
    }
}

/// El texto de los correos y de las respuestas del servidor.
enum MailText {
    static func quoted(_ text: String) -> String {
        let clean = text.filter { !$0.isNewline }.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(clean)\""
    }

    /// Dónde acaba la primera respuesta completa. Una línea que termina en `{12}` sigue con 12 bytes más y otra línea.
    static func end(of data: Data) -> Int? {
        let bytes = [UInt8](data)
        var position = 0
        while let feed = bytes[position...].firstIndex(of: 10) {
            let line = String(decoding: bytes[position..<feed], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasSuffix("}"), let open = line.lastIndex(of: "{"),
                  let size = Int(line[line.index(after: open)...].dropLast()), size >= 0 else { return feed + 1 }
            position = feed + 1 + size
            guard position <= bytes.count else { return nil }
        }
        return nil
    }

    static func numbers(_ responses: [String]) -> [Int] {
        responses.filter { $0.uppercased().hasPrefix("* SEARCH") }
            .flatMap { $0.dropFirst(8).split(whereSeparator: \.isWhitespace).compactMap { Int($0) } }
    }

    static func item(_ response: String) -> (Int, MailItem)? {
        guard let found = response.range(of: #"UID \d+"#, options: .regularExpression),
              let id = Int(response[found].dropFirst(4)) else { return nil }
        // Una línea que empieza con espacio continúa la anterior.
        let text = response.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"\n[ \t]+"#, with: " ", options: .regularExpression)
        var fields: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            fields[line[..<colon].lowercased()] = String(line[line.index(after: colon)...])
        }
        let subject = short(decoded(fields["subject"] ?? ""))
        return (id, MailItem(sender: sender(fields["from"] ?? ""), subject: subject.isEmpty ? "sin asunto" : subject))
    }

    /// «"Ana Pérez" <ana@ejemplo.com>» es Ana Pérez.
    static func sender(_ field: String) -> String {
        let field = field.trimmingCharacters(in: .whitespaces)
        var name = field
        var address = ""
        if let open = field.lastIndex(of: "<") {
            name = String(field[..<open])
            address = field[field.index(after: open)...].trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).replacingOccurrences(of: "\\", with: "")
        name = short(decoded(name)).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        return !name.isEmpty ? name : !address.isEmpty ? address : "Alguien sin nombre"
    }

    /// En una sola línea y sin alargarse: se va a leer en voz alta.
    private static func short(_ text: String) -> String {
        let text = text.split { $0.isWhitespace || $0.isNewline }.joined(separator: " ")
        return text.count > 100 ? text.prefix(100).trimmingCharacters(in: .whitespaces) + "…" : text
    }

    /// Las cabeceras llevan las tildes escritas así: «=?UTF-8?Q?Reuni=C3=B3n?=».
    static func decoded(_ text: String) -> String {
        let pattern = try! NSRegularExpression(pattern: #"=\?([^?\s]+)\?([bBqQ])\?([^?]*)\?="#)
        let source = text as NSString
        var result = ""
        var position = 0
        var pending = Data()
        var charset = ""
        func flush() {
            result += string(pending, charset: charset)
            pending = Data()
        }
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let gap = source.substring(with: NSRange(location: position, length: match.range.location - position))
            let next = source.substring(with: match.range(at: 1)).lowercased()
            // Una letra puede quedar partida entre dos trozos seguidos: se juntan antes de leerlos.
            if next != charset || !gap.allSatisfy(\.isWhitespace) { flush() }
            if position == 0 || !gap.allSatisfy(\.isWhitespace) { result += gap }
            charset = next
            let body = source.substring(with: match.range(at: 3))
            pending += source.substring(with: match.range(at: 2)).lowercased() == "b"
                ? Data(base64Encoded: body.padding(toLength: (body.count + 3) / 4 * 4, withPad: "=", startingAt: 0)) ?? Data() : unquoted(body)
            position = match.range.location + match.range.length
        }
        flush()
        return result + source.substring(from: position)
    }

    private static func unquoted(_ text: String) -> Data {
        let bytes = Array(text.utf8)
        var data = Data()
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "="), index + 2 < bytes.count,
               let value = UInt8(String(decoding: bytes[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                data.append(value)
                index += 3
            } else {
                data.append(bytes[index] == UInt8(ascii: "_") ? 32 : bytes[index])
                index += 1
            }
        }
        return data
    }

    private static func string(_ data: Data, charset: String) -> String {
        // Las variantes de Europa occidental solo cambian en algún símbolo.
        let isWestern = charset.hasPrefix("iso-8859-1") || charset == "windows-1252"
        return (isWestern ? String(data: data, encoding: .windowsCP1252) : nil) ?? String(decoding: data, as: UTF8.self)
    }
}

extension CommandParser {
    static let mailNames: Set = ["correo", "correos", "email", "emails", "e-mail", "e-mails", "mail", "mails", "gmail"]
    static let writing: Set = [
        "manda", "mandar", "mandale", "envia", "enviar", "enviale", "escribe", "escribir", "escribele", "responde", "responder",
        "contesta", "contestar", "redacta", "borra", "borrar", "elimina", "eliminar",
    ]
    /// Palabras de quien quiere mandar o borrar, o habla de la oficina de Correos.
    static let notReading = writing.union(["oficina", "abre", "abren", "cierra", "cierran", "paquete"])
    static let reading: Set = [
        "hay", "nuevo", "nuevos", "importante", "importantes", "lee", "leeme", "leer", "revisa", "mira", "comprueba", "ver", "dime",
        "ensename", "sin", "ve", "vaya", "mire", "revise", "entra", "consulta",
    ]

    /// "Manda un correo a Ana" o "borra ese mensaje". "Borra el recordatorio de mandar un correo" es otra cosa.
    static func asksToWrite(_ keys: [String]) -> Bool {
        let others: Set = ["recordatorio", "recordatorios", "tarea", "tareas", "evento", "eventos", "cita", "citas", "reunion", "alarma", "alarmas"]
        let set = Set(keys)
        return writing.contains(keys.first ?? "") && !set.isDisjoint(with: mailNames.union(chatNames))
            && keys.filter(writing.contains).count == 1 && set.isDisjoint(with: others)
    }

    /// "¿Tengo correos importantes?" sí; "manda un correo a Ana" o "¿a qué hora abre Correos?", no.
    static func mailQuery(in keys: [String], isPersonal: Bool, isToday: Bool) -> MailQuery? {
        let set = Set(keys)
        guard !set.isDisjoint(with: mailNames), set.isDisjoint(with: notReading),
              isPersonal || keys.count <= 2 || !set.isDisjoint(with: reading) else { return nil }
        return MailQuery(importantOnly: set.contains("importante") || set.contains("importantes"), isToday: isToday, place: .named(in: set))
    }
}
