import AlfredCore
import EventKit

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

    func createReminder(title: String, due: Date?, hasTime: Bool) async throws {
        try await requestReminders()
        guard let list = store.defaultCalendarForNewReminders() else {
            throw AssistantError("No encuentro ninguna lista en la app Recordatorios. Crea una e inténtalo de nuevo.")
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = list
        if let due {
            let parts: Set<Calendar.Component> = hasTime
                ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
            reminder.dueDateComponents = Calendar.current.dateComponents(parts, from: due)
            if hasTime { reminder.addAlarm(EKAlarm(absoluteDate: due)) }
        }
        try store.save(reminder, commit: true)
    }

    private func requestReminders() async throws {
        guard try await store.requestFullAccessToReminders() else {
            throw AssistantError("No tengo permiso para ver tus recordatorios. Actívalo en Ajustes, Apps, Alfred.")
        }
    }
}
