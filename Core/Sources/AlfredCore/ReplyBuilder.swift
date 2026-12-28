import Foundation

public struct TaskItem: Equatable, Sendable {
    public let title: String
    public let due: Date?
    public let hasTime: Bool

    public init(title: String, due: Date?, hasTime: Bool) {
        self.title = title
        self.due = due
        self.hasTime = hasTime
    }
}

public struct EventItem: Equatable, Sendable {
    public let title: String
    public let start: Date
    public let isAllDay: Bool
    public let isImportant: Bool

    public init(title: String, start: Date, isAllDay: Bool, isImportant: Bool) {
        self.title = title
        self.start = start
        self.isAllDay = isAllDay
        self.isImportant = isImportant
    }
}

/// Redacta las respuestas que se muestran y se leen en voz alta.
public struct ReplyBuilder {
    private let now: Date
    private let calendar: Calendar

    public init(now: Date = Date(), calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
    }

    public func tasks(_ all: [TaskItem], period: Period) -> String {
        let range = period.interval(from: now, calendar: calendar)
        let dated = all.filter { $0.due != nil }.sorted { $0.due! < $1.due! }
        let due = dated.filter { $0.due! >= range.start && $0.due! < range.end }
        let today = calendar.startOfDay(for: now)
        let overdue = dated.filter { $0.due! < today }
        let undated = all.count - dated.count

        var sentences: [String] = []
        if due.isEmpty {
            sentences.append("No tienes tareas para \(name(period)).")
        } else {
            let list = due.map { task in
                task.title + when(task.due!, hasTime: task.hasTime, period: period)
            }
            sentences.append("Tienes \(count(due.count, "una tarea", "tareas")) para \(name(period)): \(join(list)).")
        }
        if period == .today || period == .week {
            if !overdue.isEmpty {
                sentences.append("Además, \(count(overdue.count, "una atrasada", "atrasadas")): \(join(overdue.map(\.title))).")
            }
            if undated > 0 {
                sentences.append("Y \(count(undated, "una tarea", "tareas")) sin fecha.")
            }
        }
        return sentences.joined(separator: " ")
    }

    public func events(_ all: [EventItem], period: Period, importantOnly: Bool) -> String {
        let important = all.filter(\.isImportant)
        // Si nada parece importante, mejor contarlo todo que callarse un evento.
        let shown = (importantOnly && !important.isEmpty ? important : all).sorted { $0.start < $1.start }
        guard !shown.isEmpty else { return "No tienes eventos para \(name(period))." }

        let list = shown.map { $0.title + when($0.start, hasTime: !$0.isAllDay, period: period) }
        let body = "\(count(shown.count, "un evento", "eventos"))"
        if importantOnly, important.isEmpty {
            return "No veo ninguno marcado como importante, pero tienes \(body) para \(name(period)): \(join(list))."
        }
        let adjective = importantOnly ? (shown.count == 1 ? " importante" : " importantes") : ""
        return "Tienes \(body)\(adjective) para \(name(period)): \(join(list))."
    }

    public func weather(_ forecast: Forecast, period: Period, place: String?) -> String {
        let location = place.map { " en \($0)" } ?? ""
        let daily = forecast.daily
        let available = min(daily.codes.count, daily.highs.count, daily.lows.count)

        func rain(_ day: Int) -> String {
            guard day < daily.rainChances.count, let chance = daily.rainChances[day], chance >= 20 else { return "" }
            return ", con un \(chance) % de probabilidad de lluvia"
        }

        switch period {
        case .day(let day):
            guard day < available else { return "Solo tengo la previsión de los próximos siete días." }
            let range = "máxima de \(degrees(daily.highs[day])) y mínima de \(degrees(daily.lows[day]))"
            if day == 0 {
                return "Ahora mismo\(location) hay \(degrees(forecast.current.temperature)) y "
                    + "\(Forecast.describe(forecast.current.code)). Hoy, \(range)\(rain(0))."
            }
            return "Para \(name(period))\(location) se espera \(Forecast.describe(daily.codes[day])), \(range)\(rain(day))."
        case .week:
            let days = (0..<available).map { day in
                "\(name(.day(day))), \(Forecast.describe(daily.codes[day])), "
                    + "entre \(Int(daily.lows[day].rounded())) y \(degrees(daily.highs[day]))"
            }
            return "Esta semana\(location): \(days.joined(separator: "; "))."
        }
    }

    public func created(title: String, due: Date?, hasTime: Bool) -> String {
        guard let due else { return "He apuntado «\(title)». ¿Cuándo te aviso?" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: due)).day ?? 0
        guard hasTime else { return "He apuntado «\(title)» para \(name(.day(days))). ¿A qué hora te aviso?" }
        return "Hecho. Te recordaré «\(title)» \(name(.day(days))) \(time(due))."
    }

    public func currentTime() -> String {
        let hour = calendar.component(.hour, from: now)
        return "\(hour == 1 ? "Es la" : "Son las") \(format(now, "H:mm"))."
    }

    public func currentDate() -> String { "Hoy es \(format(now, "EEEE, d 'de' MMMM 'de' yyyy"))." }

    public static let help = """
        Puedes preguntarme cualquier cosa y buscaré la respuesta. También qué tareas tienes hoy, qué eventos importantes hay esta semana o qué tiempo \
        hará mañana. Y puedo crear recordatorios: di, por ejemplo, «recuérdame llamar a Ana mañana a las cinco».
        """

    // MARK: - Piezas

    private func name(_ period: Period) -> String {
        switch period {
        case .week: return "los próximos siete días"
        case .day(0): return "hoy"
        case .day(1): return "mañana"
        case .day(2): return "pasado mañana"
        case .day(let offset):
            let date = calendar.date(byAdding: .day, value: offset, to: now)!
            return "el \(format(date, "EEEE"))"
        }
    }

    private func when(_ date: Date, hasTime: Bool, period: Period) -> String {
        var text = ""
        if period == .week {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                               to: calendar.startOfDay(for: date)).day ?? 0
            // Un evento de varios días puede haber empezado antes de hoy.
            if days >= 0 { text += " \(name(.day(days)))" }
        }
        if hasTime { text += " \(time(date))" }
        return text
    }

    /// Devuelve el saludo con las mismas palabras: a «buenas tardes», «buenas tardes».
    public static func greeting(for text: String) -> String {
        let keys = CommandParser.words(in: text).map(\.key)
        let salutation = keys.contains("dias") ? "¡Buenos días!"
            : keys.contains("tardes") ? "¡Buenas tardes!"
            : keys.contains("noches") ? "¡Buenas noches!" : "¡Hola!"
        return salutation + (CommandParser.asksHowAlfredIs(keys) ? " Estoy muy bien, gracias." : "") + " ¿En qué te ayudo?"
    }

    /// La despedida de Alfred al terminar la conversación.
    public static func farewell(for text: String) -> String {
        let keys = Set(CommandParser.words(in: text).map(\.key))
        let opening = keys.contains("gracias") ? "De nada."
            : !keys.isDisjoint(with: ["chao", "chau", "adios", "hasta"]) ? "¡Hasta luego!"
            : keys.contains("perfecto") ? "Genial." : "Vale."
        return opening + " Si me necesitas, llámame."
    }

    private func time(_ date: Date) -> String {
        let hour = calendar.component(.hour, from: date)
        return "\(hour == 1 ? "a la" : "a las") \(format(date, "H:mm"))"
    }

    private func degrees(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return "\(rounded) \(abs(rounded) == 1 ? "grado" : "grados")"
    }

    private func count(_ number: Int, _ one: String, _ many: String) -> String {
        number == 1 ? one : "\(number) \(many)"
    }

    private func join(_ items: [String]) -> String {
        guard let last = items.last, items.count > 1 else { return items.first ?? "" }
        let conjunction = CommandParser.normalize(last).hasPrefix("i") ? "e" : "y"
        return items.dropLast().joined(separator: ", ") + " \(conjunction) " + last
    }

    private func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
