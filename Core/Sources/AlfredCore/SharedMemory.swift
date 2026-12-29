import Foundation

/// La memoria que comparten los dispositivos. El formato está explicado en MEMORIA.md y lo lee también Windows/core/memory.js.
/// Cada dispositivo escribe solo su documento y lee los de los demás: así nunca hay dos escribiendo el mismo archivo.
public struct SharedDocument: Codable, Equatable, Sendable {
    public static let currentFormat = 1
    static let keptMessages = 200

    public struct Device: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let kind: String

        public init(id: String, name: String, kind: String) {
            self.id = id
            self.name = name
            self.kind = kind
        }

        public var isApple: Bool { kind == "iphone" || kind == "ipad" }
    }

    public struct Message: Codable, Equatable, Sendable {
        public enum Author: String, Codable, Sendable { case person, assistant }

        public let id: String
        public let author: Author
        public let text: String
        public let at: Date
        public let sources: [Source]?

        public init(id: String, author: Author, text: String, at: Date, sources: [Source]) {
            self.id = id
            self.author = author
            self.text = text
            self.at = at
            self.sources = sources
        }
    }

    /// Un recordatorio pedido a Alfred en un ordenador.
    public struct Reminder: Codable, Equatable, Sendable {
        public let id: String
        public var title: String
        public var due: Date?
        public var hasTime: Bool
        public var isDone: Bool
        /// Se ha pedido borrarlo, no solo darlo por hecho. Falta en las versiones antiguas.
        public var isDeleted: Bool?
        public var changedAt: Date

        public init(id: String, title: String, due: Date?, hasTime: Bool, isDone: Bool, isDeleted: Bool? = nil, changedAt: Date) {
            self.id = id
            self.title = title
            self.due = due
            self.hasTime = hasTime
            self.isDone = isDone
            self.isDeleted = isDeleted
            self.changedAt = changedAt
        }

        /// Recordatorios guarda la hora sin segundos.
        func saysTheSame(as other: Reminder) -> Bool {
            let isSameDate = switch (due, other.due) {
            case (nil, nil): true
            case (let one?, let two?): abs(one.timeIntervalSince(two)) < 60
            default: false
            }
            return title == other.title && isSameDate && hasTime == other.hasTime && isDone == other.isDone
        }
    }

    /// Un evento nuevo, o un cambio en algo que nació en Calendario o Recordatorios, pedido en un ordenador. Dice cómo tiene que quedar.
    public struct Change: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case task, event }

        public let id: String
        public let kind: Kind
        public var title: String
        public var isDeleted: Bool
        public var changedAt: Date
        /// Solo en las tareas.
        public var due: Date?
        public var hasTime: Bool?
        public var isDone: Bool?
        /// Solo en los eventos.
        public var start: Date?
        public var end: Date?
        public var isAllDay: Bool?
    }

    /// Una alarma. Suena en el dispositivo en el que se pidió; las de un ordenador, también en el iPhone.
    public struct Alarm: Codable, Equatable, Sendable {
        public let id: String
        public var title: String
        /// Si se repite, de aquí solo vale la hora.
        public var at: Date
        /// Del 1, el lunes, al 7. Vacío, suena una sola vez.
        public var days: [Int]
        /// El identificador del dispositivo en el que se pidió.
        public let device: String
        public var isOn: Bool
        public var changedAt: Date

        public init(id: String, title: String, at: Date, days: [Int], device: String, isOn: Bool = true, changedAt: Date) {
            self.id = id
            self.title = title
            self.at = at
            self.days = days
            self.device = device
            self.isOn = isOn
            self.changedAt = changedAt
        }

        /// Cuándo suena después de `now`, o nil si ya no suena más.
        public func next(after now: Date, calendar: Calendar = .current) -> Date? {
            guard isOn else { return nil }
            if days.isEmpty { return at > now ? at : nil }
            let time = calendar.dateComponents([.hour, .minute], from: at)
            return days.compactMap { day in
                // En Calendar, el domingo es el 1.
                calendar.nextDate(after: now, matching: DateComponents(hour: time.hour, minute: time.minute, weekday: day % 7 + 1), matchingPolicy: .nextTime)
            }.min()
        }
    }

    /// Lo que el iPhone o el iPad ven en Calendario y Recordatorios, para que lo sepan los ordenadores.
    public struct Agenda: Codable, Equatable, Sendable {
        public struct Event: Codable, Equatable, Sendable {
            /// Lo elige el iPhone o el iPad, y vuelve tal cual en `Change.id`. Falta en las versiones antiguas.
            public let id: String?
            public let title: String
            public let start: Date
            public let end: Date
            public let isAllDay: Bool
            public let isImportant: Bool

            public init(id: String? = nil, title: String, start: Date, end: Date, isAllDay: Bool, isImportant: Bool) {
                self.id = id
                self.title = title
                self.start = start
                self.end = end
                self.isAllDay = isAllDay
                self.isImportant = isImportant
            }
        }

        public struct Task: Codable, Equatable, Sendable {
            public let id: String
            public let title: String
            public let due: Date?
            public let hasTime: Bool

            public init(id: String, title: String, due: Date?, hasTime: Bool) {
                self.id = id
                self.title = title
                self.due = due
                self.hasTime = hasTime
            }
        }

        public var readAt: Date
        public let events: [Event]
        public let tasks: [Task]

        public init(readAt: Date, events: [Event], tasks: [Task]) {
            self.readAt = readAt
            self.events = events
            self.tasks = tasks
        }
    }

    public var format = SharedDocument.currentFormat
    public let device: Device
    public private(set) var updatedAt = Date(timeIntervalSince1970: 0)
    public private(set) var clearedAt: Date?
    public private(set) var messages: [Message] = []
    public private(set) var reminders: [Reminder] = []
    /// Vacío quiere decir que este dispositivo sabe aplicar cambios y no ha visto ninguno. En el de una versión antigua falta.
    public private(set) var changes: [Change]? = []
    public private(set) var alarms: [Alarm]? = []
    /// Lo que la persona ha enseñado a Alfred en este dispositivo o ha cambiado desde él.
    public private(set) var lessons: [Lesson]? = []
    public private(set) var agenda: Agenda?
    /// Los WhatsApp que ha recibido este dispositivo. Falta en las versiones antiguas.
    public private(set) var chats: ChatInbox?

    public init(device: Device) { self.device = device }

    // MARK: - Leer y escribir

    /// Devuelve nil si no es de Alfred o si iCloud aún no lo ha bajado entero.
    public init?(data: Data) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let document = try? decoder.decode(SharedDocument.self, from: data),
              document.format == Self.currentFormat, !document.device.id.isEmpty else { return nil }
        self = document
        // El documento guardado por una versión antigua.
        changes = changes ?? []
        alarms = alarms ?? []
        lessons = lessons ?? []
    }

    public var data: Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data()
    }

    // MARK: - Cambios de este dispositivo

    public mutating func add(_ message: Message, now: Date = Date()) {
        messages = Array((messages + [message]).suffix(Self.keptMessages))
        updatedAt = now
    }

    public mutating func clearMessages(now: Date = Date()) {
        messages = []
        clearedAt = now
        updatedAt = now
    }

    /// Lo que se sabe de los recordatorios pedidos en los ordenadores. Los completados hace dos meses se olvidan.
    public mutating func setReminders(_ new: [Reminder], now: Date = Date()) {
        let kept = new.filter { !$0.isDone || $0.changedAt > now.addingTimeInterval(-60 * 86400) }.sorted { $0.id < $1.id }
        guard kept != reminders else { return }
        reminders = kept
        updatedAt = now
    }

    /// Los cambios que este dispositivo ya ha visto: es el acuse para los ordenadores.
    public mutating func setChanges(_ new: [Change], now: Date = Date()) {
        let kept = new.filter { $0.changedAt > now.addingTimeInterval(-60 * 86400) }.sorted { $0.id < $1.id }
        guard kept != changes else { return }
        changes = kept
        updatedAt = now
    }

    /// Pone, cambia o apaga una alarma, también si es de otro dispositivo.
    public mutating func setAlarm(_ alarm: Alarm, now: Date = Date()) {
        var alarm = alarm
        let all = alarms ?? []
        // Las fechas se escriben sin milésimas: dos cambios seguidos tienen que quedar en orden.
        alarm.changedAt = max(now, all.first { $0.id == alarm.id }?.changedAt.addingTimeInterval(1) ?? now)
        alarms = (all.filter { $0.id != alarm.id && ($0.isOn || $0.changedAt > now.addingTimeInterval(-60 * 86400)) } + [alarm]).sorted { $0.id < $1.id }
        updatedAt = now
    }

    public mutating func setChats(_ new: ChatInbox, now: Date = Date()) {
        guard new != chats else { return }
        chats = new
        updatedAt = now
    }

    /// Aprende, cambia u olvida algo, también si se enseñó en otro dispositivo.
    public mutating func setLesson(_ lesson: Lesson, now: Date = Date()) {
        var lesson = lesson
        let all = lessons ?? []
        // El otro dispositivo puede tener el reloj adelantado.
        lesson.changedAt = max(now, lesson.changedAt.addingTimeInterval(1), all.first { $0.id == lesson.id }?.changedAt.addingTimeInterval(1) ?? now)
        lessons = (all.filter { $0.id != lesson.id && (!$0.isDeleted || $0.changedAt > now.addingTimeInterval(-60 * 86400)) } + [lesson]).sorted { $0.id < $1.id }
        updatedAt = now
    }

    /// Si no ha cambiado nada, solo se vuelve a escribir cada diez minutos: cada cambio es una subida a iCloud.
    public mutating func setAgenda(_ new: Agenda) {
        if let agenda, agenda.events == new.events, agenda.tasks == new.tasks,
           new.readAt.timeIntervalSince(agenda.readAt) < 600 { return }
        agenda = new
        updatedAt = new.readAt
    }

    // MARK: - Unir los dispositivos

    /// La conversación completa, con el dispositivo en el que se dijo cada cosa.
    public static func conversation(_ documents: [SharedDocument]) -> [(message: Message, device: Device)] {
        let cleared = documents.compactMap(\.clearedAt).max() ?? .distantPast
        var known: Set<String> = []
        let all = documents.flatMap { document in document.messages.map { (message: $0, device: document.device) } }
            .filter { $0.message.at > cleared && known.insert($0.message.id).inserted }
        // La pregunta y su respuesta pueden caer en el mismo segundo.
        return Array(all.enumerated().sorted { one, two in
            let (a, b) = (one.element.message, two.element.message)
            if a.at != b.at { return a.at < b.at }
            if a.author != b.author { return a.author == .person }
            return one.offset < two.offset
        }.map(\.element).suffix(keptMessages))
    }

    /// De cada recordatorio vale el cambio más reciente.
    public static func reminders(_ documents: [SharedDocument]) -> [Reminder] {
        var latest: [String: Reminder] = [:]
        for reminder in documents.sorted(by: { $0.device.id < $1.device.id }).flatMap(\.reminders) {
            if let known = latest[reminder.id], known.changedAt >= reminder.changedAt { continue }
            latest[reminder.id] = reminder
        }
        return latest.values.sorted { $0.id < $1.id }
    }

    /// De cada cosa aprendida vale el cambio más reciente. No incluye las olvidadas. Las más antiguas, primero.
    public static func lessons(_ documents: [SharedDocument]) -> [Lesson] {
        var latest: [String: Lesson] = [:]
        for lesson in documents.sorted(by: { $0.device.id < $1.device.id }).flatMap({ $0.lessons ?? [] }) {
            if let known = latest[lesson.id], known.changedAt >= lesson.changedAt { continue }
            latest[lesson.id] = lesson
        }
        return latest.values.filter { !$0.isDeleted }.sorted { ($0.changedAt, $0.id) < ($1.changedAt, $1.id) }
    }

    /// De cada alarma vale el cambio más reciente. Incluye las apagadas.
    public static func alarms(_ documents: [SharedDocument]) -> [Alarm] {
        var latest: [String: Alarm] = [:]
        for alarm in documents.sorted(by: { $0.device.id < $1.device.id }).flatMap({ $0.alarms ?? [] }) {
            if let known = latest[alarm.id], known.changedAt >= alarm.changedAt { continue }
            latest[alarm.id] = alarm
        }
        return latest.values.sorted { $0.id < $1.id }
    }
}

/// Qué hacer en Calendario y Recordatorios con lo que se ha cambiado en los ordenadores.
public struct ChangePlan: Equatable, Sendable {
    /// Los que hay que aplicar aquí. Si no hay nada con ese `id` y es un evento sin borrar, hay que crearlo con `Ref: <id>` en las notas.
    public private(set) var apply: [SharedDocument.Change] = []
    /// Lo que hay que guardar con `setChanges` después de aplicarlos.
    public private(set) var known: [SharedDocument.Change] = []

    public init(own: SharedDocument, others: [SharedDocument]) {
        var latest: [String: SharedDocument.Change] = [:]
        for change in (others + [own]).sorted(by: { $0.device.id < $1.device.id }).flatMap({ $0.changes ?? [] }) {
            if let known = latest[change.id], known.changedAt >= change.changedAt { continue }
            latest[change.id] = change
        }
        known = latest.values.sorted { $0.id < $1.id }
        // Lo que ya ha visto este dispositivo o el otro de Apple no se repite: lo trae iCloud.
        let seen = ([own] + others).filter(\.device.isApple).flatMap { $0.changes ?? [] }
        apply = known.filter { change in !seen.contains { $0.id == change.id && $0.changedAt >= change.changedAt } }
    }
}

/// Qué hacer en la app Recordatorios con lo que se pidió en los ordenadores.
public struct ReminderPlan: Equatable, Sendable {
    /// Los que hay que crear aquí.
    public private(set) var create: [SharedDocument.Reminder] = []
    /// Los que ya están y han cambiado en otro dispositivo. Los que llevan `isDeleted` hay que borrarlos.
    public private(set) var update: [SharedDocument.Reminder] = []
    /// Lo que este dispositivo pasa a saber de cada uno.
    public private(set) var known: [SharedDocument.Reminder] = []

    /// - Parameters:
    ///   - own: el documento de este dispositivo.
    ///   - others: los de los demás.
    ///   - local: los que hay ahora en la app Recordatorios, por su identificador compartido.
    public init(own: SharedDocument, others: [SharedDocument], local: [String: SharedDocument.Reminder], now: Date = Date()) {
        let mine = Dictionary(own.reminders.map { ($0.id, $0) }) { first, _ in first }
        let onAnotherApple = Set(others.filter(\.device.isApple).flatMap(\.reminders).map(\.id))
        for shared in SharedDocument.reminders(others + [own]) {
            let before = mine[shared.id]
            if let here = local[shared.id] {
                let isNews = before.map { shared.changedAt > $0.changedAt } ?? true
                if isNews {
                    if shared.isDeleted == true || !shared.saysTheSame(as: here) { update.append(shared) }
                    known.append(shared)
                } else if here.saysTheSame(as: shared) {
                    known.append(shared)
                } else {
                    // Se ha cambiado o completado en la app Recordatorios.
                    var changed = here
                    changed.changedAt = now
                    known.append(changed)
                }
            } else if var before {
                // Estaba y ya no: se ha borrado.
                if !before.isDone, shared.changedAt <= before.changedAt {
                    before.isDone = true
                    before.changedAt = now
                    known.append(before)
                } else {
                    known.append(shared)
                }
            } else if !shared.isDone, !onAnotherApple.contains(shared.id), shared.due ?? now > now.addingTimeInterval(-86400) {
                // Si ya lo ha creado el otro dispositivo de Apple, lo traerá iCloud: crearlo aquí lo duplicaría.
                create.append(shared)
                known.append(shared)
            }
        }
    }
}
