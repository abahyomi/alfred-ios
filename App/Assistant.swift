import AlfredCore
import Foundation
import Observation

struct Message: Identifiable {
    enum Author { case person, assistant }

    let id = UUID()
    let author: Author
    let text: String
}

/// Une la voz, la comprensión de la frase y los datos del iPhone.
@MainActor
@Observable
final class Assistant {
    enum State { case idle, listening, thinking, speaking }

    private(set) var messages: [Message] = []
    private(set) var state = State.idle
    /// Lo que se va entendiendo mientras la persona habla.
    private(set) var partialText = ""

    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let agenda = AgendaStore()
    private let weather = WeatherService()
    private var work: Task<Void, Never>?

    init() {
        listener.onPartial = { [weak self] text in self?.partialText = text }
        listener.onFinish = { [weak self] text in self?.heard(text) }
        speaker.onFinish = { [weak self] in
            if self?.state == .speaking { self?.state = .idle }
        }
    }

    /// El botón del micrófono: empieza a escuchar o detiene lo que esté en marcha.
    func toggleMicrophone() {
        switch state {
        case .listening:
            listener.finish()
        case .thinking:
            work?.cancel()
            state = .idle
        case .idle, .speaking:
            speaker.stop()
            partialText = ""
            state = .listening
            work = Task {
                do {
                    try await listener.start()
                } catch {
                    guard !Task.isCancelled else { return }
                    answer(error.localizedDescription)
                }
            }
        }
    }

    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, state != .thinking else { return }
        if state == .listening { listener.cancel() }
        speaker.stop()
        partialText = ""
        messages.append(Message(author: .person, text: text))
        state = .thinking
        work = Task {
            let reply = await reply(to: text)
            guard !Task.isCancelled else { return }
            answer(reply)
        }
    }

    private func heard(_ text: String) {
        guard state == .listening else { return }
        state = .idle
        partialText = ""
        if text.isEmpty {
            answer("No te he oído. Toca el micrófono y vuelve a intentarlo.")
        } else {
            send(text)
        }
    }

    private func answer(_ text: String) {
        messages.append(Message(author: .assistant, text: text))
        state = .speaking
        speaker.speak(text)
    }

    private func reply(to text: String) async -> String {
        let builder = ReplyBuilder()
        do {
            switch CommandParser().parse(text) {
            case .tasks(let period):
                return builder.tasks(try await agenda.tasks(), period: period)
            case .events(let period, let importantOnly):
                return builder.events(try await agenda.events(in: period), period: period, importantOnly: importantOnly)
            case .weather(let period, let city):
                let (forecast, place) = try await weather.forecast(city: city)
                return builder.weather(forecast, period: period, place: place)
            case .summary(let period):
                return await summary(period, builder: builder)
            case .createReminder(let title, let due, let hasTime):
                guard !title.isEmpty else {
                    return "¿Qué quieres que te recuerde? Dímelo en una sola frase, como «recuérdame comprar pan mañana»."
                }
                try await agenda.createReminder(title: title, due: due, hasTime: hasTime)
                return builder.created(title: title, due: due, hasTime: hasTime)
            case .time: return builder.currentTime()
            case .date: return builder.currentDate()
            case .greeting: return "¡Hola! ¿En qué te ayudo?"
            case .help: return ReplyBuilder.help
            case .unknown(let question):
                return await OpenQuestions.answer(question) ?? "Eso todavía no lo sé responder. " + ReplyBuilder.help
            }
        } catch {
            return error.localizedDescription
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
