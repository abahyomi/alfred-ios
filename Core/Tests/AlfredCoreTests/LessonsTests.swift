import XCTest
@testable import AlfredCore

/// Las frases están en Windows/test/lessons.json, que comprueban las dos versiones.
final class LessonsTests: XCTestCase {
    private let lessons = Lessons(parser: CommandParser(now: Fixture.now, calendar: Fixture.calendar))
    private let json: [String: Any] = {
        let file = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../Windows/test/lessons.json").standardized
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }()

    private func pairs(_ key: String) -> [(String, Any)] { (json[key] as! [[Any]]).map { ($0[0] as! String, $0[1]) } }

    func testUnderstandsTeaching() {
        for (text, value) in pairs("requests") {
            let value = value as! [String: Any]
            func string(_ key: String) -> String { value[key] as! String }
            let expected: LessonRequest = switch string("type") {
            case "fact": .fact(string("text"), isSure: value["isSure"] as! Bool)
            case "order": .order(trigger: string("trigger"), action: string("action"))
            case "list": .list
            case "forget": .forget(string("text"))
            case "forgetAll": .forgetAll
            default: .howTo
            }
            XCTAssertEqual(lessons.request(in: text), expected, text)
        }
        for text in json["others"] as! [String] { XCTAssertNil(lessons.request(in: text), text) }
    }

    func testSplitsOrders() {
        for (text, value) in pairs("steps") {
            let expected = (value as! [[String]]).map { step -> LessonStep in
                switch step[0] {
                case "say": .say(step[1])
                case "ask": .ask(step[1])
                case "unknown": .unknown(step[1])
                default: .forbidden(step[1])
                }
            }
            XCTAssertEqual(lessons.steps(of: text), expected, text)
        }
        for (text, value) in pairs("corrections") { XCTAssertEqual(lessons.correction(in: text), value as? String, text) }
        for text in json["badTriggers"] as! [String] { XCTAssertFalse(lessons.canBeTrigger(text), text) }
        for text in json["goodTriggers"] as! [String] { XCTAssertTrue(lessons.canBeTrigger(text), text) }
        for text in json["topics"] as! [String] { XCTAssertTrue(lessons.changesTopic(text), text) }
        for text in json["answers"] as! [String] { XCTAssertFalse(lessons.changesTopic(text), text) }
    }

    func testRemembers() {
        let known = (json["facts"] as! [String]).map { Lesson(kind: .fact, text: $0) }
            + (json["orders"] as! [String]).map { Lesson(kind: .order, trigger: $0, text: "dime el tiempo") }
        for (text, value) in pairs("recall") {
            XCTAssertEqual(Set(Lessons.facts(for: text, in: known).answers.map(\.text)), Set(value as! [String]), text)
        }
        for (text, value) in pairs("related") { XCTAssertEqual(Lessons.facts(for: text, in: known).related.map(\.text), value as! [String], text) }
        for text in json["aboutPerson"] as! [String] { XCTAssertTrue(Lessons.isAboutPerson(text), text) }
        for text in json["notAboutPerson"] as! [String] { XCTAssertFalse(Lessons.isAboutPerson(text), text) }
        for (text, value) in pairs("said") { XCTAssertEqual(Lessons.order(for: text, in: known)?.trigger, value as? String, text) }
        for (text, value) in pairs("mirrors") { XCTAssertEqual(Lessons.describe(Lesson(kind: .fact, text: text)), value as! String) }
        XCTAssertEqual(Lessons.replaced(by: "Mi madre se llama Eva", in: known)?.text, "Mi madre se llama Ana")
        XCTAssertEqual(Lessons.replaced(by: "Me llamo Luis", in: known)?.text, "Me llamo Aimar")
        XCTAssertNil(Lessons.replaced(by: "Mi padre se llama Luis", in: known))
        XCTAssertNil(Lessons.replaced(by: "Me gusta leer", in: known))
        XCTAssertEqual(Lessons.matches("mi madre", in: known).map(\.text), ["Mi madre se llama Ana"])
        XCTAssertEqual(Lessons.matches("modo trabajo", in: known).map(\.trigger), ["modo trabajo"])
        XCTAssertEqual(Lessons.matches("el coche", in: known), [])
    }

    /// Las frases con las que el modelo del iPad pide las cosas tienen que entenderse.
    func testPlansAreUnderstood() {
        let parser = CommandParser(now: Fixture.now, calendar: Fixture.calendar)
        func command(_ kind: PlannedAction.Kind, _ what: String = "", when: String = "", city: String = "") -> Command {
            parser.parse(PlannedAction(kind: kind, what: what, when: when, city: city).sentence)
        }
        XCTAssertEqual(command(.reminder, "llamar a Ana", when: "mañana a las cinco"), .createReminder(title: "Llamar a Ana", due: Fixture.date(29, 17), hasTime: true))
        XCTAssertEqual(command(.newEvent, "dentista", when: "mañana a las 10"), .createEvent(title: "Cita dentista", start: Fixture.date(29, 10), hasTime: true, minutes: nil))
        XCTAssertEqual(command(.alarm, when: "a las 7 de la mañana"), .createAlarm(title: "", at: Fixture.date(29, 7), days: []))
        XCTAssertEqual(command(.alarms), .alarms)
        XCTAssertEqual(command(.tasks, when: "mañana"), .tasks(.day(1)))
        XCTAssertEqual(command(.events, when: "el viernes"), .events(.day(4), importantOnly: false))
        XCTAssertEqual(command(.agenda), .summary(.today))
        XCTAssertEqual(command(.weather, when: "mañana", city: "Telde"), .weather(.day(1), city: "Telde"))
        XCTAssertEqual(command(.chats), .chats)
        XCTAssertEqual(command(.time), .time)
        XCTAssertEqual(command(.date), .date)
        if case .mail = command(.mail) {} else { XCTFail("correo") }
        guard case .edit(let gone, .delete) = command(.delete, "dentista") else { return XCTFail("borrar") }
        XCTAssertEqual(gone.text, "dentista")
        guard case .edit(let moved, .move("a las seis")) = command(.change, "médico", when: "a las seis") else { return XCTFail("cambiar") }
        XCTAssertEqual(moved.text, "médico")
        guard case .edit(_, .move("mañana a las seis")) = command(.change, "médico", when: "mañana a las seis") else { return XCTFail("cambiar de día") }
        guard case .edit(let done, .complete) = command(.complete, "comprar pan") else { return XCTFail("hecho") }
        XCTAssertEqual(done.text, "comprar pan")
        // Lo que se guarda en una orden se vuelve a separar igual.
        let plan = [PlannedAction(kind: .weather, city: "Telde"), PlannedAction(kind: .events), PlannedAction(kind: .mail)]
        XCTAssertEqual(lessons.steps(of: plan.map(\.sentence).joined(separator: ", ")), plan.map { .ask($0.sentence) })
    }

    func testKnowsWhenInDoubt() {
        let parser = CommandParser(now: Fixture.now, calendar: Fixture.calendar)
        for text in ["¿Qué tareas tengo hoy?", "Eventos importantes", "¿Qué tiempo hace en Santa Cruz mañana?", "Resumen del día", "¿Qué hora es?", "Recuérdame comprar pan a las seis",
                     "¿Quién pintó Las Meninas?", "Borra la cita del dentista", "Pon una alarma a las siete", "¿Qué tengo el viernes?"] {
            XCTAssertTrue(parser.isCertain(parser.parse(text), for: text), text)
        }
        for text in ["Tengo médico mañana a las once", "¿Qué compromisos tengo hoy?", "¿Con quién he quedado hoy?", "Tengo que estar en pie a las siete", "¿Cómo pinta mi semana?",
                     "al final no voy al dentista", "¿Cuándo tengo el médico?"] {
            XCTAssertFalse(parser.isCertain(parser.parse(text), for: text), text)
        }
    }

    func testShares() throws {
        var (phone, pad) = (SharedDocument(device: .init(id: "a", name: "el iPhone", kind: "iphone")), SharedDocument(device: .init(id: "b", name: "el iPad", kind: "ipad")))
        var lesson = Lesson(id: "1", kind: .fact, text: "Vivo en Telde")
        phone.setLesson(lesson, now: Fixture.now)
        XCTAssertEqual(SharedDocument.lessons([phone, pad]).map(\.text), ["Vivo en Telde"])
        // Con el reloj del iPad atrasado también se olvida.
        lesson = SharedDocument.lessons([phone, pad])[0]
        lesson.isDeleted = true
        pad.setLesson(lesson, now: Fixture.now.addingTimeInterval(-60))
        XCTAssertEqual(SharedDocument.lessons([phone, pad]), [])
        XCTAssertEqual(SharedDocument(data: pad.data), pad)
        // El documento de una versión antigua no trae este campo.
        let old = #"{"format":1,"device":{"id":"a","name":"x","kind":"ipad"},"updatedAt":"2026-12-28T10:30:00Z","messages":[],"reminders":[]}"#
        XCTAssertEqual(try XCTUnwrap(SharedDocument(data: Data(old.utf8))).lessons, [])
    }
}
