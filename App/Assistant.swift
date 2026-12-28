import AlfredCore
import Foundation
import Observation

struct Message: Identifiable {
    enum Author { case person, assistant }

    let id = UUID()
    let author: Author
    let text: String
    var sources: [Source] = []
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
    private let weather = WeatherService()
    private var work: Task<Void, Never>?
    private var isOnScreen = false
    private var wasCalledByName = false

    private init() {
        listener.onName = { [weak self] in self?.called() }
        listener.onPartial = { [weak self] text in self?.partialText = text }
        listener.onFinish = { [weak self] text in self?.heard(text) }
        listener.onInterruption = { [weak self] canResume in self?.interrupted(canResume: canResume) }
        speaker.onMouth = { [weak self] shape in self?.mouth = shape }
        speaker.onFinish = { [weak self] in
            if self?.state == .speaking { self?.rest() }
        }
    }

    // MARK: - Lo que hace la persona

    func appeared() {
        isOnScreen = true
        if case .alfred(let voice) = Speaker.choice {
            Task.detached(priority: .utility) { await NeuralVoice.shared.prepare(voice: voice) }
        }
        if !isAwaitingName { waitForName() }
    }

    /// iOS no deja usar el micrófono con la app cerrada, así que se suelta todo.
    func disappeared() {
        isOnScreen = false
        stopListening()
        speaker.stop()
        if state != .thinking { state = .idle }
    }

    /// El botón del micrófono y la cara: empieza a escuchar o detiene lo que esté en marcha.
    func toggleMicrophone() {
        switch state {
        case .listening where partialText.isEmpty: rest()
        case .listening: listener.finish()
        case .thinking: rest()
        case .idle, .speaking: listenNow()
        }
    }

    /// Escucha una pregunta sin esperar el nombre.
    func listenNow() {
        work?.cancel()
        stopListening()
        speaker.stop()
        wasCalledByName = false
        state = .listening
        work = Task {
            do {
                _ = try await listener.start(.question)
            } catch {
                guard !Task.isCancelled else { return }
                answer(Reply(text: error.localizedDescription))
            }
        }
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
        wasCalledByName = true
        partialText = ""
        state = .listening
    }

    private func heard(_ text: String) {
        guard state == .listening else { return }
        if !text.isEmpty {
            send(text)
        } else if wasCalledByName {
            // Quizá solo se mencionó el nombre: mejor volver al reposo sin decir nada.
            rest()
        } else {
            answer(Reply(text: "No te he oído. Toca el micrófono y vuelve a intentarlo."))
        }
    }

    private func answer(_ reply: Reply) {
        stopListening()
        messages.append(Message(author: .assistant, text: reply.text, sources: reply.sources))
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
        if canResume { waitForName() }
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
            let text: String
            switch CommandParser().parse(question) {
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
                    return Reply(text: "¿Qué quieres que te recuerde? Dímelo en una sola frase, como «recuérdame comprar pan mañana».")
                }
                try await agenda.createReminder(title: title, due: due, hasTime: hasTime)
                text = builder.created(title: title, due: due, hasTime: hasTime)
            case .time: text = builder.currentTime()
            case .date: text = builder.currentDate()
            case .greeting: text = "¡Hola! ¿En qué te ayudo?"
            case .help: text = ReplyBuilder.help
            case .question(let question):
                return try await OnlineAnswers.answer(question)
            }
            return Reply(text: text)
        } catch {
            return Reply(text: error.localizedDescription)
        }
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
