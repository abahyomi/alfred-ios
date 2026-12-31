import Foundation

/// Entiende frases en español sin conexión ni servicios de pago.
public struct CommandParser {
    let now: Date
    let calendar: Calendar

    public init(now: Date = Date(), calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
    }

    /// Entiende también lo que se apoya en la petición anterior: tras preguntar por el clima, «¿y mañana?» o «¿y en Madrid?».
    public func parse(_ text: String, after previous: Command?) -> Command {
        let command = parse(text)
        guard let previous else { return command }
        // Tras oír sus recordatorios, «bórralos» y «borra todo» hablan de ellos.
        if case .edit(var query, .delete) = command, query.kind == nil, query.text.isEmpty {
            let listed: Item.Kind? = switch previous {
            case .tasks: .reminder
            case .events: .event
            case .alarms: .alarm
            default: nil
            }
            let last = Self.words(in: text).last?.key ?? ""
            if listed != nil, query.isAll || (query.isLast && (last.hasSuffix("los") || last.hasSuffix("las"))) {
                query.kind = listed
                query.isAll = true
                return .edit(query, .delete)
            }
        }
        guard case .question = command else { return command }
        var words = Self.words(in: text)
        guard words.first?.key == "y" else { return command }
        words.removeFirst()
        let period = self.period(in: words.map(\.key))
        let city = self.city(in: words)
        let linking: Set = ["para", "el", "la", "en", "por", "que", "pasado", "manana", "hoy", "semana", "esta", "toda", "tarde", "noche"]
        let cityWords = Set(Self.words(in: city ?? "").map(\.key))
        guard period != nil || city != nil, words.allSatisfy({
            linking.contains($0.key) || Self.weekdays[$0.key] != nil || cityWords.contains($0.key)
        }) else { return command }

        switch previous {
        case .weather(let oldPeriod, let oldCity): return .weather(period ?? oldPeriod, city: city ?? oldCity)
        case .tasks where city == nil: return .tasks(period ?? .today)
        case .events(_, let importantOnly) where city == nil: return .events(period ?? .today, importantOnly: importantOnly)
        case .summary where city == nil: return .summary(period ?? .today)
        default: return command
        }
    }

    private static let farewells: Set = [
        "para", "para ya", "para de escuchar", "deja de escuchar", "deja de escucharme", "ya no escuches", "no escuches mas",
        "adios", "hasta luego", "hasta manana", "hasta pronto", "chao", "chau", "chao chao", "eso es todo", "eso es todo por hoy", "nada mas",
        "no nada mas", "ya esta", "callate", "silencio", "basta", "basta ya", "stop", "termina", "descansa", "apagate",
        "desconectate", "duermete", "no gracias", "nada",
        "dejalo", "cancela",
    ]

    /// "Vale, para, Alfred" o "gracias, eso es todo": solo cuenta si no se dice nada más.
    private static func isFarewell(_ keys: [String]) -> Bool {
        let courtesies: Set = ["vale", "bueno", "ok", "ya", "gracias", "muchas", "alfred", "alfredo"]
        var keys = keys[...]
        while keys.count > 1, let last = keys.last, ["alfred", "alfredo"].contains(last) { keys.removeLast() }
        if keys.suffix(2) == ["por", "favor"] { keys.removeLast(2) }
        while !keys.isEmpty {
            if farewells.contains(keys.joined(separator: " ")) { return true }
            guard courtesies.contains(keys.removeFirst()) else { return false }
        }
        return false
    }

    /// "Gracias" y "vale, perfecto" terminan la conversación; un "vale" suelto solo dice que se ha entendido.
    private static func closing(_ keys: [String]) -> Command? {
        let polite: Set = [
            "vale", "perfecto", "gracias", "muchas", "muchisimas", "mil", "genial", "ok", "okay", "okey", "muy", "bien", "bueno",
            "estupendo", "fenomenal", "listo", "ya", "de", "acuerdo", "por", "todo", "la", "tu", "ayuda", "alfred", "alfredo", "si",
        ]
        guard keys.count <= 7, keys.allSatisfy(polite.contains) else { return nil }
        return keys.contains(where: ["gracias", "perfecto", "listo"].contains) ? .thanks : .acknowledgment
    }

    private static let wellbeing: Set = [
        "como estas", "como estas hoy", "que tal", "que tal estas", "que tal todo", "como te va", "como va", "como va todo", "como andas",
    ]

    /// "Cómo estás, Alfred" o "qué tal": pregunta por él, sin pedir nada.
    static func asksHowAlfredIs(_ keys: [String]) -> Bool {
        let courtesies: Set = ["hola", "oye", "buenas", "buenos", "dias", "tardes", "noches", "alfred", "alfredo", "y", "tu"]
        return wellbeing.contains(keys.filter { !courtesies.contains($0) }.joined(separator: " "))
    }

    /// Un saludo y nada más.
    static func isGreeting(_ keys: [String]) -> Bool {
        let hellos: Set = ["hola", "buenas", "buenos dias", "buenas tardes", "buenas noches", "hola buenas"]
        let phrase = keys.joined(separator: " ")
        return asksHowAlfredIs(keys) || hellos.contains(phrase) || (phrase.hasPrefix("hola ") && hellos.contains(String(phrase.dropFirst(5))))
    }

    public func parse(_ text: String) -> Command {
        var words = Self.words(in: text)
        if Self.asksHowAlfredIs(words.map(\.key)) { return .greeting }
        // "Oye Alfred, ..." o "Hola Alfred, ...": el saludo no forma parte de la petición.
        let fillers: Set = ["hola", "oye", "alfred", "alfredo", "buenas", "buenos", "dias", "tardes", "noches", "por", "favor"]
        while let first = words.first, fillers.contains(first.key),
              // El "por" de "por favor" sobra; el de "por qué", no.
              !(first.key == "por" && words.dropFirst().first?.key != "favor") { words.removeFirst() }
        if words.isEmpty { return .greeting }
        if Self.isFarewell(words.map(\.key)) { return .stop }
        if let closing = Self.closing(words.map(\.key)) { return closing }

        if let search = parseSearch(words) { return search }
        if Self.asksToWrite(words.map(\.key)) { return .cannotWrite }
        if let order = parseOrder(words) { return order }
        if let reminder = parseReminder(words) { return reminder }

        let keys = words.map(\.key)
        let set = Set(keys)
        let period = self.period(in: keys)
        let isPersonal = !set.isDisjoint(with: ["tengo", "mi", "mis", "me"])

        if set.isSubset(of: ["que", "hora", "es", "son", "la", "tienes", "dime", "ahora", "me", "dices"]),
           set.contains("hora") { return .time }
        if set.isSubset(of: ["que", "dia", "fecha", "es", "hoy", "a", "estamos", "de", "la", "dime", "en"]),
           set.contains("dia") || set.contains("fecha"), !set.isSuperset(of: ["de", "dia"]) { return .date }
        if keys == ["ayuda"] || Self.contains(keys, ["que", "puedes", "hacer"]) || Self.contains(keys, ["que", "sabes", "hacer"]) {
            return .help
        }

        // "¿Qué es la lluvia?" o "¿Quién inventó el calendario?" preguntan por el mundo, no por la agenda.
        let isDefinition = ["es", "son", "fue", "significa", "era"].contains(keys.dropFirst().first ?? "")
            && ["que", "quien", "quienes"].contains(keys[0])
        let isGeneral = !isPersonal && (isDefinition || [
            "quien", "quienes", "cuanto", "cuantos", "cuanta", "cuantas", "cuando", "donde", "por", "como", "cual", "cuales",
        ].contains(keys[0]))

        let weatherWords: Set = [
            "clima", "llover", "llueve", "llovera", "lluvia", "temperatura", "paraguas",
            "grados", "nevar", "nieva", "pronostico", "chubasquero", "abrigo", "chaqueta",
        ]
        let asksTime = set.contains("tiempo") && !set.contains("tengo") && !set.contains("cuanto") && !set.contains("mucho")
            && (keys.count <= 2 || period != nil || !set.isDisjoint(with: ["hace", "hara", "esta"]))
        let asksWeather = !set.isDisjoint(with: weatherWords) || asksTime
            || (set.contains("hace") && !set.isDisjoint(with: ["frio", "calor", "sol", "viento"]))
        let isWeatherNow = period != nil || !set.isDisjoint(with: ["hace", "va", "esta", "hay"])
        if asksWeather, !isDefinition, !isGeneral || isWeatherNow {
            return .weather(period ?? .today, city: city(in: words))
        }
        if isGeneral { return .question(text) }
        if !isDefinition, let mail = Self.mailQuery(in: keys, isPersonal: isPersonal, isToday: period == .today) { return .mail(mail) }
        if !isDefinition, Self.asksForChats(keys, isPersonal: isPersonal) { return .chats }

        let asksTasks = !set.isDisjoint(with: [
            "tarea", "tareas", "recordatorio", "recordatorios", "pendiente", "pendientes",
        ]) || (set.contains("hacer") && set.contains("tengo")) || Self.contains(keys, ["me", "toca"]) || Self.contains(keys, ["me", "queda"])
        let asksEvents = !set.isDisjoint(with: [
            "evento", "eventos", "cita", "citas", "reunion", "reuniones", "calendario",
        ]) && (isPersonal || city(in: words) == nil)
        if asksTasks && asksEvents { return .summary(period ?? .today) }
        if asksTasks { return .tasks(period ?? .today) }
        if asksEvents {
            let important = set.contains("importante") || set.contains("importantes")
            // Sin fecha, "eventos importantes" tiene más sentido para toda la semana.
            return .events(period ?? (important ? .week : .today), importantOnly: important)
        }

        let asksAgenda = !set.isDisjoint(with: ["agenda", "resumen", "planes"])
            && (keys.count <= 2 || period != nil || isPersonal || set.contains("dia"))
        let asksWhatIHave = keys.suffix(2) == ["que", "tengo"]
            || (set.contains("tengo") && period != nil) || Self.contains(keys, ["estoy", "libre"])
            || (period != nil && (Self.contains(keys, ["que", "hay"]) || Self.contains(keys, ["mi", "dia"])) && keys.count <= 5)
        if asksAgenda || asksWhatIHave { return .summary(period ?? .today) }
        return .question(text)
    }

    /// "¿Quién pintó Las Meninas?": pregunta por el mundo sin ninguna duda.
    public static func isClearQuestion(_ text: String) -> Bool {
        let keys = words(in: text).map(\.key)
        guard let first = keys.first else { return false }
        let asks = ["quien", "quienes", "cual", "cuales", "cuando", "cuanto", "cuantos", "cuanta", "cuantas", "donde", "busca", "buscame"]
        return (asks.contains(first) || keys.starts(with: ["por", "que"]) || keys.starts(with: ["que", "es"]))
            && Set(keys).isDisjoint(with: ["me", "mi", "mis", "tengo", "debo", "estoy", "hoy", "manana"])
    }

    private static let vocabulary: Set = [
        "que", "cual", "cuales", "cuantos", "cuantas", "como", "tengo", "tenemos", "hay", "mi", "mis", "me", "dime", "leeme", "ensename", "dame", "ver", "son",
        "el", "la", "los", "las", "lo", "de", "del", "al", "para", "por", "en", "a", "y", "un", "una", "algun", "alguna", "algo", "todo", "todas", "todos",
        "hoy", "manana", "pasado", "semana", "dia", "tarde", "noche", "esta", "este", "proximo", "ahora", "favor", "alfred", "oye", "hola",
        "tarea", "tareas", "recordatorio", "recordatorios", "pendiente", "pendientes", "evento", "eventos", "cita", "citas", "reunion", "reuniones",
        "calendario", "importante", "importantes", "agenda", "resumen", "planes", "hacer", "lista", "libre", "estoy",
        "clima", "tiempo", "hace", "hara", "va", "llover", "llueve", "llovera", "lluvia", "frio", "calor", "sol", "viento", "temperatura", "grados", "paraguas",
    ]

    /// Si las reglas no dejan duda de lo que se pide. Si la dejan, conviene que decida el modelo del dispositivo, si lo hay:
    /// "tengo médico mañana a las once" no pregunta por la agenda.
    public func isCertain(_ command: Command, for text: String) -> Bool {
        switch command {
        case .question: return Self.isClearQuestion(text)
        case .edit(let query, _): return query.isSure || query.isLast
        case .createReminder(let title, _, _): return title.isEmpty || ReminderPhrases.asks(Self.words(in: text))
        case .tasks, .events, .summary, .weather:
            let words = Self.words(in: text)
            let city = Set(Self.words(in: self.city(in: words) ?? "").map(\.key))
            return words.allSatisfy { Self.vocabulary.contains($0.key) || Self.weekdays[$0.key] != nil || city.contains($0.key) }
        default: return true
        }
    }

    /// Si a la frase le falta el final: acaba en "que" o "para", o pide un recordatorio sin decir de qué.
    public static func seemsUnfinished(_ text: String) -> Bool {
        let keys = words(in: text).map(\.key)
        guard keys.count > 1 || keys.first != "para", let last = keys.last else { return false }
        let links: Set = ["que", "de", "del", "para", "a", "al", "el", "la", "las", "los", "un", "una", "y", "en", "con", "por", "mi", "su", "o"]
        if links.contains(last) { return true }
        // "Cuando diga modo trabajo...": falta qué hacer.
        if case .order(_, "") = Lessons().request(in: text) { return true }
        if case .createReminder(let title, _, _) = CommandParser().parse(text) { return title.isEmpty }
        return false
    }

    private static func contains(_ keys: [String], _ phrase: [String]) -> Bool {
        keys.indices.contains { keys[$0...].starts(with: phrase) }
    }

    /// "Busca en Google quién ganó la liga" pide buscar aunque hable de fechas o del tiempo.
    private func parseSearch(_ words: [Word]) -> Command? {
        let openings: [[String]] = [
            ["busca", "en", "google"], ["buscame", "en", "google"], ["busca", "en", "internet"],
            ["buscame", "en", "internet"], ["pregunta", "a", "google"], ["busca"], ["buscame"], ["googlea"],
        ]
        let keys = words.map(\.key)
        guard let opening = openings.first(where: { keys.starts(with: $0) }), words.count > opening.count else { return nil }
        return .question(words.dropFirst(opening.count).map(\.raw).joined(separator: " "))
    }

    // MARK: - Palabras

    struct Word: Equatable {
        /// Tal como se dijo, para títulos y ciudades.
        let raw: String
        /// En minúsculas y sin tildes, para comparar.
        let key: String
    }

    static func words(in text: String) -> [Word] {
        text.split(whereSeparator: \.isWhitespace).compactMap { piece in
            let raw = piece.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!¡?¿\"“”()"))
            guard !raw.isEmpty else { return nil }
            return Word(raw: raw, key: normalize(raw))
        }
    }

    static func normalize(_ text: String) -> String {
        text.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "es_ES"))
    }

    // MARK: - Fechas de las preguntas

    private static let weekdays = [
        "domingo": 1, "lunes": 2, "martes": 3, "miercoles": 4, "jueves": 5, "viernes": 6, "sabado": 7,
    ]

    private func offset(toWeekday weekday: Int) -> Int {
        (weekday - calendar.component(.weekday, from: now) + 7) % 7
    }

    /// "mañana" es un día salvo en "la mañana" o "esta mañana".
    private static func isTomorrow(_ keys: [String], at index: Int) -> Bool {
        keys[index] == "manana" && (index == 0 || !["la", "esta"].contains(keys[index - 1]))
    }

    private func period(in keys: [String]) -> Period? {
        if keys.contains("semana") { return .week }
        for index in keys.indices {
            if let weekday = Self.weekdays[keys[index]] { return .day(offset(toWeekday: weekday)) }
            if keys[index] == "hoy" { return .today }
            if Self.isTomorrow(keys, at: index) {
                return .day(index > 0 && keys[index - 1] == "pasado" ? 2 : 1)
            }
        }
        return nil
    }

    // MARK: - Ciudad

    private func city(in words: [Word]) -> String? {
        let stops: Set = [
            "hoy", "manana", "pasado", "esta", "este", "semana", "por", "para", "ahora", "ahorita",
            "va", "hace", "hara", "el", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo",
        ]
        let notCities: Set = ["casa", "el", "la", "la calle", "la tarde", "la noche"]
        for index in words.indices where words[index].key == "en" {
            var city: [Word] = []
            for word in words[(index + 1)...] {
                // "El" puede empezar el nombre de una ciudad ("El Paso"), pero no seguirlo.
                if stops.contains(word.key), !(city.isEmpty && word.key == "el") { break }
                city.append(word)
            }
            let key = city.map(\.key).joined(separator: " ")
            if !city.isEmpty, !notCities.contains(key) {
                return city.map(\.raw).joined(separator: " ")
            }
        }
        return nil
    }

    // MARK: - Crear recordatorios

    private func parseReminder(_ words: [Word]) -> Command? {
        let errand = ReminderPhrases.errand(in: ReminderPhrases.simplify(words)) { words in
            var words = words
            let when = extractDate(from: &words)
            return when.date != nil && words.allSatisfy { ["para", "el", "de"].contains($0.key) }
        }
        guard var rest = errand else { return nil }

        let when = extractDate(from: &rest)
        let links: Set = ["que", "para", "de", "a", "del", "me"]
        while let first = rest.first, links.contains(first.key) { rest.removeFirst() }
        // "Que tengo que llamar a Ana" es "llamar a Ana".
        for duty in [["tengo", "que"], ["hay", "que"], ["he", "de"], ["debo"]] where rest.count > duty.count && rest.map(\.key).starts(with: duty) {
            rest.removeFirst(duty.count)
        }
        while let last = rest.last, ["que", "para", "de", "a", "el", "la", "y"].contains(last.key) { rest.removeLast() }
        // "Recuérdame que tengo hoy", sin tilde, también es una pregunta.
        if rest.map(\.key) == ["tengo"] { return nil }

        let title = rest.map(\.raw).joined(separator: " ")
        return .createReminder(title: title.prefix(1).uppercased() + title.dropFirst(),
                               due: when.date, hasTime: when.hasTime)
    }

    /// La respuesta a "¿a qué hora te aviso?": "a las cinco", "mañana a las 9", "en diez minutos" o solo "mañana".
    /// `day` es el día ya elegido. Devuelve nil si la frase habla de otra cosa.
    public func reminderDate(in text: String, day: Date?) -> (date: Date, hasTime: Bool)? {
        var words = ReminderPhrases.simplify(Self.words(in: text))
        let courtesies: Set = ["alfred", "pues", "vale", "si", "mejor", "ponlo", "avisame", "recuerdamelo", "sobre", "para"]
        words.removeAll { courtesies.contains($0.key) }
        func insert(_ texts: [String], at index: Int) { words.insert(contentsOf: texts.map { Word(raw: $0, key: $0) }, at: index) }
        if let first = words.first?.key {
            // "Las cinco" o "5 y media".
            if first == "las" || words.map(\.key).starts(with: ["la", "una"]) { insert(["a"], at: 0) }
            else if Self.number(String(first.prefix { $0 != ":" })) != nil { insert(["a", "las"], at: 0) }
        }
        let offset = day.flatMap {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: $0)).day
        }
        let count = words.count
        let when = extractDate(from: &words, defaultDay: offset)
        guard let date = when.date, words.count < count, words.isEmpty else { return nil }
        return (date, when.hasTime)
    }

    /// Lo que se contesta a "¿a qué hora te aviso?" sin dar una hora.
    public enum TimeRefusal: Sendable { case anyTime, noNotice }

    public static func refusal(in text: String) -> TimeRefusal? {
        let answer = words(in: text).map(\.key).filter { $0 != "alfred" && $0 != "gracias" }.joined(separator: " ")
        if ["no", "sin aviso", "no hace falta", "no me avises", "nunca"].contains(answer) { return .noNotice }
        let any = [
            "da igual", "me da igual", "cualquiera", "a cualquier hora", "cualquier hora", "cuando quieras", "cuando sea",
            "la que quieras", "a la que quieras", "elige tu", "tu eliges", "decide tu", "no se", "no lo se", "ponla tu", "tu mismo",
        ]
        return any.contains(answer) ? .anyTime : nil
    }

    private static let numbers = [
        "una": 1, "un": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9,
        "diez": 10, "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "dieciseis": 16, "diecisiete": 17,
        "dieciocho": 18, "diecinueve": 19, "veinte": 20, "veintiuna": 21, "veintiun": 21, "veintiuno": 21, "veintidos": 22,
        "veintitres": 23, "veinticuatro": 24, "veinticinco": 25, "veintiseis": 26, "veintisiete": 27, "veintiocho": 28,
        "veintinueve": 29, "treinta": 30, "cuarenta": 40, "cincuenta": 50, "primero": 1, "uno": 1,
    ]

    static func number(_ key: String) -> Int? { Int(key) ?? numbers[key] }

    /// Saca la fecha y la hora de la frase y deja en `words` solo el título.
    func extractDate(from words: inout [Word], defaultDay: Int? = nil) -> (date: Date?, hasTime: Bool) {
        if let date = extractDelay(from: &words) { return (date, true) }

        var time = extractTime(from: &words)
        let part = extractDayPart(from: &words)
        if let part {
            if let spoken = time {
                // "Esta tarde a las 5"
                if spoken.isAmbiguous, part.hour >= 12, spoken.hour < 12 { time?.hour += 12 }
                time?.isAmbiguous = false
            } else {
                time = SpokenTime(hour: part.hour, minute: 0, isAmbiguous: false)
            }
        }
        let day = extractCalendarDay(from: &words) ?? extractNamedDay(from: &words) ?? defaultDay
        guard time != nil || day != nil else { return (nil, false) }
        let today = calendar.startOfDay(for: now)
        let base = calendar.date(byAdding: .day, value: day ?? 0, to: today)!
        guard let time else { return (base, false) }

        func at(_ hour: Int, on date: Date) -> Date {
            calendar.date(bySettingHour: hour, minute: time.minute, second: 0, of: date)!
        }
        var hour = time.hour
        if time.isAmbiguous {
            // Sin "de la mañana" ni "de la tarde": de 1 a 7 suele ser por la tarde.
            if hour < 8 { hour += 12 }
            else if (day ?? 0) == 0, at(hour, on: base) <= now, hour < 12 { hour += 12 }
        }
        var date = at(hour, on: base)
        // "Esta tarde", dicho cuando ya son las seis.
        if let part, part.isToday || day == 0, day ?? 0 == 0, date <= now { return (soon(minutes: 30), true) }
        if day == nil, date <= now {
            // Hoy ya ha pasado: mañana, y de 8 a 11 otra vez por la mañana.
            if time.isAmbiguous, time.hour >= 8 { hour = time.hour }
            date = at(hour, on: calendar.date(byAdding: .day, value: 1, to: base)!)
        }
        return (date, true)
    }

    /// "hoy", "pasado mañana", "el lunes". Devuelve los días que faltan.
    func extractNamedDay(from words: inout [Word]) -> Int? {
        let keys = words.map(\.key)
        for index in keys.indices {
            let weekday = Self.weekdays[keys[index]]
            var start = index
            let day: Int
            if keys[index] == "hoy" {
                day = 0
            } else if Self.isTomorrow(keys, at: index) {
                let isAfter = index > 0 && keys[index - 1] == "pasado"
                day = isAfter ? 2 : 1
                if isAfter { start -= 1 }
            } else if let weekday, index > 0, ["el", "este", "proximo"].contains(keys[index - 1]) {
                // Un recordatorio para "el lunes" dicho en lunes es para el siguiente.
                let days = offset(toWeekday: weekday)
                day = days == 0 ? 7 : days
                start -= 1
                if keys[start] == "proximo", start > 0, keys[start - 1] == "el" { start -= 1 }
            } else if let weekday, index == 0 || index == keys.count - 1 {
                // "Reunión con Ana, lunes"
                let days = offset(toWeekday: weekday)
                day = days == 0 ? 7 : days
            } else { continue }
            // "para mañana", "para el lunes"
            if start > 0, keys[start - 1] == "para" { start -= 1 }
            words.removeSubrange(start...index)
            return day
        }
        return nil
    }

    private static let months = [
        "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre",
    ]

    /// "en tres días", "el 5 de enero", "el día 5". Devuelve los días que faltan.
    func extractCalendarDay(from words: inout [Word]) -> Int? {
        let keys = words.map(\.key)
        let today = calendar.startOfDay(for: now)
        for index in keys.indices {
            if ["dia", "dias"].contains(keys[index]), index >= 2, let amount = Self.number(keys[index - 1]) {
                let isInside = keys[index - 2] == "de" && index >= 3 && keys[index - 3] == "dentro"
                guard keys[index - 2] == "en" || isInside else { continue }
                words.removeSubrange((index - (isInside ? 3 : 2))...index)
                return amount
            }
            guard keys[index] == "el", index + 1 < keys.count else { continue }
            let hasWord = keys[index + 1] == "dia"
            let position = index + (hasWord ? 2 : 1)
            guard position < keys.count, let number = Self.number(keys[position]), (1...31).contains(number) else { continue }
            var end = position
            var date = DateComponents(day: number)
            if position + 2 < keys.count, keys[position + 1] == "de", let month = Self.months.firstIndex(of: keys[position + 2]) {
                date.month = month + 1
                end = position + 2
            } else if !hasWord {
                // "El 5" sin mes puede ser "el 5 estrellas": solo vale al final o antes de la hora.
                guard position == keys.count - 1 || ["a", "por"].contains(keys[position + 1]) else { continue }
            }
            guard let next = calendar.nextDate(after: today.addingTimeInterval(-1), matching: date, matchingPolicy: .strict) else { continue }
            words.removeSubrange(index...end)
            return calendar.dateComponents([.day], from: today, to: next).day
        }
        return nil
    }

    /// La hora que Alfred elige si la persona no dice ninguna: las 9, las 17 o las 21, la primera que quede a más de una hora.
    public func sensibleTime(on day: Date?) -> Date {
        let first = max(day.map(calendar.startOfDay) ?? now, calendar.startOfDay(for: now))
        let times = (0...1).flatMap { offset in
            Self.dayPartHours.map { hour in
                let date = calendar.date(byAdding: .day, value: offset, to: first)!
                return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date)!
            }
        }
        return times.first { $0 > now.addingTimeInterval(3600) }!
    }

    private static let dayPartHours = [9, 17, 21]

    private func soon(minutes: Int) -> Date { now.addingTimeInterval(Double(minutes) * 60) }

    /// "por la mañana" (9:00), "esta tarde" (17:00), "por la noche" (21:00), "al mediodía" (12:00)
    func extractDayPart(from words: inout [Word]) -> (hour: Int, isToday: Bool)? {
        let hours = ["manana": Self.dayPartHours[0], "tarde": Self.dayPartHours[1], "noche": Self.dayPartHours[2]]
        let keys = words.map(\.key)
        for index in keys.indices.dropFirst() {
            if keys[index] == "mediodia", ["al", "a"].contains(keys[index - 1]) {
                words.removeSubrange((index - 1)...index)
                return (12, false)
            }
            guard let hour = hours[keys[index]] else { continue }
            if keys[index - 1] == "esta" {
                words.removeSubrange((index - 1)...index)
                return (hour, true)
            }
            if index >= 2, keys[index - 1] == "la", ["por", "en"].contains(keys[index - 2]) {
                words.removeSubrange((index - 2)...index)
                return (hour, false)
            }
        }
        return nil
    }

    /// Expresiones sin hora exacta y los minutos que se esperan.
    private static let vagueDelays: [(phrase: [String], minutes: Int)] = [
        (["dentro", "de", "un", "ratito"], 10), (["dentro", "de", "un", "rato"], 30), (["en", "un", "ratito"], 10),
        (["en", "un", "rato"], 30), (["en", "seguida"], 10), (["enseguida"], 10), (["mas", "tarde"], 120), (["luego"], 120),
    ]

    /// "en 10 minutos", "dentro de una hora", "en media hora", "en un rato"
    func extractDelay(from words: inout [Word]) -> Date? {
        let keys = words.map(\.key)
        for delay in Self.vagueDelays {
            let size = delay.phrase.count
            // Solo al principio o al final: en "luego" de en medio puede ir parte del recado.
            for start in [0, keys.count - size] where start >= 0 && keys.count >= size && Array(keys[start..<(start + size)]) == delay.phrase {
                words.removeSubrange(start..<(start + size))
                return soon(minutes: delay.minutes)
            }
        }
        for unit in keys.indices where ["minuto", "minutos", "hora", "horas"].contains(keys[unit]) {
            guard unit >= 2 else { continue }
            let isHour = keys[unit].hasPrefix("hora")
            let minutes: Int
            if isHour, keys[unit - 1] == "media" {
                minutes = 30
            } else if let amount = Self.number(keys[unit - 1]) {
                minutes = isHour ? amount * 60 : amount
            } else { continue }
            let start: Int
            if keys[unit - 2] == "en" { start = unit - 2 }
            else if unit >= 3, keys[unit - 3] == "dentro", keys[unit - 2] == "de" { start = unit - 3 }
            else { continue }
            words.removeSubrange(start...unit)
            return now.addingTimeInterval(Double(minutes) * 60)
        }
        return nil
    }

    struct SpokenTime { var hour: Int; var minute: Int; var isAmbiguous: Bool }

    /// "a las 5", "a las cinco y media", "a las 17:30", "a las 8 de la tarde", "a la 1 menos cuarto"
    func extractTime(from words: inout [Word]) -> SpokenTime? {
        let keys = words.map(\.key)
        for start in keys.indices where keys[start] == "a" && start + 2 < keys.count {
            guard ["las", "la"].contains(keys[start + 1]) else { continue }
            let parts = keys[start + 2].split(whereSeparator: { ":.h".contains($0) }).map(String.init)
            guard let first = parts.first, var hour = Self.number(first), (0...23).contains(hour) else { continue }
            var minute = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
            guard (0...59).contains(minute) else { continue }
            var next = start + 3

            if next + 1 < keys.count, ["y", "menos"].contains(keys[next]) {
                let spoken = keys[next + 1] == "media" ? 30
                    : keys[next + 1] == "cuarto" ? 15
                    : Self.number(keys[next + 1])
                if let spoken, spoken < 60 {
                    if keys[next] == "y" {
                        minute = spoken
                    } else {
                        minute = 60 - spoken
                        hour = (hour + 23) % 24
                    }
                    next += 2
                }
            }

            var isAmbiguous = (1...12).contains(hour) && !first.hasPrefix("0")
            if next + 2 < keys.count, ["de", "por"].contains(keys[next]), keys[next + 1] == "la",
               ["manana", "tarde", "noche", "madrugada"].contains(keys[next + 2]) {
                let isLate = ["tarde", "noche"].contains(keys[next + 2])
                if isLate, hour < 12 { hour += 12 }
                else if hour == 12, keys[next + 2] != "tarde" { hour = 0 }
                isAmbiguous = false
                next += 3
            }
            if isAmbiguous, hour == 12 { isAmbiguous = false }
            words.removeSubrange(start..<next)
            return SpokenTime(hour: hour, minute: minute, isAmbiguous: isAmbiguous)
        }
        return nil
    }
}
