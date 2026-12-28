import AlfredCore
import Foundation
import Observation

struct Message: Identifiable {
    enum Author { case person, assistant }

    let id = UUID()
    let author: Author
    let text: String
    var sources: [Source] = []
    /// Si conviene ofrecer la búsqueda en internet, que aún no está activada.
    var offersSearch = false
}

/// Une la voz, la comprensión de la frase y los datos del iPhone.
@MainActor
@Observable
final class Assistant {
    enum State { case idle, listening, thinking, speaking }

    static let shared = Assistant()

    private(set) var messages: [Message] = []
    private(set) var state = State.idle
    /// Lo que se va entendiendo mientras la persona habla.
    private(set) var partialText = ""
    /// En reposo, con el micrófono atento solo al nombre.
    private(set) var isAwaitingName = false
    /// Por qué no se puede esperar el nombre.
    private(set) var notice: String?
    private(set) var mouth = MouthShape.closed

    /// Si la persona quiere que responda a su nombre.
    var listensForName = UserDefaults.standard.object(forKey: "listensForName") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(listensForName, forKey: "listensForName")
            if listensForName {
                waitForName()
            } else if state == .idle {
                stopListening()
                notice = nil
            }
        }
    }

    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let agenda = AgendaStore()
    private let notices = ReminderNotices()
    private let weather = WeatherService()
    private var work: Task<Void, Never>?
    private var isOnScreen = false
    /// Desde que se le llama hasta que se le pide que pare, vuelve a escuchar tras cada respuesta.
    private var isInConversation = false
    /// El recordatorio al que le falta la hora.
    private var pendingReminder: (identifier: String, title: String, day: Date?)?
    private var timeLimit: Task<Void, Never>?
    /// Un «recuérdame» al que le falta el qué.
    private var unfinishedRequest: String?
    /// Para entender «¿y mañana?».
    private var lastCommand: Command?
    /// Lo último que se buscó en internet. Las tareas y los eventos no se guardan aquí porque no deben salir del dispositivo.
    private var lastSearch: Exchange?

    private init() {
        listener.onName = { [weak self] in self?.called() }
        listener.onPartial = { [weak self] text in self?.partialText = text }
        listener.onFinish = { [weak self] text in self?.heard(text) }
        listener.onInterruption = { [weak self] canResume in self?.interrupted(canResume: canResume) }
        speaker.onMouth = { [weak self] shape in self?.mouth = shape }
        speaker.onFinish = { [weak self] in
            guard let self, state == .speaking else { return }
            if isInConversation { keepListening() } else { rest() }
            if pendingReminder != nil { waitForTime() }
        }
    }

    // MARK: - Lo que hace la persona

    func appeared() {
        isOnScreen = true
        if case .alfred(let voice) = Speaker.choice {
            Task.detached(priority: .utility) { await NeuralVoice.shared.prepare(voice: voice) }
        }
        Task { await updateNotices() }
        if !isAwaitingName { waitForName() }
    }

    /// Pone al día los avisos con lo que iCloud haya traído de los otros dispositivos.
    func updateNotices() async {
        await notices.update(with: await agenda.alfredReminders())
        notices.cancel(agenda.finished(among: await notices.pending().map(\.identifier)))
    }

    /// iOS no deja usar el micrófono con la app cerrada, así que se suelta todo.
    func disappeared() {
        isOnScreen = false
        isInConversation = false
        if pendingReminder != nil {
            Task { if let text = await chooseTime() { messages.append(Message(author: .assistant, text: text)) } }
        }
        stopListening()
        speaker.stop()
        if state != .thinking { state = .idle }
    }

    /// El botón del micrófono y la cara: empieza a escuchar o detiene lo que esté en marcha.
    func toggleMicrophone() {
        switch state {
        case .listening where partialText.isEmpty: endConversation()
        case .listening: listener.finish()
        case .thinking: endConversation()
        case .idle, .speaking: listenNow()
        }
    }

    /// Empieza una conversación sin esperar el nombre.
    func listenNow() {
        speaker.stop()
        isInConversation = true
        keepListening()
    }

    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, state != .thinking else { return }
        work?.cancel()
        stopListening()
        speaker.stop()
        messages.append(Message(author: .person, text: text))
        state = .thinking
        work = Task {
            let reply = await reply(to: text)
            guard !Task.isCancelled else { return }
            answer(reply)
        }
    }

    /// Cambia la voz y la deja oír.
    func chooseVoice(_ voice: Speaker.Voice) {
        Speaker.choice = voice
        work?.cancel()
        stopListening()
        speaker.stop()
        state = .speaking
        speaker.speak("Hola, soy Alfred. ¿Qué te parece mi voz?")
    }

    // MARK: - Cambios de estado

    private func keepListening() {
        work?.cancel()
        stopListening()
        state = .listening
        work = Task {
            do {
                _ = try await listener.start(.conversation)
            } catch {
                guard !Task.isCancelled else { return }
                isInConversation = false
                answer(Reply(text: error.localizedDescription))
            }
        }
    }

    private func endConversation() {
        isInConversation = false
        rest()
    }

    /// Vuelve al reposo y, si procede, a esperar el nombre.
    private func rest() {
        work?.cancel()
        stopListening()
        state = .idle
        waitForName()
    }

    private func waitForName() {
        guard isOnScreen, listensForName, state == .idle else { return }
        work?.cancel()
        work = Task {
            do {
                guard try await listener.start(.name), !Task.isCancelled else { return }
                isAwaitingName = true
                notice = nil
            } catch {
                guard !Task.isCancelled else { return }
                isAwaitingName = false
                notice = error.localizedDescription
            }
        }
    }

    private func called() {
        isAwaitingName = false
        isInConversation = true
        partialText = ""
        state = .listening
    }

    private func heard(_ text: String) {
        guard state == .listening else { return }
        // Un "vale" suelto no pide nada: se sigue escuchando sin interrumpir.
        if text.isEmpty || (pendingReminder == nil && CommandParser().parse(text) == .acknowledgment) {
            keepListening()
        } else {
            send(text)
        }
    }

    private func answer(_ reply: Reply) {
        stopListening()
        messages.append(Message(author: .assistant, text: reply.text, sources: reply.sources, offersSearch: reply.offersSearch))
        guard isOnScreen else {
            state = .idle
            return
        }
        state = .speaking
        speaker.speak(reply.text)
    }

    private func interrupted(canResume: Bool) {
        isAwaitingName = false
        partialText = ""
        if state == .speaking, !canResume {
            speaker.stop()
            state = .idle
        }
        if state == .listening { state = .idle }
        guard canResume, state == .idle else { return }
        if isInConversation, isOnScreen { keepListening() } else { waitForName() }
    }

    private func stopListening() {
        listener.cancel()
        isAwaitingName = false
        partialText = ""
    }

    // MARK: - Respuestas

    private func reply(to question: String) async -> Reply {
        let builder = ReplyBuilder()
        do {
            if let pending = pendingReminder {
                pendingReminder = nil
                if let when = CommandParser().reminderDate(in: question, day: pending.day) {
                    try agenda.reschedule(pending.identifier, due: when.date, hasTime: when.hasTime)
                    if !when.hasTime { pendingReminder = (pending.identifier, pending.title, when.date) }
                    let warning = when.hasTime ? await notify(pending.identifier, title: pending.title, at: when.date) : ""
                    return Reply(text: builder.created(title: pending.title, due: when.date, hasTime: when.hasTime) + warning)
                }
                switch CommandParser.refusal(in: question) {
                case .noNotice: return Reply(text: "Vale, lo dejo apuntado sin aviso.")
                case .anyTime:
                    pendingReminder = pending
                    return Reply(text: await chooseTime() ?? "No he podido poner la hora.")
                case nil:
                    // Ha cambiado de tema: Alfred elige la hora y responde a lo nuevo.
                    pendingReminder = pending
                    let notice = await chooseTime().map { $0 + " " } ?? ""
                    let next = await reply(to: question)
                    return Reply(text: notice + next.text, sources: next.sources, offersSearch: next.offersSearch)
                }
            }
            let text: String
            var question = question
            var command = CommandParser().parse(question, after: lastCommand)
            if let start = unfinishedRequest {
                unfinishedRequest = nil
                if command != .stop, command != .thanks {
                    question = "\(start) \(question)"
                    command = CommandParser().parse(question)
                }
            }
            // Las reglas son inmediatas; el modelo solo interviene si no reconocen la frase.
            if case .question = command, !CommandParser.isClearQuestion(question) {
                switch await Interpreter.meaning(of: question, context: recentMessages) {
                case .request(let sentence) where !sentence.isEmpty:
                    command = CommandParser().parse(sentence)
                    if case .question = command { command = .question(question) }
                case .chat:
                    if let text = await OpenQuestions.answer(question, context: nil, after: lastSearch) { return Reply(text: text) }
                default: break
                }
            }
            lastCommand = command
            switch command {
            case .tasks(let period):
                text = builder.tasks(try await agenda.tasks(), period: period)
            case .events(let period, let importantOnly):
                text = builder.events(try await agenda.events(in: period), period: period, importantOnly: importantOnly)
            case .weather(let period, let city):
                let (forecast, place) = try await weather.forecast(city: city)
                text = builder.weather(forecast, period: period, place: place)
            case .summary(let period):
                text = await summary(period, builder: builder)
            case .createReminder(let title, let due, let hasTime):
                guard !title.isEmpty else {
                    unfinishedRequest = question
                    return Reply(text: "¿Qué quieres que te recuerde?")
                }
                let identifier = try await agenda.createReminder(title: title, due: due, hasTime: hasTime)
                if !hasTime { pendingReminder = (identifier, title, due) }
                var warning = ""
                if hasTime, let due { warning = await notify(identifier, title: title, at: due) }
                text = builder.created(title: title, due: due, hasTime: hasTime) + warning
            case .time: text = builder.currentTime()
            case .date: text = builder.currentDate()
            case .greeting: text = ReplyBuilder.greeting(for: question)
            case .help: text = ReplyBuilder.help
            case .acknowledgment: text = "Dime, ¿qué más necesitas?"
            case .stop, .thanks:
                isInConversation = false
                text = ReplyBuilder.farewell(for: question)
            case .question(let question):
                let reply = try await OnlineAnswers.answer(question, after: lastSearch)
                lastSearch = Exchange(question: question, answer: reply.text)
                return reply
            }
            return Reply(text: text)
        } catch {
            return Reply(text: error.localizedDescription)
        }
    }

    /// Los últimos mensajes, solo para el modelo del propio dispositivo.
    private var recentMessages: String {
        messages.dropLast().suffix(4)
            .map { "\($0.author == .person ? "Persona" : "Alfred"): \($0.text.prefix(200))" }
            .joined(separator: "\n")
    }

    /// Si la persona no contesta a qué hora quiere el aviso, Alfred la elige y se lo dice.
    private func waitForTime() {
        timeLimit?.cancel()
        timeLimit = Task {
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, partialText.isEmpty, state == .idle || state == .listening,
                  let text = await chooseTime() else { return }
            // Mientras se guardaba ha podido empezar a hablar: entonces basta con dejarlo escrito.
            guard partialText.isEmpty, state == .idle || state == .listening else {
                messages.append(Message(author: .assistant, text: text))
                return
            }
            work?.cancel()
            answer(Reply(text: text))
        }
    }

    /// Programa el aviso. Devuelve lo que hay que contar a la persona si iOS no lo permite.
    private func notify(_ identifier: String, title: String, at date: Date) async -> String {
        if await notices.schedule(identifier, title: title, at: date) {
            guard !agenda.syncsReminders, !UserDefaults.standard.bool(forKey: "explainedSync") else { return "" }
            UserDefaults.standard.set(true, forKey: "explainedSync")
            return " Solo te avisará este dispositivo. Para que avisen todos, activa Recordatorios en Ajustes, tu nombre, iCloud."
        }
        return " Pero no puedo avisarte: activa mis notificaciones en Ajustes, Apps, Alfred."
    }

    /// Pone una hora razonable al recordatorio que no la tiene.
    private func chooseTime() async -> String? {
        guard let pending = pendingReminder else { return nil }
        pendingReminder = nil
        let due = CommandParser().sensibleTime(on: pending.day)
        do {
            try agenda.reschedule(pending.identifier, due: due, hasTime: true)
        } catch {
            return error.localizedDescription
        }
        let warning = await notify(pending.identifier, title: pending.title, at: due)
        return ReplyBuilder().created(title: pending.title, due: due, hasTime: true) + warning
    }

    /// Si falla una parte (por ejemplo, sin conexión no hay clima), se cuenta el resto.
    private func summary(_ period: Period, builder: ReplyBuilder) async -> String {
        var parts: [String] = []
        do {
            parts.append(builder.events(try await agenda.events(in: period), period: period, importantOnly: false))
        } catch { parts.append(error.localizedDescription) }
        do {
            parts.append(builder.tasks(try await agenda.tasks(), period: period))
        } catch { parts.append(error.localizedDescription) }
        if period == .today {
            do {
                let (forecast, place) = try await weather.forecast(city: nil)
                parts.append(builder.weather(forecast, period: period, place: place))
            } catch { parts.append(error.localizedDescription) }
        }
        return parts.joined(separator: " ")
    }
}

/// Un fallo explicado con palabras que la persona puede leer u oír.
struct AssistantError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
