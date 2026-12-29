import AlfredCore
import Foundation

/// Aprende lo que la persona le enseña, lo encuentra cuando hace falta y lo olvida si se lo pide. Equivale a Windows/teacher.js.
@MainActor
final class Teacher {
    /// Lo que Alfred ha preguntado.
    private enum Question {
        case forget([Lesson])
        /// Falta decir qué hay que hacer.
        case action(trigger: String)
        /// Si recuerda lo que la persona quería decir.
        case remember(trigger: String, action: String)
    }

    /// Lo aprendido en todos los dispositivos.
    private let lessons: () -> [Lesson]
    private let save: (Lesson) -> Void
    private var asked: (question: Question, at: Date)?
    /// Lo último que ha aprendido, para «olvida eso».
    private var last: String?

    init(lessons: @escaping () -> [Lesson], save: @escaping (Lesson) -> Void) {
        self.lessons = lessons
        self.save = save
    }

    private var question: Question? {
        guard let asked, asked.at.timeIntervalSinceNow > -120 else { return nil }
        return asked.question
    }

    /// Ha preguntado algo: hasta un «vale» es una respuesta.
    var isWaiting: Bool { question != nil }

    private func ask(_ text: String, _ question: Question) -> String {
        asked = (question, Date())
        return text
    }

    /// La respuesta a lo que Alfred acaba de preguntar. Devuelve nil si se ha cambiado de tema.
    func answer(_ text: String) async -> String? {
        guard let question else { return nil }
        asked = nil
        switch question {
        case .forget(let items):
            guard let answer = CommandParser.answer(in: text) else { return nil }
            guard answer else { return "Vale, no olvido nada." }
            for var item in items {
                item.isDeleted = true
                save(item)
            }
            return "Olvidado."
        case .remember(let trigger, let action):
            guard let answer = CommandParser.answer(in: text) else { return nil }
            return answer ? await learn(trigger: trigger, action: action) : "Vale, solo por esta vez."
        case .action(let trigger):
            if CommandParser.answer(in: text) == false || CommandParser().parse(text) == .stop { return "Vale, lo dejo como está." }
            // «Que me digas la hora» se entiende igual que dicho de una vez.
            guard case .order(_, let action)? = Lessons().request(in: "cuando diga \(trigger), \(text)"), !action.isEmpty else { return nil }
            return await learn(trigger: trigger, action: action)
        }
    }

    /// `before` es lo que la persona dijo justo antes, para «cuando diga eso». Devuelve nil si la frase no habla de aprender.
    func reply(to text: String, before: String?) async -> String? {
        guard let request = Lessons().request(in: text) else { return nil }
        switch request {
        case .fact(let fact, _): return learn(fact: fact)
        case .order(let trigger, let action):
            let isThat = ["eso", "esto"].contains(trigger.lowercased())
            guard let trigger = isThat ? before : trigger else { return "No sé a qué frase te refieres. \(Lessons.howTo)" }
            guard Lessons().canBeTrigger(trigger) else { return "«\(trigger)» no me sirve como orden, porque ya la uso para entenderte. Elige otra frase." }
            guard !action.isEmpty else { return ask("¿Qué hago cuando digas «\(trigger)»?", .action(trigger: trigger)) }
            return await learn(trigger: trigger, action: action)
        case .list: return Lessons.list(lessons())
        case .howTo: return "Sí, puedo aprender. \(Lessons.howTo)"
        case .forgetAll:
            let all = lessons()
            return all.isEmpty ? Lessons.list([]) : ask(Lessons.confirmForget(all), .forget(all))
        case .forget(let what):
            let found = what.isEmpty ? lessons().filter { $0.id == last } : Lessons.matches(what, in: lessons())
            guard !found.isEmpty else { return what.isEmpty ? "Dime qué quieres que olvide." : "No he aprendido nada sobre eso." }
            return ask(Lessons.confirmForget(found), .forget(found))
        }
    }

    /// Tras corregirle, pregunta si lo recuerda. Devuelve nil si no es algo que se pueda aprender.
    func offer(trigger: String, requests: [String]) -> String? {
        guard !requests.isEmpty, Lessons().canBeTrigger(trigger), Lessons().correction(in: trigger) == nil,
              requests.allSatisfy({ if case .question = CommandParser().parse($0) { false } else { true } }) else { return nil }
        let action = requests.joined(separator: ", ")
        guard Lessons.problem(with: Lessons().steps(of: action)) == nil else { return nil }
        return ask("¿Quieres que lo recuerde para cuando digas «\(trigger)»?", .remember(trigger: trigger, action: action))
    }

    func learn(fact: String) -> String {
        let old = Lessons.replaced(by: fact, in: lessons())
        var lesson = old ?? Lesson(kind: .fact, text: "")
        lesson.text = Lessons.capital(fact)
        return remember(lesson, instead: old)
    }

    private func learn(trigger: String, action: String) async -> String {
        var action = action
        let steps = Lessons().steps(of: action)
        if let problem = Lessons.problem(with: steps) {
            // El modelo del dispositivo puede reconocer algo que Alfred sí sabe hacer, dicho de otra manera.
            guard !steps.contains(where: { if case .forbidden = $0 { true } else { false } }),
                  case .requests(let requests)? = await Interpreter.meaning(of: action, context: "", facts: lessons()),
                  Lessons.problem(with: requests.flatMap { Lessons().steps(of: $0) }) == nil else { return problem }
            action = requests.joined(separator: ", ")
        }
        let old = lessons().first { $0.kind == .order && Lessons.order(for: trigger, in: [$0]) != nil }
        var lesson = old ?? Lesson(kind: .order, text: "")
        lesson.trigger = trigger
        lesson.text = action
        return remember(lesson, instead: old)
    }

    private func remember(_ lesson: Lesson, instead old: Lesson?) -> String {
        save(lesson)
        last = lesson.id
        return Lessons.learned(lesson, instead: old)
    }

    /// Los pasos de una orden aprendida, si es lo que se ha dicho.
    func steps(for text: String) -> [LessonStep]? {
        Lessons.order(for: text, in: lessons()).map { Lessons().steps(of: $0.text) }
    }

    /// Si la frase es para Alfred sin ninguna duda.
    func expects(_ text: String) -> Bool {
        if isWaiting || Lessons.order(for: text, in: lessons()) != nil { return true }
        if case .fact(_, isSure: false)? = Lessons().request(in: text) { return false }
        return Lessons().request(in: text) != nil || !Lessons.facts(for: text, in: lessons()).answers.isEmpty
    }
}
