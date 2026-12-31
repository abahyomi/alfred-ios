import Foundation

/// Una acción elegida por el modelo del dispositivo, dicha con una frase que `CommandParser` entiende.
public struct PlannedAction: Equatable, Sendable {
    public enum Kind: Sendable {
        case reminder, newEvent, alarm, alarms, tasks, events, agenda, weather, mail, chats, time, date
        /// Sobre algo ya apuntado. Borrar siempre pregunta antes.
        case delete, change, complete
    }

    public let kind: Kind
    public let what: String
    public let when: String
    public let city: String

    public init(kind: Kind, what: String = "", when: String = "", city: String = "") {
        self.kind = kind
        self.what = what
        self.when = when
        self.city = city
    }

    public var sentence: String {
        let words = switch kind {
        case .reminder: "recuérdame \(what) \(when)"
        case .newEvent: "ponme una cita \(what) \(when)"
        case .alarm: "pon una alarma \(when)"
        case .alarms: "qué alarmas tengo"
        case .tasks: "mis tareas \(when)"
        case .events: "mis eventos \(when)"
        case .agenda: "mi agenda resumen \(when)"
        case .weather: "qué tiempo hace \(when)\(city.isEmpty ? "" : " en \(city)")"
        case .mail: "tengo correos importantes \(when)"
        case .chats: "mis mensajes de WhatsApp"
        case .time: "qué hora es"
        case .date: "qué día es hoy"
        case .delete: "borra \(what)"
        case .change: "cambia \(what) \(["a", "al", "para"].contains(when.split(separator: " ").first.map { $0.lowercased() } ?? "a") ? "" : "a") \(when)"
        case .complete: "marca \(what) como hecho"
        }
        return words.split(separator: " ").joined(separator: " ")
    }
}
