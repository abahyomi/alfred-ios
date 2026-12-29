import Foundation

/// Un mensaje de WhatsApp, tal como llegó en su notificación.
public struct ChatMessage: Codable, Equatable, Sendable {
    public let sender: String
    /// El nombre del grupo, si no es una conversación entre dos.
    public let group: String?
    public let text: String
    public let at: Date

    public init(sender: String, group: String?, text: String, at: Date) {
        self.sender = sender
        self.group = group
        self.text = text
        self.at = at
    }
}

/// Los mensajes que han ido llegando a este dispositivo y los que Alfred ya ha contado.
public struct ChatInbox: Codable, Equatable, Sendable {
    private static let kept = 100
    private static let days = 3.0
    private static let told = 8
    public private(set) var pending: [ChatMessage] = []
    public private(set) var last: ChatMessage?
    /// Si alguna vez ha llegado uno: si no, falta preparar la automatización.
    public private(set) var hasReceived = false

    public init() {}

    public mutating func receive(sender: String, group: String?, text: String, at date: Date) {
        func clean(_ text: String) -> String { text.split { $0.isWhitespace || $0.isNewline }.joined(separator: " ") }
        let (sender, group, text) = (clean(sender), clean(group ?? ""), clean(text))
        guard !sender.isEmpty, !text.isEmpty else { return }
        hasReceived = true
        let short = text.count > 300 ? text.prefix(300) + "…" : text
        pending.append(ChatMessage(sender: sender, group: group.isEmpty ? nil : group, text: short, at: date))
        pending = pending.filter { date.timeIntervalSince($0.at) < Self.days * 86400 }.suffix(Self.kept)
    }

    /// Cuenta los mensajes nuevos y los da por contados.
    public mutating func tell(now: Date = Date()) -> String {
        guard hasReceived else {
            return "Aún no me ha llegado ningún WhatsApp. En mis ajustes tienes los pasos para que el iPhone me los pase."
        }
        pending = pending.filter { now.timeIntervalSince($0.at) < Self.days * 86400 }
        guard !pending.isEmpty else {
            guard let last, now.timeIntervalSince(last.at) < Self.days * 86400 else { return "No tienes mensajes nuevos de WhatsApp." }
            return "No tienes mensajes nuevos de WhatsApp. El último fue de \(Self.origin(last)): «\(last.text)»."
        }
        let total = pending.count
        // Los más recientes, juntos por conversación y en el orden en que llegaron.
        var chats: [(origin: String, texts: [String])] = []
        for message in pending.suffix(Self.told) {
            let origin = Self.origin(message)
            if let index = chats.firstIndex(where: { $0.origin == origin }) { chats[index].texts.append(message.text) }
            else { chats.append((origin, [message.text])) }
        }
        let list = chats.map { chat in "De \(chat.origin): " + chat.texts.map { "«\($0)»" }.joined(separator: ", ") + "." }.joined(separator: " ")
        last = pending.last
        pending = []
        let count = total == 1 ? "un mensaje nuevo" : "\(total) mensajes nuevos"
        return "Tienes \(count) de WhatsApp.\(total > Self.told ? " Te leo los \(Self.told) últimos." : "") \(list)"
    }

    private static func origin(_ message: ChatMessage) -> String {
        message.group.map { "\(message.sender) en \($0)" } ?? message.sender
    }
}

extension CommandParser {
    static let chatNames: Set = [
        "whatsapp", "whatsapps", "whats", "wasap", "wasaps", "wasapp", "guasap", "guasaps", "guasa", "mensaje", "mensajes",
    ]

    /// "¿Tengo WhatsApps?", "léeme los mensajes" o "¿quién me ha escrito?". Mandar mensajes, no.
    static func asksForChats(_ keys: [String], isPersonal: Bool) -> Bool {
        let set = Set(keys)
        if set.contains("me"), set.contains("escrito"), !set.isDisjoint(with: ["ha", "han"]) { return true }
        return !set.isDisjoint(with: chatNames) && set.isDisjoint(with: notReading)
            && (isPersonal || keys.count <= 2 || !set.isDisjoint(with: reading))
    }
}
