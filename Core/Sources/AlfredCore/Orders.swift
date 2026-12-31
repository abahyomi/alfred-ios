import Foundation

private typealias Word = CommandParser.Word

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

private extension Array where Element == CommandParser.Word {
    var keys: [String] { map(\.key) }
    var raw: String { map(\.raw).joined(separator: " ") }

    mutating func trim(_ edges: Set<String>) {
        while let first, edges.contains(first.key) { removeFirst() }
        while let last, edges.contains(last.key) { removeLast() }
    }
}

private func word(_ text: String) -> Word { Word(raw: text, key: text) }
private func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

/// Crear eventos y alarmas, y cambiar o borrar lo que ya está apuntado. Equivale a Windows/core/orders.js: si cambia una regla en un lado hay
/// que cambiarla en el otro. Las pruebas leen las mismas frases, de Windows/test/phrases.json.
extension CommandParser {
    /// Lo que puede ir antes de la orden sin cambiarla.
    private static let orderCourtesies: Set = [
        "puedes", "podrias", "podras", "me", "te", "quiero", "quisiera", "queria", "necesito", "gustaria", "que", "por",
        "favor", "porfa", "oye", "mira", "vale", "bueno", "pues", "y", "tambien", "ademas", "entonces", "hola", "si", "ok",
        "ahora", "alfred", "alfredo", "genial",
    ]
    private static let orderEndings: Set = [
        "porfa", "gracias", "vale", "alfred", "alfredo",
    ]
    private static let deleting: Set = [
        "borra", "borrame", "borrar", "borres", "elimina", "eliminame", "eliminar", "elimines", "cancela", "cancelame",
        "cancelar", "canceles", "anula", "anulame", "anular", "anules",
    ]
    /// También se usan para otras cosas: solo valen si se nombra algo que esté apuntado.
    private static let removing: Set = [
        "quita", "quitame", "quitar", "quites",
    ]
    private static let silencing: Set = [
        "apaga", "apagar", "apagues", "desactiva", "desactivar", "desactives", "para",
    ]
    private static let renaming: Set = [
        "cambia", "cambiame", "cambiar", "cambies", "modifica", "modificame", "modificar", "modifiques", "edita", "editame",
        "editar", "edites", "renombra", "renombrar", "corrige", "corregir",
    ]
    private static let moving: Set = [
        "mueve", "mueveme", "mover", "muevas", "pasa", "pasame", "pasar", "pases",
    ]
    private static let delaying: Set = [
        "aplaza", "aplazame", "aplazar", "aplaces", "pospon", "posponme", "posponer", "pospongas", "retrasa", "retrasame",
        "retrasar", "retrases", "atrasa", "atrasar",
    ]
    private static let advancing: Set = [
        "adelanta", "adelantame", "adelantar", "adelantes",
    ]
    private static let verbs = deleting.union(removing).union(silencing).union(renaming).union(moving).union(delaying).union(advancing)
    private static let kinds: [String: Item.Kind] = [
        "recordatorio": .reminder, "recordatorios": .reminder, "aviso": .reminder, "avisos": .reminder, "tarea": .reminder, "tareas": .reminder,
        "notificaciones": .reminder, "citas": .event, "reuniones": .event, "evento": .event, "eventos": .event, "alarma": .alarm, "alarmas": .alarm, "despertador": .alarm, "temporizador": .alarm,
    ]
    /// «Los recordatorios», sin decir cuáles, son todos.
    private static let plurals: Set = ["recordatorios", "avisos", "tareas", "notificaciones", "eventos", "citas", "reuniones", "alarmas"]
    /// Lo que se añade sin distinguir unos de otros: «los recordatorios que me has puesto».
    private static let vague: Set = [
        "que", "tengo", "tenga", "hay", "he", "has", "me", "te", "puesto", "puestos", "puestas", "creado", "creados", "creadas", "hecho", "hechos",
        "apuntado", "apuntados", "apuntadas", "guardados", "pendientes", "activos", "activas", "ahora", "ya", "antes", "todos", "todas", "mis",
        "los", "las", "de",
    ]
    private static let alarmNouns: Set = ["alarma", "despertador", "temporizador"]
    private static let orderMakers: Set = [
        "crea", "creame", "crear", "crees", "pon", "ponme", "poner", "ponerme", "pongas", "haz", "hazme", "hacer", "anade",
        "anademe", "anadir", "agrega", "agregame", "agregar", "programa", "programame", "programar", "apunta", "apuntame",
        "apuntar", "anota", "anotame", "anotar", "agenda", "agendame", "agendar", "activa", "activame", "activar",
    ]
    private static let orderArticles: Set = [
        "el", "la", "los", "las", "un", "una", "mi", "mis", "otro", "otra", "nuevo", "nueva", "ese", "esa", "este", "esta",
    ]

    /// Del 1, el lunes, al 7.
    private static func weekday(_ key: String?) -> Int? {
        ["lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo"].firstIndex { $0 == key || $0 + "s" == key }.map { $0 + 1 }
    }

    /// El número de "las 7:30" o de "siete".
    private static func hour(_ key: String?) -> Int? { key.flatMap { number(String($0.prefix { $0 != ":" })) } }

    private static func simplify(_ words: some Sequence<Word>) -> [Word] { ReminderPhrases.simplify(Array(words)) }

    private func moment(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        let date = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: now))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!
    }

    func parseOrder(_ all: [Word]) -> Command? {
        var words = all
        // El "que" de "quiero que borres" sobra; el de "¿qué pasa en Madrid?", no.
        var isFirst = true
        while let first = words.first, Self.orderCourtesies.contains(first.key), !(isFirst && first.key == "que") {
            words.removeFirst()
            isFirst = false
        }
        while words.count > 1, let last = words.last, Self.orderEndings.contains(last.key) { words.removeLast() }
        if words.keys.suffix(2) == ["por", "favor"] { words.removeLast(2) }
        guard !words.isEmpty else { return nil }
        return parseChange(words) ?? parseAlarmList(words) ?? parseNewAlarm(words) ?? parseNewEvent(words)
    }

    // MARK: - Cambiar y borrar

    /// "Bórralo" es "borra" lo último de lo que se ha hablado.
    private static func verb(in key: String) -> (verb: String, isPronoun: Bool)? {
        if verbs.contains(key) { return (key, false) }
        guard let ending = ["los", "las", "lo", "la"].first(where: key.hasSuffix) else { return nil }
        let verb = String(key.dropLast(ending.count))
        return verb != "para" && verbs.contains(verb) ? (verb, true) : nil
    }

    private func parseChange(_ words: [Word]) -> Command? {
        if let marked = Self.markedAsDone(words) {
            var query = self.query(in: marked)
            query.isSure = true
            return .edit(query, .complete)
        }
        guard let (verb, isPronoun) = Self.verb(in: words[0].key) else { return nil }
        var body = Array(words.dropFirst())
        if body.isEmpty, !isPronoun { return nil }

        if Self.deleting.contains(verb) || Self.removing.contains(verb) || Self.silencing.contains(verb) {
            let isAll = ["todos", "todas"].contains(body.first?.key) || body.keys == ["todo"]
            if isAll { body.removeFirst() }
            var query = self.query(in: body)
            query.isAll = isAll
            if query.kind != nil, body.contains(where: { Self.plurals.contains($0.key) }), Self.words(in: query.text).keys.allSatisfy(Self.vague.contains) {
                query.isAll = true
                query.text = ""
            }
            query.isLast = isPronoun
            if Self.silencing.contains(verb), query.kind != .alarm, !isPronoun { return nil }
            query.isSure = Self.deleting.contains(verb) || query.kind != nil || isPronoun
            return .edit(query, .delete)
        }

        var change = ItemChange.ask
        let isName: Bool
        (body, isName) = Self.withoutField(Self.simplify(body))
        let sign = Self.delaying.contains(verb) ? 1 : Self.advancing.contains(verb) ? -1 : 0
        if sign != 0, let amount = Self.tailAmount(body) {
            change = .shift(sign * amount.minutes)
            body = Array(body[..<amount.start])
        } else if Self.renaming.contains(verb), let title = Self.newTitle(body, isName: isName) {
            change = .rename(capital(Array(body[title.start...]).raw))
            body = Array(body[..<title.end])
        } else if let when = newDate(in: body, isPronoun: isPronoun) {
            change = .move(when.text)
            body = Array(body[..<when.start])
        }
        var query = self.query(in: body)
        query.isLast = isPronoun
        query.isSure = sign != 0 || query.kind != nil || isPronoun
        return .edit(query, change)
    }

    /// "Marca comprar pan como hecho", "completa la tarea de comprar pan"
    private static func markedAsDone(_ words: [Word]) -> [Word]? {
        let keys = words.keys
        let done: Set = ["hecho", "hecha", "completado", "completada", "completo", "completa", "terminado", "terminada"]
        if ["marca", "marcame", "marcar"].contains(keys[0]), words.count > 2, keys[keys.count - 2] == "como", done.contains(keys[keys.count - 1]) {
            return Array(words.dropFirst().dropLast(2))
        }
        return ["completa", "completar", "tacha", "tachar"].contains(keys[0]) && words.count > 1 ? Array(words.dropFirst()) : nil
    }

    /// De "la hora de la reunión" queda "la reunión".
    private static func withoutField(_ words: [Word]) -> (words: [Word], isName: Bool) {
        let keys = words.keys
        let start = keys.first.map(orderArticles.contains) == true ? 1 : 0
        guard let field = keys[safe: start], ["hora", "fecha", "dia", "nombre", "titulo"].contains(field),
              ["de", "del"].contains(keys[safe: start + 1]) else { return (words, false) }
        return (Array(words[(start + 2)...]), ["nombre", "titulo"].contains(field))
    }

    /// "por comprar leche"; en "el nombre de la cena a cena con Ana", lo que va tras la "a".
    private static func newTitle(_ words: [Word], isName: Bool) -> (end: Int, start: Int)? {
        let keys = words.keys
        if let says = keys.indices.first(where: { keys[$0...].starts(with: ["para", "que", "ponga"]) || keys[$0...].starts(with: ["para", "que", "diga"]) }),
           says + 3 < words.count { return (says, says + 3) }
        if let by = keys.indices.last(where: {
            keys[$0] == "por" && !(keys[safe: $0 + 1] == "la" && ["manana", "tarde", "noche"].contains(keys[safe: $0 + 2]))
        }), by + 1 < words.count { return (by, by + 1) }
        guard isName, let to = keys.firstIndex(of: "a"), to > 0, to + 1 < words.count else { return nil }
        return (to, to + 1)
    }

    /// Dónde empieza la fecha nueva: "a las seis", "al viernes a las diez", "para mañana".
    private func newDate(in words: [Word], isPronoun: Bool) -> (start: Int, text: String)? {
        let keys = words.keys
        let linked = keys.indices.filter { ["a", "al", "para"].contains(keys[$0]) }
        // Sin "a" ni "para": "mueve el dentista mañana a las cinco". "El dentista de mañana" no es la fecha nueva.
        let loose = keys.indices.filter {
            $0 > 0 ? !["de", "del", "el", "la", "por", "pasado"].contains(keys[$0 - 1]) : isPronoun
        }
        for start in linked + loose {
            var tail = Array(words[start...])
            if tail[0].key == "al", tail[safe: 1]?.key != "mediodia" {
                tail[0] = word("el")
            } else if ["a", "para"].contains(tail[0].key), !["las", "la", "mediodia"].contains(tail[safe: 1]?.key) {
                tail.removeFirst()
            }
            if !tail.isEmpty, reminderDate(in: tail.raw, day: nil) != nil { return (start, tail.raw) }
        }
        return nil
    }

    /// "una hora", "15 minutos" o "dos días" al final de la frase.
    private static func tailAmount(_ words: [Word]) -> (minutes: Int, start: Int)? {
        let keys = words.keys
        guard let last = keys.last else { return nil }
        var start = words.count - 2
        let minutes: Int
        if last == "rato" || last == "ratito" {
            minutes = last == "rato" ? 30 : 10
            if keys[safe: start] != "un" { start += 1 }
        } else {
            let units = ["minuto": 1, "minutos": 1, "hora": 60, "horas": 60, "dia": 1440, "dias": 1440, "semana": 10080, "semanas": 10080]
            guard let unit = units[last], let amount = keys[safe: start] else { return nil }
            if amount == "media", unit == 60 { minutes = 30 }
            else if let number = number(amount) { minutes = number * unit }
            else { return nil }
        }
        if ["en", "por"].contains(keys[safe: start - 1]) { start -= 1 }
        return (minutes, start)
    }

    /// De qué se habla: el tipo, las palabras del título y el día o la hora que lo distinguen.
    private func query(in all: [Word]) -> ItemQuery {
        var words = Self.simplify(all)
        while let first = words.first, Self.orderArticles.contains(first.key) { words.removeFirst() }
        let kind = words.first.flatMap { Self.kinds[$0.key] }
        if kind != nil { words.removeFirst() }
        // "El recordatorio de las cinco", "la cita del viernes"
        for index in words.indices.dropLast() {
            let next = words[index + 1].key
            if words[index].key == "de", ["las", "la"].contains(next), Self.hour(words[safe: index + 2]?.key) != nil { words[index] = word("a") }
            if words[index].key == "del", Self.weekday(next) != nil || next == "dia" { words[index] = word("el") }
        }
        var time = extractTime(from: &words)
        let part = extractDayPart(from: &words)
        if let part, let spoken = time, part.hour >= 12, spoken.hour < 12 { time?.hour += 12 }
        let day = extractCalendarDay(from: &words) ?? extractNamedDay(from: &words) ?? (part?.isToday == true ? 0 : nil)
        words.trim(["de", "del", "que", "para", "a", "el", "la", "los", "las", "un", "una", "mi", "mis", "tengo", "con", "y", "en", "llamado", "llamada"])
        return ItemQuery(kind: kind, text: words.raw, day: day, minute: time.map { $0.hour * 60 + $0.minute })
    }

    // MARK: - Alarmas

    /// "¿Qué alarmas tengo?", "mis alarmas"
    private func parseAlarmList(_ words: [Word]) -> Command? {
        let keys = Set(words.keys)
        let others: Set = [
            "que", "cuales", "alarma", "alarmas", "tengo", "mis", "hay", "puesta", "puestas", "activa", "activas", "alguna", "para", "dime", "las",
            "a", "hora", "ver", "manana", "hoy", "son",
        ]
        guard keys.contains("alarma") || keys.contains("alarmas"), keys.isSubset(of: others),
              !keys.isDisjoint(with: ["alarmas", "tengo", "hay"]) else { return nil }
        return .alarms
    }

    /// Separa la orden de lo demás. Lo que vaya delante solo puede ser una fecha: "mañana a las siete ponme una alarma".
    private func separate(_ words: [Word], _ range: Range<Int>) -> [Word]? {
        var before = Array(words[..<range.lowerBound])
        while let last = before.last, Self.orderCourtesies.contains(last.key) { before.removeLast() }
        if !before.isEmpty {
            var left = Self.simplify(before)
            _ = Self.extractDays(from: &left)
            if !left.isEmpty, reminderDate(in: left.raw, day: nil) == nil { return nil }
        }
        return Self.simplify(words[range.upperBound...] + before)
    }

    private func parseNewAlarm(_ words: [Word]) -> Command? {
        let keys = words.keys
        var found: Range<Int>?
        for index in keys.indices where found == nil {
            if ["despiertame", "despertarme", "despiertes", "levantame"].contains(keys[index]) {
                found = index..<(index + 1)
                break
            }
            var next = Self.orderMakers.contains(keys[index]) ? index + 1 : index
            while ["un", "una", "otra", "nueva", "la", "el", "mi"].contains(keys[safe: next]) { next += 1 }
            if let noun = keys[safe: next], Self.alarmNouns.contains(noun), next > index || index == 0 { found = index..<(next + 1) }
        }
        guard let found, var rest = separate(words, found) else { return nil }
        let first = keys[found.lowerBound]
        let isWaking = first.hasPrefix("despert") || first.hasPrefix("despiert") || first == "levantame"
        let days = Self.extractDays(from: &rest)
        let at = alarmTime(in: &rest, isMorning: isWaking || !days.isEmpty)
        // "Alarma de incendios" no pide nada.
        if Self.alarmNouns.contains(first) && !isWaking && at == nil { return nil }
        rest.trim(["para", "que", "de", "a", "y", "el", "la", "me", "avise", "suene", "llamada", "con"])
        return .createAlarm(title: capital(rest.raw), at: at, days: days)
    }

    /// La próxima vez que sean las siete. "A las siete" sin más puede ser de la mañana o de la tarde: vale la que llegue antes.
    private func alarmTime(in words: inout [Word], isMorning: Bool) -> Date? {
        // "Un temporizador de diez minutos"
        if words.first?.key == "de", let unit = words[safe: 2]?.key, ["minuto", "minutos", "hora", "horas"].contains(unit) { words[0] = word("en") }
        if let delay = extractDelay(from: &words) { return delay }
        var spoken = extractTime(from: &words)
        if let part = extractDayPart(from: &words) {
            if let time = spoken {
                if time.isAmbiguous, part.hour >= 12 { spoken?.hour += 12 }
                spoken?.isAmbiguous = false
            } else {
                spoken = SpokenTime(hour: part.hour, minute: 0, isAmbiguous: false)
            }
        }
        let day = extractCalendarDay(from: &words) ?? extractNamedDay(from: &words)
        guard let time = spoken else { return nil }
        if let day {
            let date = moment(day, time.hour, time.minute)
            return date <= now && time.isAmbiguous ? moment(day, time.hour + 12, time.minute) : date
        }
        let hours = time.isAmbiguous && !isMorning ? [time.hour, time.hour + 12] : [time.hour]
        return [0, 1].flatMap { offset in hours.map { moment(offset, $0, time.minute) } }.first { $0 > now }
    }

    /// La respuesta a "¿a qué hora pongo la alarma?": "a las siete", "7:30".
    public func alarmTime(in text: String, repeats: Bool = false) -> Date? {
        guard reminderDate(in: text, day: nil) != nil else { return nil }
        var words = Self.simplify(Self.words(in: text)).filter { !Self.orderCourtesies.contains($0.key) && !Self.orderEndings.contains($0.key) && $0.key != "para" }
        if words.first?.key == "las" || words.keys.starts(with: ["la", "una"]) { words.insert(word("a"), at: 0) }
        else if Self.hour(words.first?.key) != nil { words.insert(contentsOf: [word("a"), word("las")], at: 0) }
        return alarmTime(in: &words, isMorning: repeats)
    }

    /// "Todos los días", "de lunes a viernes", "los martes y los jueves". Los quita de la frase.
    private static func extractDays(from words: inout [Word]) -> [Int] {
        let phrases: [([String], [Int])] = [
            (["todos", "los", "dias"], Array(1...7)), (["cada", "dia"], Array(1...7)), (["a", "diario"], Array(1...7)),
            (["entre", "semana"], Array(1...5)), (["los", "dias", "laborables"], Array(1...5)), (["los", "fines", "de", "semana"], [6, 7]),
        ]
        let keys = words.keys
        for start in keys.indices {
            for (phrase, days) in phrases where keys[start...].starts(with: phrase) {
                words.removeSubrange(start..<(start + phrase.count))
                return days
            }
            if keys[start] == "de", let first = weekday(keys[safe: start + 1]), keys[safe: start + 2] == "a", let last = weekday(keys[safe: start + 3]) {
                words.removeSubrange(start..<(start + 4))
                return (0...((last - first + 7) % 7)).map { (first - 1 + $0) % 7 + 1 }.sorted()
            }
            let isAll = keys[start...].starts(with: ["todos", "los"])
            guard isAll || keys[start] == "cada" || keys[start] == "los" else { continue }
            var next = start + (isAll ? 2 : 1)
            guard weekday(keys[safe: next]) != nil else { continue }
            var days: Set<Int> = []
            while true {
                if let day = weekday(keys[safe: next]) { days.insert(day) }
                else if ["y", "los"].contains(keys[safe: next]), weekday(keys[safe: next + 1]) ?? weekday(keys[safe: next + 2]) != nil {}
                else { break }
                next += 1
            }
            words.removeSubrange(start..<next)
            return days.sorted()
        }
        return []
    }

    // MARK: - Eventos

    private func parseNewEvent(_ words: [Word]) -> Command? {
        let keys = words.keys
        var found: Range<Int>?
        for index in keys.indices where found == nil {
            let isMaker = Self.orderMakers.contains(keys[index])
            guard isMaker || ["nuevo", "nueva"].contains(keys[index]) else { continue }
            var next = index + 1
            while ["un", "una", "otro", "otra", "nuevo", "nueva", "la", "el", "mi"].contains(keys[safe: next]) { next += 1 }
            if keys[safe: next] == "evento" { found = index..<(next + 1) }
            else if ["cita", "reunion"].contains(keys[safe: next]) { found = index..<next }
            else if index == 0, keys[0] == "agenda", next > 1 { found = 0..<next }
            else if isMaker, Self.calendar(in: Array(keys[(index + 1)...])) != nil { found = index..<(index + 1) }
        }
        guard let found, var rest = separate(words, found) else { return nil }
        if let place = Self.calendar(in: rest.keys) { rest.removeSubrange(place) }

        let length = extractLength(from: &rest)
        let (start, hasTime) = extractDate(from: &rest)
        let edges: Set = ["que", "para", "de", "a", "del", "el", "la", "un", "una", "se", "llame", "llamado", "titulado", "con", "y"]
        // En "cita con Ana" el "con" es parte del nombre; en "evento con Ana", también.
        while let first = rest.first, edges.contains(first.key), !(first.key == "con" && rest.count > 1) { rest.removeFirst() }
        while let last = rest.last, edges.contains(last.key) { rest.removeLast() }
        var minutes: Int?
        if hasTime, let start {
            switch length {
            case .minutes(let amount): minutes = amount
            case .until(let end): minutes = self.minutes(from: start, until: end)
            case nil: break
            }
        }
        return .createEvent(title: capital(rest.raw), start: start, hasTime: hasTime, minutes: minutes)
    }

    /// "en el calendario", "al calendario", "en mi agenda"
    private static func calendar(in keys: [String]) -> Range<Int>? {
        for start in keys.indices where ["en", "al", "a"].contains(keys[start]) {
            let next = ["el", "mi", "la"].contains(keys[safe: start + 1]) ? start + 2 : start + 1
            if ["calendario", "agenda"].contains(keys[safe: next]) { return start..<(next + 1) }
        }
        return nil
    }

    private enum Length { case minutes(Int), until(SpokenTime) }

    /// "durante dos horas", "de 5 a 6", "hasta las siete"
    private func extractLength(from words: inout [Word]) -> Length? {
        var keys = words.keys
        if let during = keys.firstIndex(of: "durante"), let unit = keys[safe: during + 2], ["hora", "horas", "minuto", "minutos"].contains(unit) {
            let isHour = unit.hasPrefix("hora")
            let minutes = keys[during + 1] == "media" && isHour ? 30 : Self.number(keys[during + 1]).map { $0 * (isHour ? 60 : 1) }
            if let minutes {
                words.removeSubrange(during..<(during + 3))
                return .minutes(minutes)
            }
        }
        // "De 5 a 6" y "desde las 5 hasta las 6" pasan a ser "a las 5 hasta las 6".
        for start in keys.indices where ["de", "desde"].contains(keys[start]) {
            let first = ["las", "la"].contains(keys[safe: start + 1]) ? start + 2 : start + 1
            guard let from = Self.hour(keys[safe: first]), from < 24 else { continue }
            var link = first + 1
            if keys[safe: link] == "y" { link += 2 }
            guard ["a", "hasta"].contains(keys[safe: link]) else { continue }
            let second = ["las", "la"].contains(keys[safe: link + 1]) ? link + 2 : link + 1
            guard let to = Self.hour(keys[safe: second]), to < 24 else { continue }
            words.replaceSubrange(link..<second, with: [word("hasta"), word("las")])
            words.replaceSubrange(start..<first, with: [word("a"), word("las")])
            break
        }
        keys = words.keys
        guard let until = keys.indices.first(where: { keys[$0] == "hasta" && ["las", "la"].contains(keys[safe: $0 + 1]) }) else { return nil }
        var tail = [word("a")] + words[(until + 1)...]
        guard let end = extractTime(from: &tail) else { return nil }
        words.replaceSubrange(until..., with: tail)
        // "De 5 a 6 de la tarde": la tarde vale para las dos.
        keys = words.keys
        if !end.isAmbiguous, end.hour > 12, keys[..<until].indices.contains(where: { keys[$0] == "a" && ["las", "la"].contains(keys[safe: $0 + 1]) }) {
            words.insert(contentsOf: [word("de"), word("la"), word("tarde")], at: until)
        }
        return .until(end)
    }

    /// Los minutos que faltan desde el comienzo hasta la hora de acabar.
    private func minutes(from start: Date, until end: SpokenTime) -> Int {
        let every = end.isAmbiguous ? 720 : 1440
        let minutes = ((end.hour * 60 + end.minute - minuteOfDay(start)) % every + every) % every
        return minutes == 0 ? every : minutes
    }

    private func minuteOfDay(_ date: Date) -> Int { calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date) }

    // MARK: - Respuestas a Alfred

    /// La fecha nueva de algo ya apuntado: «a las seis» conserva el día y «al viernes», la hora. Vale para `.move` y `.shift`.
    public func newDate(for change: ItemChange, of item: Item) -> (date: Date, hasTime: Bool)? {
        switch change {
        case .shift(let minutes):
            let isWholeDays = minutes % 1440 == 0
            var base = now
            if let date = item.date, item.hasTime ? date > now : isWholeDays { base = date }
            let date = isWholeDays ? calendar.date(byAdding: .day, value: minutes / 1440, to: base)! : base.addingTimeInterval(Double(minutes) * 60)
            return (date, item.hasTime || !isWholeDays)
        case .move(let text): return newDate(from: text, of: item)
        default: return nil
        }
    }

    private func newDate(from text: String, of item: Item) -> (date: Date, hasTime: Bool)? {
        let day = item.date.flatMap { $0 >= calendar.startOfDay(for: now) ? $0 : nil }
        guard let read = reminderDate(in: text, day: day) else { return nil }
        func on(_ date: Date, _ minute: Int) -> Date { calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date)! }
        let before = item.hasTime ? item.date.map(minuteOfDay) : nil
        guard read.hasTime else { return before.map { (on(read.date, $0), true) } ?? read }

        var date = read.date
        var words = Self.simplify(Self.words(in: text))
        if extractDelay(from: &words) == nil, let time = extractTime(from: &words), time.isAmbiguous, extractDayPart(from: &words) == nil, let before,
           // La cena de las nueve "a las diez" es a las diez de la noche.
           let near = [time.hour, time.hour + 12].map({ $0 * 60 + time.minute }).first(where: { abs($0 - before) <= 180 }) {
            date = on(date, near)
        }
        if item.kind == .alarm, date <= now { date = on(calendar.date(byAdding: .day, value: 1, to: now)!, minuteOfDay(date)) }
        return (date, true)
    }

    /// Lo que se escribe en la notificación de un recordatorio: "mañana a las 9", "en una hora", "media hora". Sin hora, Alfred la elige.
    public func noticeDate(in text: String) -> Date? {
        if let when = reminderDate(in: text, day: nil) { return when.hasTime ? when.date : sensibleTime(on: when.date) }
        return Self.tailAmount(Self.simplify(Self.words(in: text))).map { now.addingTimeInterval(Double($0.minutes) * 60) }
    }

    /// La respuesta a "¿lo borro?". Nil si se habla de otra cosa.
    public static func answer(in text: String) -> Bool? {
        let keys = words(in: text).keys.filter { !["alfred", "alfredo", "gracias", "favor", "por"].contains($0) }
        let phrase = keys.joined(separator: " ")
        if refusals.contains(phrase) { return false }
        return !keys.isEmpty && keys.count < 5 && phrase != "de" && keys.allSatisfy(yes.contains) ? true : nil
    }

    private static let refusals: Set = [
        "no", "dejalo", "dejala", "mejor no", "cancela", "nada", "ninguno", "ninguna", "no no", "no dejalo", "no lo borres", "no la borres",
        "no los borres", "no las borres", "dejalo asi", "ni se te ocurra",
    ]
    private static let yes: Set = [
        "si", "claro", "vale", "venga", "adelante", "correcto", "eso", "exacto", "ok", "okay", "okey", "hazlo", "confirmo", "borralo", "borrala",
        "borralos", "borralas", "eliminalo", "eliminala", "supuesto", "de", "acuerdo",
    ]

    /// La respuesta a "¿cuál?": "la segunda", "el último", "la de mañana", "el del dentista". Nil si no queda claro.
    public func choice(in text: String, among items: [Item]) -> Item? {
        var words = Self.words(in: text)
        if words.count > 1, Self.verb(in: words[0].key) != nil { words.removeFirst() }
        if let index = Self.ordinal(in: words.keys, count: items.count) { return items[index] }
        let found = matches(query(in: words), in: items)
        return found.count == 1 && items.count > 1 ? found[0] : nil
    }

    /// «Todos», «los dos» o «todos menos el del médico», cuando Alfred ha preguntado cuál. Nil si no habla de varios.
    public func selection(in text: String, among items: [Item]) -> [Item]? {
        let words = Self.words(in: text).filter { !["alfred", "por", "favor"].contains($0.key) }
        let except = words.firstIndex { ["menos", "excepto", "salvo"].contains($0.key) }
        let keys = Array(words[..<(except ?? words.count)]).keys
        let isAll = !Set(keys).isDisjoint(with: ["todos", "todas", "todo", "ambos", "ambas"])
            || (items.count == 2 && [["los", "dos"], ["las", "dos"]].contains(Array(keys.suffix(2))))
        let others: Set = [
            "si", "vale", "pues", "quiero", "que", "los", "las", "la", "lo", "mis", "de", "ellos", "ellas", "dos", "todos", "todas", "todo",
            "ambos", "ambas", "a", "vez", "juntos",
        ]
        guard isAll, keys.allSatisfy({ others.contains($0) || Self.kinds[$0] != nil || Self.verb(in: $0) != nil }) else { return nil }
        guard let except else { return items }
        guard let kept = choice(in: Array(words[(except + 1)...]).raw, among: items) else { return nil }
        return items.filter { $0 != kept }
    }

    /// «Los recordatorios», cuando Alfred pregunta qué borra.
    public static func kind(in text: String) -> Item.Kind? { words(in: text).lazy.compactMap { kinds[$0.key] }.first }

    /// «El primero», «la segunda», «el último».
    static func ordinal(in all: [String], count: Int) -> Int? {
        let small: Set = ["el", "la", "de", "los", "las", "pues", "numero", "alfred", "recordatorio", "evento", "alarma", "cita", "correo", "cuenta"]
        let keys = all.filter { !small.contains($0) }
        if keys.count == 1, count > 0 {
            if ["ultimo", "ultima"].contains(keys[0]) { return count - 1 }
            let names = [["primero", "primera", "primer", "uno", "1"], ["segundo", "segunda", "dos", "2"], ["tercero", "tercera", "tres", "3"], ["cuarto", "cuarta", "cuatro", "4"]]
            if let index = names.firstIndex(where: { $0.contains(keys[0]) }), index < count { return index }
        }
        return nil
    }

    /// Los que más se parecen a lo dicho: con todas sus palabras o, si no hay ninguno, con la mitad. No mira el tipo.
    public func matches(_ query: ItemQuery, in items: [Item]) -> [Item] {
        let small: Set = ["el", "la", "los", "las", "un", "una", "de", "del", "con", "a", "al", "y", "en", "mi", "mis", "para", "que", "por"]
        let wanted = Self.words(in: query.text).keys.filter { !small.contains($0) }
        let today = calendar.startOfDay(for: now)
        let near = items.filter { item in
            if let day = query.day {
                guard let date = item.date, calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day == day else { return false }
            }
            if let minute = query.minute {
                guard let date = item.date, item.hasTime, minuteOfDay(date) % 720 == minute % 720 else { return false }
            }
            return true
        }
        guard !wanted.isEmpty else { return near }
        func isSame(_ one: String, _ two: String) -> Bool {
            one == two || (min(one.count, two.count) > 3 && one.hasPrefix(two.prefix(max(4, two.count - 2))))
        }
        let scored = near.map { item in
            let keys = Self.words(in: item.title).keys
            return (item: item, hits: wanted.filter { key in keys.contains { isSame($0, key) } }.count)
        }
        let best = scored.filter { $0.hits == wanted.count }
        return (best.isEmpty ? scored.filter { $0.hits * 2 >= wanted.count } : best).map(\.item)
    }
}
