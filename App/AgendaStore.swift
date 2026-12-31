import AlfredCore
import EventKit

/// Un recordatorio con hora que se pidió a Alfred, en este dispositivo o en otro con el mismo iCloud.
struct AlfredReminder {
    let identifier: String
    let title: String
    let due: Date
}

/// Lee y escribe en las apps Calendario y Recordatorios del iPhone.
@MainActor
final class AgendaStore {
    private let store = EKEventStore()

    func tasks() async throws -> [TaskItem] {
        try await requestReminders()
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                // Se convierte aquí porque EKReminder no debe cambiar de hilo.
                let items = (reminders ?? []).map { reminder in
                    let due = reminder.dueDateComponents
                    return TaskItem(
                        title: reminder.title ?? "Sin título",
                        due: due.flatMap { Calendar.current.date(from: $0) },
                        hasTime: due?.hour != nil)
                }
                continuation.resume(returning: items)
            }
        }
    }

    func events(in period: Period) async throws -> [EventItem] {
        try await requestEvents()
        let range = period.interval(from: Date(), calendar: .current)
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        return store.events(matching: predicate).map { event in
            EventItem(
                title: event.title ?? "Sin título",
                start: event.startDate,
                isAllDay: event.isAllDay,
                // El calendario no guarda la importancia: se deduce de avisos, invitados y días completos.
                isImportant: event.hasAlarms || event.hasAttendees || event.isAllDay)
        }
    }

    /// Crea el recordatorio y devuelve su identificador. Avisa Alfred (`ReminderNotices`), y la alarma hace que
    /// avise también la app Recordatorios de los dispositivos a los que iCloud lo lleve, aunque allí Alfred esté cerrado.
    /// `shared` es el identificador con el que lo conocen los ordenadores, si se pidió en uno.
    func createReminder(title: String, due: Date?, hasTime: Bool, shared: String? = nil) async throws -> String {
        try await requestReminders()
        guard let list = store.defaultCalendarForNewReminders() else {
            throw AssistantError("No encuentro ninguna lista en la app Recordatorios. Crea una e inténtalo de nuevo.")
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = list
        reminder.notes = shared.map { "\(Self.mark)\n\(Self.sharedMark)\($0)" } ?? Self.mark
        if let due { schedule(reminder, due: due, hasTime: hasTime) }
        try store.save(reminder, commit: true)
        return reminder.calendarItemIdentifier
    }

    /// Si iCloud lleva los recordatorios a los otros dispositivos de la persona.
    var syncsReminders: Bool { store.defaultCalendarForNewReminders()?.source?.sourceType != .local }

    /// En las notas, porque iCloud las copia a los otros dispositivos.
    private static let mark = "Creado con Alfred"
    nonisolated private static let sharedMark = "Ref: "

    /// Los que aún no se han completado. No pide permiso: se llama también sin la app en pantalla.
    func alfredReminders() async -> [AlfredReminder] {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return [] }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).compactMap { reminder in
                    guard reminder.notes?.contains(Self.mark) == true, let parts = reminder.dueDateComponents, parts.hour != nil,
                          let due = Calendar.current.date(from: parts) else { return nil }
                    return AlfredReminder(identifier: reminder.calendarItemIdentifier, title: reminder.title ?? "Recordatorio", due: due)
                })
            }
        }
    }

    /// Los que ya no hace falta avisar porque se han completado o borrado en la app Recordatorios.
    func finished(among identifiers: [String]) -> [String] {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return [] }
        return identifiers.filter { (store.calendarItem(withIdentifier: $0) as? EKReminder)?.isCompleted ?? true }
    }

    /// Pone fecha a un recordatorio ya creado.
    func reschedule(_ identifier: String, due: Date, hasTime: Bool) throws {
        guard let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else {
            throw AssistantError("Ya no encuentro ese recordatorio. Vuelve a pedírmelo, por favor.")
        }
        schedule(reminder, due: due, hasTime: hasTime)
        try store.save(reminder, commit: true)
    }

    private func schedule(_ reminder: EKReminder, due: Date, hasTime: Bool) {
        let parts: Set<Calendar.Component> = hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
        reminder.dueDateComponents = Calendar.current.dateComponents(parts, from: due)
        reminder.alarms = hasTime ? [EKAlarm(absoluteDate: due)] : nil
    }

    // MARK: - Cambiar y borrar

    /// Los recordatorios pendientes que se pueden cambiar. Sin permiso y sin poder pedirlo, ninguno.
    func reminderItems(asks: Bool) async throws -> [Item] {
        if asks { try await requestReminders() }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return [] }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).filter { $0.calendar.allowsContentModifications }.map { reminder in
                    let due = reminder.dueDateComponents
                    return Item(id: reminder.calendarItemIdentifier, kind: .reminder, title: reminder.title ?? "Sin título",
                                date: due.flatMap { Calendar.current.date(from: $0) }, hasTime: due?.hour != nil)
                })
            }
        }
    }

    /// Los eventos que no han acabado y se pueden cambiar.
    func eventItems(asks: Bool) async throws -> [Item] {
        if asks { try await requestEvents() }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        return comingEvents(days: Self.farthest).filter { $0.calendar.allowsContentModifications && $0.endDate > Date() }.map { event in
            Item(id: Self.identifier(of: event), kind: .event, title: event.title ?? "Sin título", date: event.startDate, hasTime: !event.isAllDay)
        }
    }

    /// Cambia el título o la fecha de un recordatorio, o lo da por hecho. Lo que es nil se queda como está.
    func changeReminder(_ identifier: String, title: String? = nil, due: Date? = nil, hasTime: Bool = true, isDone: Bool? = nil) throws {
        let reminder = try reminder(identifier)
        if let title { reminder.title = title }
        if let due { schedule(reminder, due: due, hasTime: hasTime) }
        if let isDone { reminder.isCompleted = isDone }
        try store.save(reminder, commit: true)
    }

    func deleteReminder(_ identifier: String) throws { try store.remove(reminder(identifier), commit: true) }

    private func reminder(_ identifier: String) throws -> EKReminder {
        guard let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else {
            throw AssistantError("Ya no encuentro ese recordatorio.")
        }
        guard reminder.calendar.allowsContentModifications else {
            throw AssistantError("Ese recordatorio está en una lista que no puedo cambiar.")
        }
        return reminder
    }

    /// Crea un evento y devuelve su identificador, con un aviso media hora antes, salvo que dure todo el día.
    func createEvent(title: String, start: Date, end: Date, isAllDay: Bool, shared: String? = nil) async throws -> String {
        try await requestEvents()
        guard let calendar = store.defaultCalendarForNewEvents else {
            throw AssistantError("No encuentro ningún calendario en la app Calendario. Crea uno e inténtalo de nuevo.")
        }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.calendar = calendar
        set(event, start: start, end: end, isAllDay: isAllDay)
        event.notes = shared.map { "\(Self.mark)\n\(Self.sharedMark)\($0)" } ?? Self.mark
        if !isAllDay { event.addAlarm(EKAlarm(relativeOffset: -30 * 60)) }
        try store.save(event, span: .thisEvent)
        return Self.identifier(of: event)
    }

    /// Los de todo el día acaban, para iOS, antes de la medianoche siguiente.
    private func set(_ event: EKEvent, start: Date, end: Date, isAllDay: Bool) {
        event.isAllDay = isAllDay
        event.startDate = start
        event.endDate = isAllDay && end > start ? end.addingTimeInterval(-1) : end
    }

    /// Cambia un evento. Al moverlo conserva lo que dura, y si se repite solo cambia esa vez.
    func changeEvent(_ identifier: String, title: String? = nil, start: Date? = nil, isAllDay: Bool? = nil) throws {
        let event = try event(identifier)
        if let title { event.title = title }
        if let start {
            // Uno de todo el día al que se le pone hora pasa a durar una hora.
            let becomesTimed = event.isAllDay && isAllDay == false
            let length = becomesTimed ? 60 * 60 : event.endDate.timeIntervalSince(event.startDate)
            event.isAllDay = isAllDay ?? event.isAllDay
            event.startDate = start
            event.endDate = start.addingTimeInterval(length)
        }
        try store.save(event, span: .thisEvent)
    }

    /// Borra un evento; si se repite, solo esa vez.
    func deleteEvent(_ identifier: String) throws { try store.remove(event(identifier), span: .thisEvent) }

    private func event(_ identifier: String) throws -> EKEvent {
        guard let event = comingEvents(days: Self.farthest).first(where: { Self.identifier(of: $0) == identifier }) else {
            throw AssistantError("Ya no encuentro ese evento.")
        }
        guard event.calendar.allowsContentModifications else {
            throw AssistantError("Ese evento está en un calendario que no puedo cambiar.")
        }
        return event
    }

    /// Hasta dónde se busca lo que la persona quiere cambiar.
    private static let farthest = 400

    /// Los de hoy y los próximos días, por orden.
    private func comingEvents(days: Int) -> [EKEvent] {
        let today = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: days, to: today)!
        return store.events(matching: store.predicateForEvents(withStart: today, end: end, calendars: nil)).sorted { $0.startDate < $1.startDate }
    }

    /// El mismo en todos los dispositivos con el mismo iCloud. Las veces de un evento que se repite se distinguen por la fecha.
    private static func identifier(of event: EKEvent) -> String {
        let identifier = sharedIdentifier(event) ?? event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier
        return event.hasRecurrenceRules ? "\(identifier)|\(Int((event.occurrenceDate ?? event.startDate).timeIntervalSince1970))" : identifier
    }

    // MARK: - Memoria compartida

    /// Pide los permisos que hacen falta para compartir las tareas y los eventos.
    func requestAccess() async throws {
        try await requestReminders()
        try await requestEvents()
    }

    /// Las tareas pendientes y los eventos de los próximos dos meses. Nil si faltan permisos: no los pide, porque se llama sin la app en pantalla.
    func sharedAgenda() async -> SharedDocument.Agenda? {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
              EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let events = comingEvents(days: 60).prefix(300)
            .map { event in
                SharedDocument.Agenda.Event(
                    id: Self.identifier(of: event), title: event.title ?? "Sin título", start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                    isImportant: event.hasAlarms || event.hasAttendees || event.isAllDay)
            }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let tasks = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).prefix(300).map { reminder in
                    SharedDocument.Agenda.Task(
                        id: Self.sharedIdentifier(reminder) ?? reminder.calendarItemExternalIdentifier ?? reminder.calendarItemIdentifier,
                        title: reminder.title ?? "Sin título",
                        due: reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) },
                        hasTime: reminder.dueDateComponents?.hour != nil)
                })
            }
        }
        // El orden en que los devuelve iOS cambia de una vez a otra.
        return .init(readAt: Date(), events: Array(events), tasks: tasks.sorted { $0.id < $1.id })
    }

    /// Lleva a la app Recordatorios lo que se pidió en los ordenadores. Devuelve lo que hay que contarles de vuelta, o nil si falta el permiso.
    func importReminders(own: SharedDocument, others: [SharedDocument]) async throws -> [SharedDocument.Reminder]? {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return nil }
        let found = await sharedReminders()
        var local: [String: SharedDocument.Reminder] = [:]
        for (id, copies) in Dictionary(grouping: found, by: \.reminder.id) {
            // Si el iPhone y el iPad lo crearon a la vez, los dos conservan la misma copia.
            let ordered = copies.sorted { $0.external < $1.external }
            local[id] = ordered[0].reminder
            for copy in ordered.dropFirst() {
                if let item = store.calendarItem(withIdentifier: copy.identifier) as? EKReminder { try store.remove(item, commit: true) }
            }
        }
        let plan = ReminderPlan(own: own, others: others, local: local)
        for reminder in plan.create {
            _ = try await createReminder(title: reminder.title, due: reminder.due, hasTime: reminder.hasTime, shared: reminder.id)
        }
        for reminder in plan.update {
            guard let identifier = found.first(where: { $0.reminder.id == reminder.id })?.identifier,
                  let item = store.calendarItem(withIdentifier: identifier) as? EKReminder else { continue }
            if reminder.isDeleted == true {
                try store.remove(item, commit: true)
                continue
            }
            item.title = reminder.title
            item.isCompleted = reminder.isDone
            if let due = reminder.due { schedule(item, due: due, hasTime: reminder.hasTime) }
            try store.save(item, commit: true)
        }
        return plan.known
    }

    /// Aplica lo que se ha cambiado en los ordenadores en Calendario y Recordatorios. Devuelve `false` si falta algún permiso.
    func apply(_ changes: [SharedDocument.Change]) async throws -> Bool {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
              EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return false }
        for change in changes {
            switch change.kind {
            case .task:
                guard let identifier = await reminderIdentifier(shared: change.id) else { continue }
                if change.isDeleted {
                    try deleteReminder(identifier)
                } else {
                    try changeReminder(identifier, title: change.title, due: change.due, hasTime: change.hasTime ?? false, isDone: change.isDone)
                }
            case .event:
                let event = comingEvents(days: Self.farthest).first { Self.identifier(of: $0) == change.id }
                if change.isDeleted {
                    if let event, event.calendar.allowsContentModifications { try store.remove(event, span: .thisEvent) }
                    continue
                }
                guard let start = change.start, let end = change.end else { continue }
                let isAllDay = change.isAllDay ?? false
                if let event {
                    guard event.calendar.allowsContentModifications else { continue }
                    event.title = change.title
                    set(event, start: start, end: end, isAllDay: isAllDay)
                    try store.save(event, span: .thisEvent)
                } else {
                    _ = try await createEvent(title: change.title, start: start, end: end, isAllDay: isAllDay, shared: change.id)
                }
            }
        }
        try removeRepeatedEvents()
        return true
    }

    /// Si el iPhone y el iPad crearon a la vez un evento pedido en un ordenador, los dos conservan la misma copia.
    private func removeRepeatedEvents() throws {
        let shared = comingEvents(days: Self.farthest).filter { Self.sharedIdentifier($0) != nil && !$0.hasRecurrenceRules }
        for copies in Dictionary(grouping: shared, by: Self.identifier(of:)).values where copies.count > 1 {
            let ordered = copies.sorted { ($0.calendarItemExternalIdentifier ?? "") < ($1.calendarItemExternalIdentifier ?? "") }
            for copy in ordered.dropFirst() { try store.remove(copy, span: .thisEvent) }
        }
    }

    /// El identificador en este dispositivo del recordatorio que los ordenadores conocen por `id`.
    private func reminderIdentifier(shared id: String) async -> String? {
        let predicate = store.predicateForReminders(in: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let found = (reminders ?? []).first {
                    (Self.sharedIdentifier($0) ?? $0.calendarItemExternalIdentifier ?? $0.calendarItemIdentifier) == id
                }
                continuation.resume(returning: found?.calendarItemIdentifier)
            }
        }
    }

    private struct SharedCopy: Sendable {
        let reminder: SharedDocument.Reminder
        let identifier: String
        /// El mismo en todos los dispositivos con el mismo iCloud.
        let external: String
    }

    /// Los que se pidieron en un ordenador, también los completados.
    private func sharedReminders() async -> [SharedCopy] {
        await withCheckedContinuation { continuation in
            store.fetchReminders(matching: store.predicateForReminders(in: nil)) { reminders in
                continuation.resume(returning: (reminders ?? []).compactMap { item in
                    guard let id = Self.sharedIdentifier(item) else { return nil }
                    let reminder = SharedDocument.Reminder(
                        id: id, title: item.title ?? "", due: item.dueDateComponents.flatMap { Calendar.current.date(from: $0) },
                        hasTime: item.dueDateComponents?.hour != nil, isDone: item.isCompleted, changedAt: Date())
                    return SharedCopy(reminder: reminder, identifier: item.calendarItemIdentifier,
                                      external: item.calendarItemExternalIdentifier ?? item.calendarItemIdentifier)
                })
            }
        }
    }

    private nonisolated static func sharedIdentifier(_ item: EKCalendarItem) -> String? {
        item.notes?.split(separator: "\n").first { $0.hasPrefix(sharedMark) }.map { String($0.dropFirst(sharedMark.count)) }
    }

    private func requestEvents() async throws {
        guard try await store.requestFullAccessToEvents() else {
            throw AssistantError("No tengo permiso para ver tu calendario. Actívalo en Ajustes, Apps, Alfred.")
        }
    }

    private func requestReminders() async throws {
        guard try await store.requestFullAccessToReminders() else {
            throw AssistantError("No tengo permiso para ver tus recordatorios. Actívalo en Ajustes, Apps, Alfred.")
        }
    }
}
