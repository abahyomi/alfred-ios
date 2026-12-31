import AlfredCore
import Foundation
import Observation
import UIKit

struct Message: Identifiable {
    enum Author { case person, assistant }

    var id = UUID().uuidString.lowercased()
    let author: Author
    let text: String
    var at = Date()
    var sources: [Source] = []
    /// Si conviene ofrecer la búsqueda en internet, que aún no está activada.
    var offersSearch = false
    /// El otro dispositivo en el que se dijo, si no fue en este.
    var device: String?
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
            keepMicrophone()
            if listensForName {
                waitForName()
            } else if state == .idle {
                stopListening()
                notice = nil
            }
        }
    }

    /// Si sigue atento a su nombre con otra app delante o la pantalla bloqueada.
    var listensInBackground = UserDefaults.standard.object(forKey: "listensInBackground") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(listensInBackground, forKey: "listensInBackground")
            keepMicrophone()
        }
    }

    /// Si apagar la pantalla le impediría seguir oyendo.
    var needsScreen: Bool { state != .idle || (isAwaitingName && !listensInBackground) }

    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let agenda = AgendaStore()
    private let notices = ReminderNotices()
    private let weather = WeatherService()
    @ObservationIgnored private lazy var planner = Planner(
        agenda: agenda, notices: notices,
        alarms: { [weak self] in self.map { SharedDocument.alarms($0.otherMemories + [$0.memory]) } ?? [] },
        deviceName: { [weak self] id in
            guard let self, id != memory.device.id else { return nil }
            return otherMemories.first { $0.device.id == id }?.device.name ?? "otro dispositivo"
        },
        saveAlarm: { [weak self] in self?.save($0) })
    @ObservationIgnored private lazy var teacher = Teacher(
        lessons: { [weak self] in self?.lessons ?? [] },
        save: { [weak self] in self?.save($0) })
    private var work: Task<Void, Never>?
    private var isOnScreen = false
    /// Fuera de la pantalla, pero todavía con el micrófono abierto.
    private var isAwakeInBackground = false
    private var isPresent: Bool { isOnScreen || isAwakeInBackground }
    /// La frase que se está oyendo empezó con el nombre.
    private var wasCalled = false
    /// En segundo plano, cierra la conversación si nadie dice nada.
    private var quiet: Task<Void, Never>?
    /// Desde que se le llama hasta que se le pide que pare, vuelve a escuchar tras cada respuesta.
    private var isInConversation = false
    /// El recordatorio al que le falta la hora.
    private var pendingReminder: (identifier: String, title: String, day: Date?)?
    private var timeLimit: Task<Void, Never>?
    /// Un «recuérdame» al que le falta el qué.
    private var unfinishedRequest: String?
    /// Lo que se ha hecho en esta respuesta, por si la persona quiere que lo recuerde.
    private var requests: [String] = []
    /// Para entender «¿y mañana?».
    private var lastCommand: Command?
    /// Lo último que se buscó en internet. Las tareas y los eventos no se guardan aquí porque no deben salir del dispositivo.
    private var lastSearch: Exchange?
    private var openReplies: Set<String> = []

    /// La memoria que se comparte con los otros dispositivos, si la persona ha elegido una carpeta.
    private(set) var isSharing = SharedFolder.isChosen
    private(set) var sharingProblem: String?
    /// Los otros dispositivos con los que comparte.
    private(set) var otherDevices: [String] = []
    private var memory = LocalMemory.load(device: SharedFolder.device)
    /// Lo último que se leyó de los otros dispositivos.
    private var otherMemories: [SharedDocument] = []
    private var isExchanging = false
    /// Ha habido algo nuevo mientras se compartía: hay que repetir.
    private var hasNews = false
    private var sharing: Task<Void, Never>?
    /// Hasta qué mensaje de otro dispositivo se ha seguido el hilo.
    private var contextDate = Date.distantPast

    private init() {
        listener.onName = { [weak self] in self?.called() }
        listener.onPartial = { [weak self] text in self?.partialText = text }
        listener.onFinish = { [weak self] text in self?.heard(text) }
        listener.onInterruption = { [weak self] canResume in self?.interrupted(canResume: canResume) }
        notices.onResponse = { [weak self] response, identifier, title in
            guard let self else { return }
            let text = await planner.answerNotice(response, id: identifier, title: title)
            if let text { notices.confirm(text) }
            await exchangeMemory()
        }
        speaker.onMouth = { [weak self] shape in self?.mouth = shape }
        speaker.onFinish = { [weak self] in
            guard let self, state == .speaking else { return }
            if isInConversation { keepListening() } else { rest() }
            if pendingReminder != nil { waitForTime() }
        }
    }

    // MARK: - Lo que hace la persona

    func appeared() {
        let returns = isAwakeInBackground
        isOnScreen = true
        OwnMind.shared.setOnScreen(true)
        isAwakeInBackground = false
        listener.isInBackground = false
        notices.clearDeafness()
        ExaKey.allowWhenLocked()
        keepMicrophone()
        if case .alfred(let voice) = Speaker.choice {
            Task.detached(priority: .utility) { await NeuralVoice.shared.prepare(voice: voice) }
        }
        sharing?.cancel()
        sharing = Task {
            await updateNotices()
            // Con Alfred en pantalla, lo que se diga en el ordenador aparece aquí al poco rato.
            while !Task.isCancelled, isSharing {
                try? await Task.sleep(for: .seconds(isOnScreen ? 15 : 60))
                guard !Task.isCancelled else { return }
                await updateNotices()
            }
        }
        if returns, state == .listening, partialText.isEmpty { return keepListening() }
        if returns || !isAwaitingName { waitForName() }
    }

    /// Pone al día los avisos con lo que iCloud haya traído de los otros dispositivos.
    func updateNotices() async {
        await exchangeMemory()
        let reminders = await agenda.alfredReminders()
        for late in await notices.postponed(among: reminders) { try? agenda.changeReminder(late.identifier, due: late.date) }
        await notices.update(with: reminders)
        notices.cancel(agenda.finished(among: await notices.pending().map(\.identifier) + notices.delivered()))
        await planner.updateAlarms()
    }

    /// Con otra app delante o la pantalla bloqueada: sigue escuchando si puede y, si no, lo suelta todo.
    func disappeared() {
        isOnScreen = false
        OwnMind.shared.setOnScreen(false)
        if listener.staysOpen, listener.isOpen {
            isAwakeInBackground = true
            listener.isInBackground = true
            if isSharing { Task { await exchangeMemory() } }
            // Cambia al oído que funciona en segundo plano.
            if state == .idle { waitForName() }
            if state == .listening, partialText.isEmpty { keepListening() }
            return
        }
        isInConversation = false
        sharing?.cancel()
        if isSharing {
            // Un momento más para que lo último que se ha dicho llegue a la carpeta.
            let pause = UIApplication.shared.beginBackgroundTask()
            Task {
                await exchangeMemory()
                UIApplication.shared.endBackgroundTask(pause)
            }
        }
        if pendingReminder != nil {
            Task { if let text = await chooseTime() { add(Message(author: .assistant, text: text)) } }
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
        wasCalled = false
        continueFromOtherDevice()
        add(Message(author: .person, text: text))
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
        speaker.keepsMicrophone = listener.staysOpen && listener.isOpen
        speaker.speak("Hola, soy Alfred. ¿Qué te parece mi voz?")
    }

    // MARK: - Cambios de estado

    private func keepListening() {
        Interpreter.prepare()
        work?.cancel()
        stopListening()
        state = .listening
        work = Task {
            do {
                _ = try await listener.start(.conversation)
            } catch {
                guard !Task.isCancelled else { return }
                isInConversation = false
                guard isOnScreen else { return rest() }
                answer(Reply(text: error.localizedDescription))
            }
        }
        if isAwakeInBackground { endWhenQuiet() }
    }

    /// Sin la pantalla a la vista es fácil olvidar que Alfred sigue escuchando.
    private func endWhenQuiet() {
        quiet = Task {
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, isAwakeInBackground, state == .listening, partialText.isEmpty, pendingReminder == nil else { return }
            unfinishedRequest = nil
            endConversation()
        }
    }

    /// Deja el micrófono abierto si la persona quiere que la oiga en segundo plano.
    private func keepMicrophone() {
        listener.staysOpen = listensInBackground && listensForName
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
        guard isPresent, listensForName, state == .idle else { return }
        work?.cancel()
        work = Task {
            // Tras una llamada, iOS puede tardar unos segundos en devolver el micrófono.
            for delay in isOnScreen ? [0] : [0, 1, 4, 10] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                do {
                    guard try await listener.start(.name), !Task.isCancelled else { return }
                    isAwaitingName = true
                    notice = nil
                    if isAwakeInBackground { notices.clearDeafness() }
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    isAwaitingName = false
                    notice = error.localizedDescription
                }
            }
            if isAwakeInBackground { notices.warnOfDeafness(in: 1) }
        }
    }

    private func called() {
        isAwaitingName = false
        Interpreter.prepare()
        isInConversation = true
        wasCalled = true
        partialText = ""
        state = .listening
    }

    private func heard(_ text: String) {
        guard state == .listening else { return }
        // Un "vale" suelto no pide nada: se sigue escuchando sin interrumpir.
        if text.isEmpty || (pendingReminder == nil && !planner.isWaiting && !teacher.isWaiting && CommandParser().parse(text) == .acknowledgment) {
            keepListening()
        } else if isAwakeInBackground, !wasCalled, !isMeantForAlfred(text) {
            endConversation()
        } else {
            send(text)
        }
    }

    /// En segundo plano, lo que se oye después de una respuesta puede ser la tele u otra persona: no se busca en internet.
    private func isMeantForAlfred(_ text: String) -> Bool {
        guard pendingReminder == nil, unfinishedRequest == nil, !planner.isWaiting, !teacher.expects(text) else { return true }
        return switch CommandParser().parse(text, after: lastCommand) {
        case .question: CommandParser.isClearQuestion(text)
        // «Cambia eso»: lo puede haber dicho cualquiera.
        case .edit(let query, _): query.isSure || query.isLast
        default: true
        }
    }

    private func answer(_ reply: Reply) {
        stopListening()
        add(Message(author: .assistant, text: reply.text, sources: reply.sources, offersSearch: reply.offersSearch))
        guard isPresent else {
            state = .idle
            return
        }
        state = .speaking
        speaker.keepsMicrophone = listener.staysOpen && listener.isOpen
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
        if isAwakeInBackground {
            isInConversation = false
            // Si la llamada acaba y no recupera el micrófono, la persona tiene que saberlo.
            if !canResume { notices.warnOfDeafness(in: 600) }
        }
        guard canResume, state == .idle else { return }
        if isInConversation, isOnScreen { keepListening() } else { waitForName() }
    }

    private func stopListening() {
        quiet?.cancel()
        listener.cancel()
        isAwaitingName = false
        partialText = ""
    }

    // MARK: - Memoria compartida

    private func add(_ message: Message) {
        messages.append(message)
        guard isSharing else { return }
        memory.add(.init(id: message.id, author: message.author == .person ? .person : .assistant, text: message.text,
                         at: message.at, sources: message.sources))
        LocalMemory.save(memory)
        Task { await exchangeMemory() }
    }

    private func save(_ alarm: SharedDocument.Alarm) {
        memory.setAlarm(alarm)
        LocalMemory.save(memory)
        Task { await exchangeMemory() }
    }

    /// Lo que la persona le ha enseñado, en este dispositivo o en otro.
    var lessons: [Lesson] { SharedDocument.lessons(otherMemories + [memory]) }

    private func save(_ lesson: Lesson) {
        memory.setLesson(lesson)
        LocalMemory.save(memory)
        Task { await exchangeMemory() }
    }

    func forget(_ lesson: Lesson) {
        var lesson = lesson
        lesson.isDeleted = true
        save(lesson)
    }

    /// Empieza a compartir en la carpeta elegida, con lo que ya se ha hablado.
    func share(in folder: URL) async {
        do {
            try await agenda.requestAccess()
            try await SharedFolder.shared.choose(folder)
        } catch {
            sharingProblem = error.localizedDescription
            return
        }
        isSharing = true
        for message in messages where !memory.messages.contains(where: { $0.id == message.id }) && message.device == nil {
            memory.add(.init(id: message.id, author: message.author == .person ? .person : .assistant, text: message.text,
                             at: message.at, sources: message.sources))
        }
        appeared()
    }

    func stopSharing() async {
        isSharing = false
        sharing?.cancel()
        sharingProblem = nil
        otherDevices = []
        otherMemories = []
        await SharedFolder.shared.forget()
    }

    /// Borra la conversación aquí y, al compartir, en los demás.
    func clearConversation() {
        messages = []
        lastSearch = nil
        lastCommand = nil
        memory.clearMessages()
        LocalMemory.save(memory)
        Task { await exchangeMemory() }
    }

    /// Deja lo de este dispositivo en la carpeta y recoge lo de los demás.
    private func exchangeMemory() async {
        guard !isExchanging else {
            hasNews = true
            return
        }
        isExchanging = true
        defer { isExchanging = false }
        repeat {
            hasNews = false
            await exchangeOnce()
        } while hasNews
    }

    private func exchangeOnce() async {
        guard isSharing else { return }
        do {
            if let agenda = await agenda.sharedAgenda() { memory.setAgenda(agenda) }
            memory.setChats(await ChatStore.shared.inbox)
            let others = try await SharedFolder.shared.exchange(memory)
            guard isSharing else { return }
            otherMemories = others
            let plan = ChangePlan(own: memory, others: others)
            if plan.known != memory.changes, try await agenda.apply(plan.apply) {
                memory.setChanges(plan.known)
                if let agenda = await agenda.sharedAgenda() { memory.setAgenda(agenda) }
                _ = try await SharedFolder.shared.exchange(memory)
            }
            if let known = try await agenda.importReminders(own: memory, others: others), known != memory.reminders {
                memory.setReminders(known)
                if let agenda = await agenda.sharedAgenda() { memory.setAgenda(agenda) }
                _ = try await SharedFolder.shared.exchange(memory)
            }
            LocalMemory.save(memory)
            sharingProblem = nil
            otherDevices = others.map(\.device.name).sorted()
            show(SharedDocument.conversation(others + [memory]))
        } catch {
            sharingProblem = error.localizedDescription
        }
    }

    /// Ha llegado un WhatsApp a este dispositivo, quizá con Alfred cerrado.
    func shareChats() async { await exchangeMemory() }

    private func chats() async -> String {
        // Primero se recoge lo último que haya dejado el iPhone.
        await exchangeMemory()
        return await ChatStore.shared.tell(others: isSharing ? otherMemories.compactMap(\.chats) : [])
    }

    private func show(_ conversation: [(message: SharedDocument.Message, device: SharedDocument.Device)]) {
        // Solo se repinta si hay algo nuevo, para no mover el chat mientras se lee.
        guard conversation.map(\.message.id) != messages.map(\.id) else { return }
        let known = Dictionary(messages.map { ($0.id, $0) }) { first, _ in first }
        messages = conversation.map { message, device in
            known[message.id] ?? Message(
                id: message.id, author: message.author == .person ? .person : .assistant, text: message.text, at: message.at,
                sources: (message.sources ?? []).filter { $0.url.scheme == "https" },
                device: device.id == memory.device.id ? nil : device.name)
        }
    }

    /// Si lo último se habló en otro dispositivo hace poco, sigue ese hilo: «¿y mañana?» también se entiende aquí.
    private func continueFromOtherDevice() {
        guard let last = messages.last, last.device != nil, last.at > contextDate, last.at.timeIntervalSinceNow > -30 * 60,
              let index = messages.lastIndex(where: { $0.author == .person }) else { return }
        contextDate = last.at
        let command = CommandParser(now: messages[index].at).parse(messages[index].text)
        lastCommand = command
        if case .question(let question) = command, index + 1 < messages.count {
            lastSearch = Exchange(question: question, answer: messages[index + 1].text)
        }
    }

    // MARK: - Respuestas

    private func reply(to question: String) async -> Reply {
        let builder = ReplyBuilder()
        do {
            if let pending = pendingReminder {
                pendingReminder = nil
                if case .edit(let query, .delete) = CommandParser().parse(question), query.isLast,
                   let text = try await planner.change(query, .delete) { return Reply(text: text) }
                // «¿Qué tengo mañana?» no dice cuándo es el recordatorio, aunque lleve una fecha.
                if !Lessons().changesTopic(question), let when = CommandParser().reminderDate(in: question, day: pending.day) {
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
            if planner.isWaiting, let text = try await planner.answer(question) { return Reply(text: text) }
            // Ha dejado a medias lo anterior: que no se mezcle con lo nuevo.
            if unfinishedRequest != nil, Lessons().changesTopic(question) { unfinishedRequest = nil }
            if let text = await teacher.answer(question) { return Reply(text: text) }
            if unfinishedRequest == nil {
                let before = messages.dropLast().last { $0.author == .person }?.text
                if let before, let meant = Lessons().correction(in: question) {
                    requests = []
                    let next = await reply(to: meant)
                    guard !planner.isWaiting, !teacher.isWaiting, pendingReminder == nil, unfinishedRequest == nil,
                          let offer = teacher.offer(trigger: before, requests: requests) else { return next }
                    return Reply(text: "\(next.text) \(offer)", sources: next.sources, offersSearch: next.offersSearch)
                }
                if let text = await teacher.reply(to: question, before: before) { return Reply(text: text) }
                if let steps = teacher.steps(for: question) { return await run(steps) }
            }
            var question = question
            var command = CommandParser().parse(question, after: lastCommand)
            if let start = unfinishedRequest {
                unfinishedRequest = nil
                if command != .stop, command != .thanks {
                    question = "\(start) \(question)"
                    command = CommandParser().parse(question)
                }
            }
            if case .edit(let query, let change) = command {
                if let text = try await planner.change(query, change) { return Reply(text: text) }
                // «Cambia dólares a euros» no habla de nada apuntado.
                command = .question(question)
            }
            let known = Lessons.facts(for: question, in: lessons)
            if case .question = command, !known.answers.isEmpty { return Reply(text: Lessons.tell(known.answers)) }
            // Las reglas son inmediatas, pero solo valen si no hay duda. Si la hay, decide el modelo por el sentido y lo hablado.
            if !CommandParser().isCertain(command, for: question) {
                switch await Interpreter.meaning(of: question, context: recentMessages, open: openMessages, search: lastSearch, facts: lessons) {
                case .requests(let sentences):
                    let useful = sentences.filter { if case .question = CommandParser().parse($0) { false } else { true } }
                    if useful.count > 1 { return await run(useful.map { .ask($0) }) }
                    if let only = useful.first {
                        let asked = question
                        question = only
                        command = CommandParser().parse(only)
                        // «He dormido fatal» no da por hecha ninguna tarea: si no hay ninguna que se parezca, es charla.
                        if case .edit(let query, .complete) = command, !(await planner.knows(query)),
                           let text = await chat(asked) { return Reply(text: text) }
                    }
                case .advice: return Reply(text: await advice(question))
                case .find(let what): return Reply(text: try await planner.find(what))
                case .fact(let fact): return Reply(text: teacher.learn(fact: fact))
                case .chat:
                    if let text = await chat(question) { return Reply(text: text) }
                case .unable: return Reply(text: "Eso todavía no sé hacerlo. Lo que sí puedo es aprender una frase tuya que junte cosas que ya hago. \(Lessons.howTo)")
                case .question(let whole): command = .question(whole)
                case nil: break
                }
            }
            if case .question = command {
                if !known.related.isEmpty { return Reply(text: Lessons.tellRelated(known.related)) }
                if Lessons.isAboutPerson(question) { return Reply(text: Lessons.unknownFact) }
            }
            return try await carryOut(command, question: question)
        } catch {
            return Reply(text: error.localizedDescription)
        }
    }

    /// Hace una detrás de otra las cosas de una orden aprendida. Si una falla, sigue con las demás.
    private func run(_ steps: [LessonStep]) async -> Reply {
        var replies: [Reply] = []
        for (index, step) in steps.enumerated() {
            guard !Task.isCancelled else { break }
            switch step {
            case .say(let text): replies.append(Reply(text: text.last.map { ".!?".contains($0) } == true ? text : text + "."))
            case .ask(let sentence):
                do {
                    replies.append(try await carryOut(CommandParser().parse(sentence), question: sentence))
                } catch {
                    replies.append(Reply(text: error.localizedDescription))
                }
                // Lo siguiente no puede ser la respuesta a lo que acaba de preguntar.
                if index < steps.count - 1, let text = await chooseTime() { replies.append(Reply(text: text)) }
            // Se aprendió en otra versión que sí sabía hacerlo.
            case .unknown(let text), .forbidden(let text): replies.append(Reply(text: "No sé hacer «\(text)»."))
            }
            if planner.isWaiting || unfinishedRequest != nil { break }
        }
        return Reply(text: replies.map(\.text).joined(separator: " "), sources: replies.flatMap(\.sources), offersSearch: replies.contains(where: \.offersSearch))
    }

    private func carryOut(_ command: Command, question: String) async throws -> Reply {
        let builder = ReplyBuilder()
        let text: String
        lastCommand = command
        requests.append(question)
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
        case .mail(let query): text = await planner.readMail(query)
        case .cannotWrite: text = MailQuery.cannotWrite
        case .chats: text = await chats()
        case .createReminder(let title, let due, let hasTime):
            guard !title.isEmpty else {
                unfinishedRequest = question
                return Reply(text: "¿Qué quieres que te recuerde?")
            }
            let identifier = try await agenda.createReminder(title: title, due: due, hasTime: hasTime)
            planner.last = (.reminder, identifier)
            if !hasTime { pendingReminder = (identifier, title, due) }
            var warning = ""
            if hasTime, let due { warning = await notify(identifier, title: title, at: due) }
            text = builder.created(title: title, due: due, hasTime: hasTime) + warning
        case .createEvent(let title, let start, let hasTime, let minutes):
            text = try await planner.createEvent(title: title, start: start, hasTime: hasTime, minutes: minutes)
        case .createAlarm(let title, let date, let days):
            text = try await planner.createAlarm(title: title, at: date, days: days)
        case .alarms: text = planner.listAlarms()
        case .edit(let query, let change):
            text = try await planner.change(query, change) ?? builder.notFound(query)
        case .time: text = builder.currentTime()
        case .date: text = builder.currentDate()
        case .greeting: text = ReplyBuilder.greeting(for: question)
        case .help: text = ReplyBuilder.help
        case .acknowledgment: text = "Dime, ¿qué más necesitas?"
        case .stop, .thanks:
            isInConversation = false
            text = ReplyBuilder.farewell(for: question)
        case .question(let question):
            let reply = try await OnlineAnswers.answer(question, after: lastSearch, facts: lessons)
            lastSearch = Exchange(question: question, answer: reply.text)
            return reply
        }
        return Reply(text: text)
    }

    /// Los últimos mensajes, solo para el modelo del propio dispositivo.
    private var recentMessages: String {
        messages.dropLast().suffix(6)
            .map { "\($0.author == .person ? "Persona" : "Alfred"): \($0.text.prefix(200))" }
            .joined(separator: "\n")
    }

    /// Lo único que puede salir del dispositivo, si la persona ha encendido la inteligencia de internet: lo que ella ha dicho, salvo lo que enseña,
    /// y lo que se le ha contestado sin mirar su agenda, sus correos ni sus mensajes.
    private var openMessages: String {
        messages.dropLast().suffix(6)
            .filter { $0.author == .person ? Lessons().request(in: $0.text) == nil : openReplies.contains($0.text) }
            .map { "\($0.author == .person ? "Persona" : "Alfred"): \($0.text.prefix(200))" }
            .joined(separator: "\n")
    }

    private func chat(_ text: String) async -> String? {
        guard let reply = await OpenQuestions.chat(text, talk: recentMessages, open: openMessages, facts: lessons) else { return nil }
        if reply.isOpen { openReplies.insert(reply.text) }
        return reply.text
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
                add(Message(author: .assistant, text: text))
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

    /// Lo que hace falta para pensar sobre el día de la persona. No sale del dispositivo.
    private func advice(_ question: String) async -> String {
        let builder = ReplyBuilder()
        if !Interpreter.hasApple {
            // El modelo propio entiende bien, pero al dar consejos se inventa citas: se dice lo que hay ese día, sin interpretarlo.
            // «Tiempo» se quita para que «¿me da tiempo?» no parezca el clima.
            let day = CommandParser().parse("mi agenda resumen \(question.replacingOccurrences(of: "tiempo", with: "", options: .caseInsensitive))")
            if case .summary(let period) = day { return await summary(period, builder: builder) }
            return await summary(.today, builder: builder)
        }
        var data = [builder.currentDate(), builder.currentTime(), await summary(.today, builder: builder)]
        if let events = try? await agenda.events(in: .week) { data.append(builder.events(events, period: .week, importantOnly: false)) }
        if let tasks = try? await agenda.tasks() { data.append(builder.tasks(tasks, period: .week)) }
        if let (forecast, place) = try? await weather.forecast(city: nil) { data.append(builder.weather(forecast, period: .week, place: place)) }
        let known = data.joined(separator: "\n").prefix(5000)
        return await OpenQuestions.advise(question, agenda: String(known), talk: recentMessages, facts: lessons) ?? data[2]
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
