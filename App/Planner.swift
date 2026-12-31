import AlfredCore
import Foundation

/// Crea eventos y alarmas, y cambia o borra lo que ya está apuntado. Lo que haga falta preguntar lo recuerda hasta la respuesta.
/// Equivale a change() y answerTo() de Windows/replies.js.
@MainActor
final class Planner {
    /// Lo que Alfred ha preguntado.
    private enum Question {
        case delete([Item])
        case which([Item], ItemChange)
        case edit(Item)
        case event(title: String, start: Date?, hasTime: Bool, minutes: Int?)
        case alarm(title: String, days: [Int])
        case kind(ItemQuery, ItemChange)
        case mail(MailQuery, [String])
    }

    private let agenda: AgendaStore
    private let notices: ReminderNotices
    /// Las alarmas de todos los dispositivos, también las apagadas.
    private let alarms: () -> [SharedDocument.Alarm]
    /// El nombre de otro dispositivo, o nil si es este.
    private let deviceName: (String) -> String?
    private let saveAlarm: (SharedDocument.Alarm) -> Void

    private var asked: (question: Question, at: Date)?
    /// Lo último que se ha creado o cambiado, para entender «bórralo».
    var last: (kind: Item.Kind, id: String)?

    init(agenda: AgendaStore, notices: ReminderNotices, alarms: @escaping () -> [SharedDocument.Alarm],
         deviceName: @escaping (String) -> String?, saveAlarm: @escaping (SharedDocument.Alarm) -> Void) {
        self.agenda = agenda
        self.notices = notices
        self.alarms = alarms
        self.deviceName = deviceName
        self.saveAlarm = saveAlarm
    }

    /// Un «sí» dicho mucho después no puede borrar nada.
    private var question: Question? {
        guard let asked, asked.at.timeIntervalSinceNow > -120 else { return nil }
        return asked.question
    }

    /// Ha preguntado algo: hasta un «vale» es una respuesta.
    var isWaiting: Bool { question != nil }

    private func ask(_ text: String, _ question: Question) -> String {
        asked = (question, Date())
        return text
    }

    // MARK: - Correo

    /// Lee la cuenta que se pide. Si no sabe cuál es la del trabajo, lo pregunta una vez.
    func readMail(_ query: MailQuery) async -> String {
        guard let place = query.place, case let choices = MailStore.choices(for: place), !choices.isEmpty else { return await MailStore.answer(query) }
        return ask(choices.count == 1 ? "Solo tengo vinculado \(choices[0]). ¿Es tu correo \(place.name)?"
            : "¿Cuál es tu correo \(place.name): \(choices.joined(separator: " o "))? Solo te lo pregunto esta vez.", .mail(query, choices))
    }

    // MARK: - Crear

    func createEvent(title: String, start: Date?, hasTime: Bool, minutes: Int?) async throws -> String {
        guard !title.isEmpty else {
            return ask("¿Cómo se llama el evento?", .event(title: "", start: start, hasTime: hasTime, minutes: minutes))
        }
        guard let start else {
            return ask("¿Qué día y a qué hora es «\(title)»?", .event(title: title, start: nil, hasTime: false, minutes: minutes))
        }
        let end = hasTime ? start.addingTimeInterval(Double(minutes ?? 60) * 60) : Calendar.current.date(byAdding: .day, value: 1, to: start)!
        last = (.event, try await agenda.createEvent(title: title, start: start, end: end, isAllDay: !hasTime))
        return ReplyBuilder().createdEvent(title: title, start: start, isAllDay: !hasTime, end: minutes == nil ? nil : end)
    }

    func createAlarm(title: String, at date: Date?, days: [Int]) async throws -> String {
        guard let date else { return ask("¿A qué hora pongo la alarma?", .alarm(title: title, days: days)) }
        let alarm = SharedDocument.Alarm(
            id: UUID().uuidString.lowercased(), title: title, at: date, days: days, device: SharedFolder.device.id, changedAt: Date())
        try await ring(alarm)
        saveAlarm(alarm)
        last = (.alarm, alarm.id)
        return ReplyBuilder().createdAlarm(title: title, at: alarm.next(after: Date()) ?? date, days: days)
    }

    func listAlarms() -> String { ReplyBuilder().alarms(alarmItems) }

    /// «¿A qué hora era lo del médico?»
    func find(_ text: String) async throws -> String {
        let query = ItemQuery(text: text)
        let found = CommandParser().matches(query, in: try await items(of: nil))
        guard let first = found.first else { return ReplyBuilder().notFound(query) }
        if found.count == 1 { last = (first.kind, first.id) }
        return ReplyBuilder().found(found)
    }

    /// Hay algo apuntado que se parece a eso.
    func knows(_ query: ItemQuery) async -> Bool {
        guard !query.text.isEmpty, let all = try? await items(of: nil) else { return true }
        return !CommandParser().matches(query, in: all).isEmpty
    }

    // MARK: - Cambiar y borrar

    /// Devuelve nil si la frase no hablaba de nada apuntado: «cambia dólares a euros».
    func change(_ query: ItemQuery, _ change: ItemChange) async throws -> String? {
        let builder = ReplyBuilder()
        let parser = CommandParser()
        if query.isLast, query.text.isEmpty, !query.isAll {
            let all = try await items(of: last?.kind)
            guard let last, let item = all.first(where: { $0.kind == last.kind && $0.id == last.id }) else {
                return "No sé a qué te refieres. Dime su nombre, por favor."
            }
            return try await apply(change, to: [item])
        }
        let all = try await items(of: query.kind)
        let ofKind = query.kind.map { kind in all.filter { $0.kind == kind } } ?? all
        var found = parser.matches(query, in: ofKind)
        if query.isAll {
            guard query.kind != nil else { return ask("¿Qué borro: los recordatorios, los eventos o las alarmas?", .kind(query, change)) }
            guard change == .delete else { return "Eso solo puedo hacerlo de uno en uno. Dime cuál." }
            guard !found.isEmpty else { return builder.notFound(query) }
            if query.kind == .event, query.day == nil { return "Son muchos eventos de golpe. Dime de qué día los borro." }
            return try await apply(change, to: Array(found.prefix(50)))
        }
        // Lo que alguien llama evento puede estar apuntado como recordatorio.
        if found.isEmpty, !query.text.isEmpty { found = parser.matches(query, in: all) }
        guard let first = found.first else { return query.isSure ? builder.notFound(query) : nil }
        // De algo que se repite, la próxima vez.
        if found.allSatisfy({ $0.kind == .event && $0.title == first.title }) { found = [first] }
        if found.count > 1 { return ask(builder.whichOne(found), .which(found, change)) }
        return try await apply(change, to: found)
    }

    /// La respuesta a lo que Alfred acaba de preguntar. Devuelve nil si se ha cambiado de tema.
    func answer(_ text: String) async throws -> String? {
        guard let question else { return nil }
        asked = nil
        let parser = CommandParser()
        let answer = CommandParser.answer(in: text)
        if answer == false {
            if case .delete = question { return "Vale, no borro nada." }
            return "Vale, lo dejo como está."
        }
        let command = parser.parse(text)
        if command == .stop { return nil }
        // Lo que se nombra al contestar: «borra todas las alarmas» es otra petición si se hablaba de recordatorios.
        let named: Item.Kind? = if case .edit(let query, _) = command { query.kind } else { nil }
        var many: [Item]?
        switch question {
        case .delete(let items), .which(let items, _):
            if items.count > 1, named == nil || named == items[0].kind { many = parser.selection(in: text, among: items) }
        default: break
        }
        if many == nil, Lessons().changesTopic(text) {
            switch question {
            case .which: break
            case .kind where named != nil: break
            default: return nil
            }
        }
        switch question {
        case .mail(let query, let choices):
            guard let place = query.place, let address = MailPlace.choice(in: text, among: choices) else { return nil }
            MailStore.set(place, for: address)
            return await MailStore.answer(query)
        case .kind(var query, let change):
            guard let kind = CommandParser.kind(in: text) else { return nil }
            query.kind = kind
            return try await self.change(query, change)
        case .delete(let items):
            if let many, many.count < items.count { return try await apply(.delete, to: many) }
            guard answer == true || many != nil else { return nil }
            for item in items { try await delete(item) }
            return ReplyBuilder().deleted(items)
        case .which(let items, let change):
            if let many, !many.isEmpty {
                return change == .delete ? try await apply(change, to: many) : ask("Eso solo puedo hacerlo de uno en uno. ¿Cuál?", question)
            }
            guard let item = parser.choice(in: text, among: items) else { return nil }
            return try await apply(change, to: [item])
        case .edit(let item):
            if let name = Self.newName(in: text) { return try await edit(item, title: name) }
            guard let when = parser.newDate(for: .move(text), of: item) else { return nil }
            return try await edit(item, date: when.date, hasTime: when.hasTime)
        case .event("", let start, let hasTime, let minutes):
            let name = text.replacingOccurrences(of: #"^\s*se llama\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            return try await createEvent(title: Self.title(name), start: start, hasTime: hasTime, minutes: minutes)
        case .event(let title, _, _, let minutes):
            guard let when = parser.reminderDate(in: text, day: nil) else { return nil }
            return try await createEvent(title: title, start: when.date, hasTime: when.hasTime, minutes: minutes)
        case .alarm(let title, let days):
            guard let date = parser.alarmTime(in: text, repeats: !days.isEmpty) else { return nil }
            return try await createAlarm(title: title, at: date, days: days)
        }
    }

    /// «Llámalo cena con Ana»
    private static func newName(in text: String) -> String? {
        let start = text.range(of: #"^\s*(que se llame|ll[aá]mal[oa]|se llama|ponle)\s+"#, options: [.regularExpression, .caseInsensitive])
        return start.map { title(String(text[$0.upperBound...])) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func title(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private func apply(_ change: ItemChange, to items: [Item]) async throws -> String {
        guard let item = items.first else { return "No encuentro nada así." }
        if items.count == 1 { last = (item.kind, item.id) }
        switch change {
        case .delete: return ask(ReplyBuilder().confirmDelete(items), .delete(items))
        case .complete:
            guard item.kind == .reminder else { return "Solo puedo dar por hechos los recordatorios." }
            try agenda.changeReminder(item.id, isDone: true)
            notices.cancel([item.id])
            return ReplyBuilder().completed(item)
        case .rename(let title): return try await edit(item, title: title)
        case .move, .shift:
            if let when = CommandParser().newDate(for: change, of: item) { return try await edit(item, date: when.date, hasTime: when.hasTime) }
        case .ask: break
        }
        return ask(ReplyBuilder().askChange(item), .edit(item))
    }

    private func edit(_ item: Item, title: String? = nil, date: Date? = nil, hasTime: Bool = true) async throws -> String {
        if item.kind == .alarm, date != nil, !hasTime { return ask("¿A qué hora pongo la alarma?", .edit(item)) }
        var edited = item
        if let title { edited.title = title }
        if let date { (edited.date, edited.hasTime) = (date, hasTime) }
        var note = ""
        switch item.kind {
        case .reminder:
            try agenda.changeReminder(item.id, title: title, due: date, hasTime: hasTime)
            // El aviso se vuelve a poner con los datos nuevos.
            notices.cancel([item.id])
            await notices.update(with: await agenda.alfredReminders())
        case .event:
            try agenda.changeEvent(item.id, title: title, start: date, isAllDay: date == nil ? nil : !hasTime)
        case .alarm:
            guard var alarm = alarms().first(where: { $0.id == item.id }) else { throw AssistantError("Ya no encuentro esa alarma.") }
            alarm.title = edited.title
            if let date { alarm.at = date }
            if ringsHere(alarm) { try await ring(alarm) } else { note = item.from.map { " Se cambiará en \($0) cuando Alfred esté abierto allí." } ?? "" }
            saveAlarm(alarm)
            edited.date = alarm.next(after: Date()) ?? alarm.at
        }
        last = (item.kind, item.id)
        return ReplyBuilder().changed(edited) + note
    }

    private func delete(_ item: Item) async throws {
        switch item.kind {
        case .reminder:
            try agenda.deleteReminder(item.id)
            notices.cancel([item.id])
        case .event: try agenda.deleteEvent(item.id)
        case .alarm:
            guard var alarm = alarms().first(where: { $0.id == item.id }) else { return }
            alarm.isOn = false
            silence(alarm.id)
            saveAlarm(alarm)
        }
        if last?.id == item.id { last = nil }
    }

    /// Todo lo que se puede cambiar. Solo pide permiso para lo que la persona ha nombrado.
    private func items(of kind: Item.Kind?) async throws -> [Item] {
        let reminders = try await agenda.reminderItems(asks: kind == nil || kind == .reminder)
        let events = try await agenda.eventItems(asks: kind == nil || kind == .event)
        return (reminders + events + alarmItems).sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    private var alarmItems: [Item] {
        alarms().compactMap { alarm in
            guard let next = alarm.next(after: Date()) else { return nil }
            return Item(id: alarm.id, kind: .alarm, title: alarm.title, date: next, hasTime: true, days: alarm.days, from: deviceName(alarm.device))
        }.sorted { $0.date! < $1.date! }
    }

    // MARK: - Que suenen las alarmas

    /// Las de un ordenador suenan también en el iPhone, porque el ordenador puede estar apagado.
    private func ringsHere(_ alarm: SharedDocument.Alarm) -> Bool {
        guard let name = deviceName(alarm.device) else { return true }
        return SharedFolder.device.kind == "iphone" && !["el iPhone", "el iPad"].contains(name)
    }

    /// Las que ya se han dado a iOS, con lo que decían.
    private var ringing: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "ringing") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "ringing") }
    }

    private static func stamp(_ alarm: SharedDocument.Alarm) -> String {
        "\(alarm.title)|\(Int(alarm.at.timeIntervalSince1970))|\(alarm.days)"
    }

    private func ring(_ alarm: SharedDocument.Alarm) async throws {
        guard let next = alarm.next(after: Date()) else { return }
        try await AlarmClock.set(alarm.id, title: alarm.title.isEmpty ? "Alarma" : alarm.title, at: next, days: alarm.days)
        ringing[alarm.id] = Self.stamp(alarm)
    }

    private func silence(_ id: String) {
        AlarmClock.cancel(id)
        ringing[id] = nil
    }

    /// Pone, cambia o quita en iOS lo que se haya pedido en los otros dispositivos.
    func updateAlarms() async {
        let wanted = alarms().filter { ringsHere($0) && $0.next(after: Date()) != nil }
        // Las de una sola vez que ya han sonado las quita iOS: cancelarlas de nuevo podría cortar la que está sonando.
        let known = Dictionary(alarms().map { ($0.id, $0) }) { first, _ in first }
        for id in ringing.keys where !wanted.contains(where: { $0.id == id }) {
            if known[id]?.isOn == true { ringing[id] = nil } else { silence(id) }
        }
        for alarm in wanted where ringing[alarm.id] != Self.stamp(alarm) { try? await ring(alarm) }
    }

    // MARK: - Desde la notificación

    /// Hace lo que se contesta a un aviso. Devuelve lo que hay que decir, o nil si no hace falta.
    func answerNotice(_ response: ReminderNotices.Response, id: String, title: String) async -> String? {
        let item = Item(id: id, kind: .reminder, title: title, date: nil, hasTime: true)
        // Lo primero es volver a avisar: recién despertado, leer Recordatorios puede tardar más de lo que iOS deja a Alfred despierto.
        var later: Date?
        if case .later(let seconds) = response {
            let date = Date(timeIntervalSinceNow: seconds)
            _ = await notices.schedule(id, title: title, at: date)
            later = date
        }
        // Hasta que no lee los recordatorios una vez, puede no encontrar este.
        _ = await agenda.alfredReminders()
        do {
            switch response {
            case .done:
                try agenda.changeReminder(id, isDone: true)
                return nil
            case .later:
                if let later { try agenda.changeReminder(id, due: later) }
                return nil
            case .text(let text):
                let words = text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
                if let date = CommandParser().noticeDate(in: text) { return try await edit(item, date: date) }
                if !Set(words).isDisjoint(with: ["hecho", "hecha", "listo", "lista", "ya"]) {
                    try agenda.changeReminder(id, isDone: true)
                    return ReplyBuilder().completed(item)
                }
                // Escribirlo aquí, sobre el propio recordatorio, ya es una confirmación.
                if ["bórralo", "borralo", "elimínalo", "eliminalo", "cancélalo", "cancelalo", "borrar"].contains(words.joined(separator: " ")) {
                    try await delete(item)
                    return ReplyBuilder().deleted([item])
                }
                return "No te he entendido, así que «\(title)» sigue pendiente. Puedes escribir «mañana a las 9», «en una hora», «hecho» o «bórralo»."
            }
        } catch {
            return error.localizedDescription
        }
    }
}
