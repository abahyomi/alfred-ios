import Foundation

/// Entiende frases en español sin conexión ni servicios de pago.
public struct CommandParser {
    private let now: Date
    private let calendar: Calendar

    public init(now: Date = Date(), calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
    }

    public func parse(_ text: String) -> Command {
        var words = Self.words(in: text)
        // "Oye Alfred, ..." o "Hola Alfred, ...": el saludo no forma parte de la petición.
        let hadGreeting = words.first.map { ["hola", "buenas", "buenos"].contains($0.key) } ?? false
        let fillers: Set = ["hola", "oye", "alfred", "alfredo", "buenas", "buenos", "dias", "tardes", "noches", "por", "favor"]
        while let first = words.first, fillers.contains(first.key),
              // El "por" de "por favor" sobra; el de "por qué", no.
              !(first.key == "por" && words.dropFirst().first?.key != "favor") { words.removeFirst() }
        if words.isEmpty { return hadGreeting ? .greeting : .question(text) }

        if let search = parseSearch(words) { return search }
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
            "grados", "nevar", "nieva", "pronostico",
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

        let asksTasks = !set.isDisjoint(with: [
            "tarea", "tareas", "recordatorio", "recordatorios", "pendiente", "pendientes",
        ]) || (set.contains("hacer") && set.contains("tengo"))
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
            || (set.contains("tengo") && period != nil)
        if asksAgenda || asksWhatIHave { return .summary(period ?? .today) }
        return .question(text)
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

    private static let reminderOpenings: [[String]] = [
        ["recuerdame"], ["recordarme"], ["apunta"], ["apuntame"], ["anota"], ["anotame"],
        ["crea", "un", "recordatorio"], ["pon", "un", "recordatorio"], ["ponme", "un", "recordatorio"],
        ["anade", "un", "recordatorio"], ["agrega", "un", "recordatorio"],
        ["crea", "una", "tarea"], ["pon", "una", "tarea"], ["anade", "una", "tarea"],
        ["agrega", "una", "tarea"], ["nueva", "tarea"], ["nuevo", "recordatorio"],
        ["anade"], ["anademe"], ["agrega"], ["agregame"],
    ]

    private func parseReminder(_ words: [Word]) -> Command? {
        let keys = words.map(\.key)
        guard let opening = Self.reminderOpenings
            .filter({ keys.starts(with: $0) })
            .max(by: { $0.count < $1.count }) else { return nil }
        var rest = Array(words.dropFirst(opening.count))
        // "Recuérdame mis tareas" es una pregunta, no un recordatorio nuevo.
        if rest.first?.key == "mis" { return nil }

        let when = extractDate(from: &rest)
        while let first = rest.first, ["que", "para", "de", "a"].contains(first.key) { rest.removeFirst() }
        while let last = rest.last, ["que", "para", "de", "a", "el", "la"].contains(last.key) { rest.removeLast() }
        // "Recuérdame qué tengo hoy" también es una pregunta.
        if rest.map(\.key) == ["tengo"] { return nil }

        let title = rest.map(\.raw).joined(separator: " ")
        return .createReminder(title: title.prefix(1).uppercased() + title.dropFirst(),
                               due: when.date, hasTime: when.hasTime)
    }

    private static let numbers = [
        "una": 1, "un": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7,
        "ocho": 8, "nueve": 9, "diez": 10, "once": 11, "doce": 12, "quince": 15, "veinte": 20,
        "treinta": 30, "cuarenta": 40,
    ]

    private static func number(_ key: String) -> Int? { Int(key) ?? numbers[key] }

    /// Saca la fecha y la hora de la frase y deja en `words` solo el título.
    private func extractDate(from words: inout [Word]) -> (date: Date?, hasTime: Bool) {
        if let date = extractDelay(from: &words) { return (date, true) }

        let time = extractTime(from: &words)
        var day: Int?
        var index = 0
        while index < words.count {
            let keys = words.map(\.key)
            let weekday = Self.weekdays[keys[index]]
            var removed = index..<(index + 1)
            if keys[index] == "hoy" {
                day = 0
            } else if Self.isTomorrow(keys, at: index) {
                let isAfter = index > 0 && keys[index - 1] == "pasado"
                day = isAfter ? 2 : 1
                if isAfter { removed = (index - 1)..<(index + 1) }
            } else if let weekday, index > 0, ["el", "este", "proximo"].contains(keys[index - 1]) {
                // Un recordatorio para "el lunes" dicho en lunes es para el siguiente.
                let days = offset(toWeekday: weekday)
                day = days == 0 ? 7 : days
                var start = index - 1
                if keys[start] == "proximo", start > 0, keys[start - 1] == "el" { start -= 1 }
                removed = start..<(index + 1)
            } else {
                index += 1
                continue
            }
            // "para mañana", "para el lunes"
            let start = removed.lowerBound
            if start > 0, keys[start - 1] == "para" { removed = (start - 1)..<removed.upperBound }
            words.removeSubrange(removed)
            break
        }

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
        if day == nil, date <= now {
            // Hoy ya ha pasado: mañana, y de 8 a 11 otra vez por la mañana.
            if time.isAmbiguous, time.hour >= 8 { hour = time.hour }
            date = at(hour, on: calendar.date(byAdding: .day, value: 1, to: base)!)
        }
        return (date, true)
    }

    /// "en 10 minutos", "dentro de una hora", "en media hora"
    private func extractDelay(from words: inout [Word]) -> Date? {
        let keys = words.map(\.key)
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

    private struct SpokenTime { var hour: Int; var minute: Int; var isAmbiguous: Bool }

    /// "a las 5", "a las cinco y media", "a las 17:30", "a las 8 de la tarde", "a la 1 menos cuarto"
    private func extractTime(from words: inout [Word]) -> SpokenTime? {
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
