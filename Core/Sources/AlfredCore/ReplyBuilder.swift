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
        Puedes preguntarme cualquier cosa y buscaré la respuesta. Te leo los correos importantes y los WhatsApp. También qué tareas tienes hoy, qué eventos importantes hay esta semana o qué tiempo \
        hará mañana. Y puedo crear, cambiar y borrar recordatorios, eventos y alarmas: di, por ejemplo, «recuérdame llamar a Ana mañana a las cinco», \
        «pasa la reunión al viernes» o «pon una alarma a las siete». También aprendo: di «aprende que mi madre se llama Ana» o \
        «cuando diga modo trabajo, dime mis eventos y el tiempo».
        """

    // MARK: - Lo que se crea, se cambia o se borra

    /// "mañana a las 9:00"
    private func moment(_ date: Date, hasTime: Bool) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        return name(.day(days)) + (hasTime ? " \(time(date))" : "")
    }

    /// Del 1, el lunes, al 7.
    private func name(ofDays days: [Int]) -> String {
        switch days {
        case Array(1...7): return "todos los días"
        case Array(1...5): return "de lunes a viernes"
        case [6, 7]: return "los fines de semana"
        default:
            let names = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábados", "domingos"]
            return "los \(join(days.map { names[$0 - 1] }))"
        }
    }

    private func when(_ item: Item) -> String {
        guard let date = item.date else { return "" }
        return item.days.isEmpty ? moment(date, hasTime: item.hasTime) : "\(name(ofDays: item.days)) \(time(date))"
    }

    /// "«Dentista», mañana a las 9:00"
    private func short(_ item: Item) -> String {
        let when = when(item)
        let place = item.from.map { " en \($0)" } ?? ""
        if item.kind == .alarm, item.title.isEmpty { return when + place }
        return "«\(item.title)»" + (when.isEmpty ? "" : ", \(when)") + place
    }

    /// "el evento «Dentista», mañana a las 9:00"
    private func full(_ item: Item) -> String {
        let text = short(item)
        switch item.kind {
        case .event: return "el evento \(text)"
        case .reminder: return "el recordatorio \(text)"
        case .alarm where !item.title.isEmpty || text.hasPrefix("de "): return "la alarma \(text)"
        case .alarm: return text.hasPrefix("el ") ? "la alarma del \(text.dropFirst(3))" : "la alarma de \(text)"
        }
    }

    private func plural(_ kind: Item.Kind) -> String {
        switch kind {
        case .reminder: "recordatorios"
        case .event: "eventos"
        case .alarm: "alarmas"
        }
    }

    /// `end` solo si la persona ha dicho cuánto dura.
    public func createdEvent(title: String, start: Date, isAllDay: Bool, end: Date?) -> String {
        let length = isAllDay ? ", todo el día" : end.map { ", hasta \(time($0).dropFirst(2))" } ?? ""
        return "Hecho. He apuntado «\(title)» en tu calendario para \(moment(start, hasTime: !isAllDay))\(length)."
    }

    public func createdAlarm(title: String, at date: Date, days: [Int]) -> String {
        let when = days.isEmpty ? "para \(moment(date, hasTime: true))" : "\(name(ofDays: days)) \(time(date))"
        return "Hecho. Alarma \(title.isEmpty ? "" : "«\(title)» ")puesta \(when)."
    }

    public func alarms(_ items: [Item]) -> String {
        if items.isEmpty { return "No tienes ninguna alarma puesta." }
        return "Tienes \(count(items.count, "una alarma", "alarmas")): \(items.map(short).joined(separator: "; "))."
    }

    public func confirmDelete(_ items: [Item]) -> String {
        guard let first = items.first, items.count > 1 else { return items.first.map { "¿Borro \(full($0))?" } ?? "" }
        let names = join(items.prefix(5).map { $0.title.isEmpty ? short($0) : "«\($0.title)»" })
        let more = items.count > 5 ? " y \(items.count - 5) más" : ""
        return "¿Borro \(items.count) \(plural(first.kind))? \(names.prefix(1).uppercased() + names.dropFirst())\(more)."
    }

    public func whichOne(_ items: [Item]) -> String {
        let more = items.count > 4 ? " Y \(items.count - 4) más." : ""
        return "He encontrado varios: \(items.prefix(4).map(short).joined(separator: "; ")).\(more) ¿Cuál?"
    }

    /// La respuesta a "¿a qué hora era lo del médico?".
    public func found(_ items: [Item]) -> String {
        let more = items.count > 4 ? " Y \(items.count - 4) más." : ""
        return "Tienes \(items.prefix(4).map(full).joined(separator: "; ")).\(more)"
    }

    public func deleted(_ items: [Item]) -> String {
        guard let first = items.first, items.count == 1 else { return "Hecho. He borrado \(items.count) \(plural(items.first?.kind ?? .reminder))." }
        if first.title.isEmpty { return "Hecho. He borrado \(full(first))." }
        let kind = switch first.kind {
        case .reminder: "el recordatorio"
        case .event: "el evento"
        case .alarm: "la alarma"
        }
        return "Hecho. He borrado \(kind) «\(first.title)»."
    }

    /// `item` ya lleva los datos nuevos.
    public func changed(_ item: Item) -> String {
        let kind = switch item.kind {
        case .reminder: "El recordatorio"
        case .event: "El evento"
        case .alarm: "La alarma"
        }
        let what = item.title.isEmpty ? kind : "\(kind) «\(item.title)»"
        guard item.date != nil else { return "Hecho. Ahora es «\(item.title)»." }
        return "Hecho. \(what) queda \(item.days.isEmpty ? "para" : "puesta") \(when(item))."
    }

    public func completed(_ item: Item) -> String { "Hecho. Doy por hecho «\(item.title)»." }

    public func askChange(_ item: Item) -> String {
        "¿Qué cambio en \(full(item))? Dime el día, la hora o, por ejemplo, «llámalo cena con Ana»."
    }

    public func notFound(_ query: ItemQuery) -> String {
        let what = switch query.kind {
        case .reminder: "ningún recordatorio"
        case .event: "ningún evento"
        case .alarm: "ninguna alarma"
        case nil: "nada"
        }
        return query.text.isEmpty ? "No encuentro \(what) así." : "No encuentro \(what) que se parezca a «\(query.text)»."
    }

    // MARK: - Piezas

    private func name(_ period: Period) -> String {
        switch period {
        case .week: return "los próximos siete días"
        case .day(0): return "hoy"
        case .day(1): return "mañana"
        case .day(2): return "pasado mañana"
        case .day(let offset):
            let date = calendar.date(byAdding: .day, value: offset, to: now)!
            // A más de una semana, "el lunes" se confundiría con el próximo.
            return "el \(format(date, (0...6).contains(offset) ? "EEEE" : "EEEE d 'de' MMMM"))"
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
