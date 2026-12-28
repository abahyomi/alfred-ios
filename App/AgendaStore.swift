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
        guard try await store.requestFullAccessToEvents() else {
            throw AssistantError("No tengo permiso para ver tu calendario. Actívalo en Ajustes, Apps, Alfred.")
        }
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
    func createReminder(title: String, due: Date?, hasTime: Bool) async throws -> String {
        try await requestReminders()
        guard let list = store.defaultCalendarForNewReminders() else {
            throw AssistantError("No encuentro ninguna lista en la app Recordatorios. Crea una e inténtalo de nuevo.")
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = list
        reminder.notes = Self.mark
        if let due { schedule(reminder, due: due, hasTime: hasTime) }
        try store.save(reminder, commit: true)
        return reminder.calendarItemIdentifier
    }

    /// Si iCloud lleva los recordatorios a los otros dispositivos de la persona.
    var syncsReminders: Bool { store.defaultCalendarForNewReminders()?.source?.sourceType != .local }

    /// En las notas, porque iCloud las copia a los otros dispositivos.
    private static let mark = "Creado con Alfred"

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

    private func requestReminders() async throws {
        guard try await store.requestFullAccessToReminders() else {
            throw AssistantError("No tengo permiso para ver tus recordatorios. Actívalo en Ajustes, Apps, Alfred.")
        }
    }
}
