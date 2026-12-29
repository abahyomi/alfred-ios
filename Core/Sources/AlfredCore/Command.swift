import Foundation

/// Periodo por el que se pregunta, contado en días desde hoy.
public enum Period: Equatable, Sendable {
    case day(Int)
    case week

    public static let today = Period.day(0)

    public func interval(from now: Date, calendar: Calendar) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        let (first, length): (Int, Int)
        switch self {
        case .day(let offset): (first, length) = (offset, 1)
        case .week: (first, length) = (0, 7)
        }
        let start = calendar.date(byAdding: .day, value: first, to: today)!
        let end = calendar.date(byAdding: .day, value: length, to: start)!
        return DateInterval(start: start, end: end)
    }
}

/// Lo que la persona ha pedido.
public enum Command: Equatable, Sendable {
    case summary(Period)
    case tasks(Period)
    case events(Period, importantOnly: Bool)
    case weather(Period, city: String?)
    case mail(MailQuery)
    /// Los mensajes de WhatsApp.
    case chats
    case createReminder(title: String, due: Date?, hasTime: Bool)
    case time
    case date
    case greeting
    /// "Gracias": también termina la conversación.
    case thanks
    /// "Vale": no hace falta responder.
    case acknowledgment
    /// Que deje de escuchar.
    case stop
    case help
    /// Cualquier otra cosa: se busca la respuesta en internet.
    case question(String)
}
