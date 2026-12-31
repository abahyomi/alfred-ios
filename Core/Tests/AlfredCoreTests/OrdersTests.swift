import XCTest
@testable import AlfredCore

final class OrdersTests: XCTestCase {
    private let parser = CommandParser(now: Fixture.now, calendar: Fixture.calendar)
    private let reply = ReplyBuilder(now: Fixture.now, calendar: Fixture.calendar)
    private let dentist = Item(id: "1", kind: .event, title: "Dentista", date: Fixture.date(29, 9), hasTime: true)
    private let meeting = Item(id: "2", kind: .event, title: "Reunión con Ana", date: Fixture.date(29, 17), hasTime: true)
    private let team = Item(id: "3", kind: .event, title: "Reunión de equipo", date: Fixture.date(31, 10), hasTime: true)
    private let light = Item(id: "4", kind: .reminder, title: "Pagar la luz", date: nil, hasTime: false)
    private let work = Item(id: "5", kind: .alarm, title: "", date: Fixture.date(29, 6, 30), hasTime: true, days: [1, 2, 3, 4, 5])

    /// Las mismas frases que prueba Windows.
    func testSharedPhrases() throws {
        let file = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../Windows/test/phrases.json").standardized
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let orders = try XCTUnwrap(json["orders"] as? [[Any]])
        XCTAssertGreaterThan(orders.count, 50)
        for order in orders {
            let text = try XCTUnwrap(order[0] as? String)
            XCTAssertEqual(parser.parse(text), try command(XCTUnwrap(order[1] as? [String: Any])), text)
        }
    }

    private func command(_ json: [String: Any]) throws -> Command {
        func text(_ key: String) -> String { json[key] as? String ?? "" }
        func date(_ key: String) -> Date? { (json[key] as? [Int]).map { Fixture.date($0[0], $0[1], $0[2]) } }
        func flag(_ key: String) -> Bool { json[key] as? Bool ?? false }
        func number(_ key: String) -> Int? { json[key] as? Int }
        switch text("type") {
        case "createEvent": return .createEvent(title: text("title"), start: date("start"), hasTime: flag("hasTime"), minutes: number("minutes"))
        case "createAlarm": return .createAlarm(title: text("title"), at: date("at"), days: json["days"] as? [Int] ?? [])
        case "createReminder": return .createReminder(title: text("title"), due: date("due"), hasTime: flag("hasTime"))
        case "alarms": return .alarms
        case "summary": return .summary(.day(number("period") ?? 0))
        case "question": return .question(text("text"))
        case "stop": return .stop
        case "change":
            let kind: Item.Kind? = ["task": .reminder, "event": .event, "alarm": .alarm][text("kind")]
            let query = ItemQuery(kind: kind, text: text("title"), day: number("day"), minute: number("minute"),
                                  isLast: flag("isPronoun"), isAll: flag("isAll"), isSure: flag("isSure"))
            switch text("action") {
            case "delete": return .edit(query, .delete)
            case "complete": return .edit(query, .complete)
            default:
                if let shift = number("shift") { return .edit(query, .shift(shift)) }
                if json["when"] != nil { return .edit(query, .move(text("when"))) }
                return .edit(query, json["newTitle"] != nil ? .rename(text("newTitle")) : .ask)
            }
        default: throw NSError(domain: text("type"), code: 0)
        }
    }

    func testChoosesSeveral() {
        let all = [dentist, meeting, team]
        XCTAssertEqual(parser.selection(in: "todos", among: all), all)
        XCTAssertEqual(parser.selection(in: "bórralos todos, por favor", among: all), all)
        XCTAssertEqual(parser.selection(in: "todos menos el dentista", among: all), [meeting, team])
        XCTAssertEqual(parser.selection(in: "los dos", among: [dentist, team]), [dentist, team])
        XCTAssertNil(parser.selection(in: "el dentista", among: all))
        XCTAssertEqual(parser.choice(in: "borra el segundo", among: all), meeting)
        XCTAssertEqual(parser.parse("bórralos", after: .tasks(.today)), .edit(ItemQuery(kind: .reminder, isLast: true, isAll: true, isSure: true), .delete))
        XCTAssertEqual(MailPlace.choice(in: "la segunda", among: ["a@gmail.com", "b@gmail.com"]), "b@gmail.com")
        XCTAssertEqual(MailPlace.choice(in: "la de oficina", among: ["casa@gmail.com", "oficina.ana@gmail.com"]), "oficina.ana@gmail.com")
        XCTAssertEqual(parser.parse("mira mi correo del trabajo"), .mail(MailQuery(importantOnly: false, isToday: false, place: .work)))
    }

    func testFindsWhatIsMeant() {
        let all = [dentist, meeting, team, light, work]
        func found(_ text: String) -> [String] {
            guard case .edit(let query, _) = parser.parse(text) else { return ["?"] }
            return parser.matches(query, in: all).map(\.id)
        }
        XCTAssertEqual(found("Borra el dentista"), ["1"])
        XCTAssertEqual(found("Cancela la reunión"), ["2", "3"])
        XCTAssertEqual(found("Cancela la reunión del jueves"), ["3"])
        XCTAssertEqual(found("Borra la alarma de las 6 y media"), ["5"])
        XCTAssertEqual(found("Borra la paella"), [])
        XCTAssertEqual(parser.choice(in: "La segunda", among: [meeting, team]), team)
        XCTAssertEqual(parser.choice(in: "la de mañana", among: [meeting, team]), meeting)
        XCTAssertEqual(parser.choice(in: "la de equipo", among: [meeting, team]), team)
        XCTAssertNil(parser.choice(in: "¿qué hora es?", among: [meeting, team]))
    }

    func testNewDates() {
        func moved(_ item: Item, _ text: String) -> Date? { parser.newDate(for: .move(text), of: item)?.date }
        XCTAssertEqual(moved(meeting, "a las 6"), Fixture.date(29, 18))
        XCTAssertEqual(moved(meeting, "el viernes"), Fixture.date(32, 17))
        XCTAssertEqual(moved(dentist, "a las 8"), Fixture.date(29, 8))
        XCTAssertEqual(moved(work, "a las 7 menos cuarto"), Fixture.date(29, 6, 45))
        XCTAssertEqual(moved(light, "mañana"), Fixture.date(29))
        XCTAssertNil(moved(light, "patata"))
        XCTAssertEqual(parser.newDate(for: .shift(-30), of: team)?.date, Fixture.date(31, 9, 30))
        XCTAssertEqual(parser.newDate(for: .shift(60), of: light)?.date, Fixture.date(28, 11, 30))
        XCTAssertEqual(parser.alarmTime(in: "a las 7"), Fixture.date(28, 19))
        XCTAssertEqual(parser.alarmTime(in: "7:30", repeats: true), Fixture.date(29, 7, 30))
        XCTAssertNil(parser.alarmTime(in: "¿qué hora es?"))
        XCTAssertEqual(parser.noticeDate(in: "mañana a las 9"), Fixture.date(29, 9))
        XCTAssertEqual(parser.noticeDate(in: "media hora"), Fixture.date(28, 11))
        XCTAssertEqual(parser.noticeDate(in: "mañana"), Fixture.date(29, 9))
        XCTAssertNil(parser.noticeDate(in: "patata"))
    }

    func testAnswers() {
        for text in ["Sí", "Sí, claro", "Vale, bórralo", "de acuerdo"] { XCTAssertEqual(CommandParser.answer(in: text), true, text) }
        for text in ["No", "No, déjalo", "mejor no", "cancela"] { XCTAssertEqual(CommandParser.answer(in: text), false, text) }
        for text in ["¿Qué hora es?", "de", "", "sí pero a las cinco"] { XCTAssertNil(CommandParser.answer(in: text), text) }
    }

    func testReplies() {
        XCTAssertEqual(reply.confirmDelete([dentist]), "¿Borro el evento «Dentista», mañana a las 9:00?")
        XCTAssertEqual(reply.confirmDelete([work]), "¿Borro la alarma de lunes a viernes a las 6:30?")
        XCTAssertEqual(reply.confirmDelete([dentist, meeting]), "¿Borro 2 eventos? «Dentista» y «Reunión con Ana».")
        XCTAssertEqual(reply.whichOne([meeting, team]), "He encontrado varios: «Reunión con Ana», mañana a las 17:00; «Reunión de equipo», el jueves a las 10:00. ¿Cuál?")
        XCTAssertEqual(reply.deleted([dentist]), "Hecho. He borrado el evento «Dentista».")
        XCTAssertEqual(reply.changed(meeting), "Hecho. El evento «Reunión con Ana» queda para mañana a las 17:00.")
        XCTAssertEqual(reply.changed(work), "Hecho. La alarma queda puesta de lunes a viernes a las 6:30.")
        XCTAssertEqual(reply.completed(light), "Hecho. Doy por hecho «Pagar la luz».")
        XCTAssertEqual(reply.notFound(ItemQuery(text: "paella")), "No encuentro nada que se parezca a «paella».")
        XCTAssertEqual(reply.alarms([work]), "Tienes una alarma: de lunes a viernes a las 6:30.")
        XCTAssertEqual(reply.createdAlarm(title: "Sacar la pizza", at: Fixture.date(28, 10, 40), days: []), "Hecho. Alarma «Sacar la pizza» puesta para hoy a las 10:40.")
        XCTAssertEqual(reply.createdEvent(title: "Cita", start: Fixture.date(30, 10), isAllDay: false, end: Fixture.date(30, 11)),
                       "Hecho. He apuntado «Cita» en tu calendario para pasado mañana a las 10:00, hasta las 11:00.")
        XCTAssertEqual(reply.createdEvent(title: "Viaje", start: Fixture.date(36), isAllDay: true, end: nil),
                       "Hecho. He apuntado «Viaje» en tu calendario para el martes 5 de enero, todo el día.")
    }

    // MARK: - Memoria compartida

    /// Un documento tal como lo escribe Windows/core/memory.js.
    private func pc(_ changes: String) throws -> SharedDocument {
        try XCTUnwrap(SharedDocument(data: Data("""
            {"format":1,"device":{"id":"pc","name":"portátil","kind":"windows"},"updatedAt":"2026-12-28T10:30:00Z","clearedAt":null,"messages":[],"reminders":[],
             "changes":[\(changes)],
             "alarms":[{"id":"a","title":"","at":"2026-12-29T07:00:00Z","days":[1,2],"device":"pc","isOn":true,"changedAt":"2026-12-28T10:30:00Z"}],"agenda":null}
            """.utf8)))
    }

    func testAppliesEachChangeOnce() throws {
        let event = #"{"id":"e","kind":"event","title":"Cena","start":"2026-12-29T21:00:00Z","end":"2026-12-29T22:00:00Z","isAllDay":false,"isDeleted":false,"changedAt":"2026-12-28T10:30:00Z"}"#
        let task = #"{"id":"t","kind":"task","title":"Pan","due":null,"hasTime":false,"isDone":true,"isDeleted":false,"changedAt":"2026-12-28T10:30:00Z"}"#
        let pc = try pc("\(event),\(task)")
        var phone = SharedDocument(device: .init(id: "phone", name: "el iPhone", kind: "iphone"))
        let plan = ChangePlan(own: phone, others: [pc])
        XCTAssertEqual(plan.apply.map(\.id), ["e", "t"])
        phone.setChanges(plan.known, now: Fixture.now)
        XCTAssertEqual(ChangePlan(own: phone, others: [pc]).apply, [])
        let pad = SharedDocument(device: .init(id: "pad", name: "el iPad", kind: "ipad"))
        XCTAssertEqual(ChangePlan(own: pad, others: [pc, phone]).apply, [])
        XCTAssertEqual(ChangePlan(own: pad, others: [pc, phone]).known.count, 2)
    }

    func testOldDocumentsAndDeletedReminders() throws {
        let old = try XCTUnwrap(SharedDocument(data: Data(#"{"format":1,"device":{"id":"p","name":"p","kind":"iphone"},"updatedAt":"2026-12-28T10:30:00Z","messages":[],"reminders":[]}"#.utf8)))
        XCTAssertEqual(old.changes, [])
        var pc = SharedDocument(device: .init(id: "pc", name: "pc", kind: "windows"))
        let here = SharedDocument.Reminder(id: "r", title: "Pan", due: nil, hasTime: false, isDone: true, changedAt: Fixture.date(28, 9))
        var gone = here
        gone.isDeleted = true
        gone.changedAt = Fixture.date(28, 10)
        pc.setReminders([gone], now: Fixture.now)
        XCTAssertEqual(ReminderPlan(own: old, others: [pc], local: ["r": here], now: Fixture.now).update.map(\.id), ["r"])
    }

    func testAlarmsKeepTheLastChange() throws {
        let pc = try pc("")
        let alarm = try XCTUnwrap(pc.alarms?.first)
        XCTAssertEqual(alarm.next(after: Fixture.now, calendar: Fixture.calendar), Fixture.date(29, 7))
        XCTAssertEqual(alarm.next(after: Fixture.date(29, 8), calendar: Fixture.calendar), Fixture.date(35, 7))
        var phone = SharedDocument(device: .init(id: "phone", name: "el iPhone", kind: "iphone"))
        var off = alarm
        off.isOn = false
        phone.setAlarm(off, now: Fixture.date(28, 11))
        XCTAssertEqual(SharedDocument.alarms([pc, phone]).map(\.isOn), [false])
    }
}
