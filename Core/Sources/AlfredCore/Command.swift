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
    /// Mandar o borrar correos o mensajes, que Alfred no hace.
    case cannotWrite
    case createReminder(title: String, due: Date?, hasTime: Bool)
    /// Sin `start` falta el día; con `start` y sin hora, dura todo el día. `minutes` es lo que dura, si se dice.
    case createEvent(title: String, start: Date?, hasTime: Bool, minutes: Int?)
    /// Sin `at` falta la hora. `days` va del 1, el lunes, al 7; vacío, suena una sola vez.
    case createAlarm(title: String, at: Date?, days: [Int])
    /// "¿Qué alarmas tengo?"
    case alarms
    /// Cambiar o borrar algo ya apuntado.
    case edit(ItemQuery, ItemChange)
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

/// Un recordatorio, un evento o una alarma que ya está apuntado.
public struct Item: Equatable, Sendable {
    public enum Kind: String, Sendable { case reminder, event, alarm }

    public let id: String
    public let kind: Kind
    public var title: String
    /// Cuándo vence, empieza o suena la próxima vez.
    public var date: Date?
    /// En un evento, si no dura todo el día.
    public var hasTime: Bool
    /// Los días en que se repite una alarma, del 1, el lunes, al 7.
    public var days: [Int]
    /// El otro dispositivo en el que suena la alarma, si no es este: "el portátil".
    public var from: String?

    public init(id: String, kind: Kind, title: String, date: Date?, hasTime: Bool, days: [Int] = [], from: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.date = date
        self.hasTime = hasTime
        self.days = days
        self.from = from
    }
}

/// De qué habla la persona: "la cita del viernes", "la alarma de las siete", "todos los recordatorios de hoy".
public struct ItemQuery: Equatable, Sendable {
    public var kind: Item.Kind?
    public var text: String
    /// Días desde hoy.
    public var day: Int?
    /// Minutos desde medianoche. "Las siete" puede ser de la mañana o de la tarde.
    public var minute: Int?
    /// "Bórralo": lo último de lo que se ha hablado.
    public var isLast: Bool
    public var isAll: Bool
    /// Si no hay nada que se parezca, sin esto la frase hablaba de otra cosa: "cambia dólares a euros".
    public var isSure: Bool

    public init(kind: Item.Kind? = nil, text: String = "", day: Int? = nil, minute: Int? = nil, isLast: Bool = false, isAll: Bool = false, isSure: Bool = false) {
        self.kind = kind
        self.text = text
        self.day = day
        self.minute = minute
        self.isLast = isLast
        self.isAll = isAll
        self.isSure = isSure
    }
}

/// Qué quiere hacer con ello.
public enum ItemChange: Equatable, Sendable {
    /// Hay que preguntar antes.
    case delete
    /// Un recordatorio ya hecho.
    case complete
    case rename(String)
    /// Las palabras de la fecha nueva, para `CommandParser.newDate`: "a las seis", "el viernes a las 10".
    case move(String)
    /// Los minutos que se retrasa o, en negativo, se adelanta.
    case shift(Int)
    /// Quiere cambiarlo, pero no ha dicho a qué.
    case ask
}
