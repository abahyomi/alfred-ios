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

/// Los mensajes que han llegado a un dispositivo y hasta cuál ha contado Alfred en él. Es `chats` en la memoria compartida.
public struct ChatInbox: Codable, Equatable, Sendable {
    private static let kept = 100
    private static let days = 3.0
    private static let told = 8
    public private(set) var messages: [ChatMessage] = []
    public private(set) var toldAt: Date?

    public init() {}

    public mutating func receive(sender: String, group: String?, text: String, at date: Date) {
        func clean(_ text: String) -> String { text.split { $0.isWhitespace || $0.isNewline }.joined(separator: " ") }
        let (sender, group, text) = (clean(sender), clean(group ?? ""), clean(text))
        guard !sender.isEmpty, !text.isEmpty else { return }
        // Las fechas se comparten sin milésimas: dos mensajes seguidos no pueden caer en el mismo segundo, o uno se quedaría sin contar.
        let at = max(date.timeIntervalSince1970.rounded(.down), (messages.last?.at.timeIntervalSince1970 ?? 0) + 1)
        messages.append(ChatMessage(sender: sender, group: group.isEmpty ? nil : group, text: text.count > 300 ? text.prefix(300) + "…" : text,
                                    at: Date(timeIntervalSince1970: at)))
        messages = Self.recent(messages, now: date).suffix(Self.kept)
    }

    /// Cuenta los mensajes nuevos, también los que llegaron a los otros dispositivos, y los da por contados en todos.
    public mutating func tell(others: [ChatInbox] = [], now: Date = Date()) -> String {
        let all = [self] + others
        guard all.contains(where: { !$0.messages.isEmpty || $0.toldAt != nil }) else {
            return "Aún no me ha llegado ningún WhatsApp. En los ajustes de Alfred en el iPhone tienes los pasos para que me los pase."
        }
        let recent = Self.recent(all.flatMap(\.messages), now: now).sorted { $0.at < $1.at }
        let limit = all.compactMap(\.toldAt).max() ?? .distantPast
        let pending = recent.filter { $0.at > limit }
        guard let newest = pending.last else {
            guard let last = recent.last else { return "No tienes mensajes nuevos de WhatsApp." }
            return "No tienes mensajes nuevos de WhatsApp. El último fue de \(Self.origin(last)): «\(last.text)»."
        }
        // Los más recientes, juntos por conversación y en el orden en que llegaron.
        var chats: [(origin: String, texts: [String])] = []
        for message in pending.suffix(Self.told) {
            let origin = Self.origin(message)
            if let index = chats.firstIndex(where: { $0.origin == origin }) { chats[index].texts.append(message.text) }
            else { chats.append((origin, [message.text])) }
        }
        let list = chats.map { chat in "De \(chat.origin): " + chat.texts.map { "«\($0)»" }.joined(separator: ", ") + "." }.joined(separator: " ")
        // La hora del mensaje y no la de ahora: otro puede estar todavía de camino.
        toldAt = newest.at
        let count = pending.count == 1 ? "un mensaje nuevo" : "\(pending.count) mensajes nuevos"
        return "Tienes \(count) de WhatsApp.\(pending.count > Self.told ? " Te leo los \(Self.told) últimos." : "") \(list)"
    }

    private static func recent(_ messages: [ChatMessage], now: Date) -> [ChatMessage] {
        messages.filter { now.timeIntervalSince($0.at) < days * 86400 }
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
