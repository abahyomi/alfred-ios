import XCTest
@testable import AlfredCore

final class SharedMemoryTests: XCTestCase {
    private typealias Reminder = SharedDocument.Reminder
    private let pc = SharedDocument.Device(id: "pc", name: "portátil", kind: "windows")
    private let phone = SharedDocument.Device(id: "phone", name: "el iPhone", kind: "iphone")
    private let pad = SharedDocument.Device(id: "pad", name: "el iPad", kind: "ipad")

    private func reminder(_ hour: Int, isDone: Bool = false, changed: Int) -> Reminder {
        Reminder(id: "r", title: "Pan", due: Fixture.date(28, hour), hasTime: true, isDone: isDone, changedAt: Fixture.date(28, changed))
    }

    private func document(_ device: SharedDocument.Device, _ reminders: [Reminder] = []) -> SharedDocument {
        var document = SharedDocument(device: device)
        document.setReminders(reminders, now: Fixture.now)
        return document
    }

    /// Un documento tal como lo escribe Windows/core/memory.js.
    func testReadsWindowsDocument() throws {
        let json = """
            {"format":1,"device":{"id":"pc","name":"portátil","kind":"windows"},"updatedAt":"2026-12-28T10:30:00Z","clearedAt":null,
             "messages":[{"id":"1","author":"person","text":"hola","at":"2026-12-28T10:30:00Z","sources":[]}],
             "reminders":[{"id":"r","title":"Pan","due":"2026-12-28T17:00:00Z","hasTime":true,"isDone":false,"changedAt":"2026-12-28T10:30:00Z"},
                          {"id":"s","title":"Luz","due":null,"hasTime":false,"isDone":false,"changedAt":"2026-12-28T10:30:00Z"}],
             "agenda":null}
            """
        let document = try XCTUnwrap(SharedDocument(data: Data(json.utf8)))
        XCTAssertEqual(document.messages.map(\.text), ["hola"])
        XCTAssertEqual(document.reminders.map(\.due), [Fixture.date(28, 17), nil])
        XCTAssertEqual(SharedDocument(data: document.data), document)
        XCTAssertNil(SharedDocument(data: Data(json.prefix(200).utf8)))
        XCTAssertNil(SharedDocument(data: Data(json.replacingOccurrences(of: "\"format\":1", with: "\"format\":2").utf8)))
    }

    func testConversation() {
        var (one, two) = (document(pc), document(phone))
        func message(_ id: String, _ author: SharedDocument.Message.Author, _ minute: Int) -> SharedDocument.Message {
            .init(id: id, author: author, text: id, at: Fixture.date(28, 10, minute), sources: [])
        }
        one.add(message("respuesta", .assistant, 5))
        one.add(message("pregunta", .person, 5))
        two.add(message("antes", .person, 1))
        let all = SharedDocument.conversation([one, two])
        XCTAssertEqual(all.map(\.message.id), ["antes", "pregunta", "respuesta"])
        XCTAssertEqual(all.map(\.device.id), ["phone", "pc", "pc"])
        two.clearMessages(now: Fixture.date(28, 10, 3))
        XCTAssertEqual(SharedDocument.conversation([one, two]).map(\.message.id), ["pregunta", "respuesta"])
    }

    func testCreatesReminderOnlyOnce() {
        let asked = document(pc, [reminder(17, changed: 9)])
        let plan = ReminderPlan(own: document(phone), others: [asked], local: [:], now: Fixture.now)
        XCTAssertEqual(plan.create, asked.reminders)
        // El iPad ve que el iPhone ya lo tiene y espera a iCloud.
        let iphone = document(phone, plan.known)
        XCTAssertEqual(ReminderPlan(own: document(pad), others: [asked, iphone], local: [:], now: Fixture.now), .init(own: document(pad), others: [], local: [:]))
        // Cuando llega, lo apunta sin tocarlo.
        let arrived = ReminderPlan(own: document(pad), others: [asked, iphone], local: ["r": reminder(17, changed: 10)], now: Fixture.now)
        XCTAssertEqual([arrived.create, arrived.update, arrived.known], [[], [], asked.reminders])
        // Lo que venció hace días no se crea.
        let old = ReminderPlan(own: document(phone), others: [asked], local: [:], now: Fixture.date(30))
        XCTAssertEqual(old.create, [])
    }

    func testFollowsChangesBothWays() {
        let iphone = document(phone, [reminder(17, changed: 9)])
        // El ordenador cambia la hora.
        let moved = document(pc, [reminder(18, changed: 10)])
        XCTAssertEqual(ReminderPlan(own: iphone, others: [moved], local: ["r": reminder(17, changed: 9)], now: Fixture.now).update, moved.reminders)
        // Se completa en la app Recordatorios.
        let asked = document(pc, [reminder(17, changed: 9)])
        let done = ReminderPlan(own: iphone, others: [asked], local: ["r": reminder(17, isDone: true, changed: 9)], now: Fixture.now)
        XCTAssertEqual(done.known.map(\.isDone), [true])
        XCTAssertEqual(done.known.map(\.changedAt), [Fixture.now])
        XCTAssertEqual(done.update, [])
        // Se borra.
        let deleted = ReminderPlan(own: iphone, others: [asked], local: [:], now: Fixture.now)
        XCTAssertEqual(deleted.known.map(\.isDone), [true])
        XCTAssertEqual(deleted.create, [])
        // Y no vuelve a aparecer.
        let later = ReminderPlan(own: document(phone, deleted.known), others: [asked], local: [:], now: Fixture.now)
        XCTAssertEqual(later.create, [])
        XCTAssertEqual(later.known, deleted.known)
    }

    func testAgendaIsNotRewrittenWithoutChanges() {
        var document = SharedDocument(device: phone)
        func agenda(_ minute: Int, _ tasks: [String]) -> SharedDocument.Agenda {
            .init(readAt: Fixture.date(28, 10, minute), events: [], tasks: tasks.map { .init(id: $0, title: $0, due: nil, hasTime: false) })
        }
        document.setAgenda(agenda(0, ["a"]))
        document.setAgenda(agenda(5, ["a"]))
        XCTAssertEqual(document.agenda?.readAt, Fixture.date(28, 10, 0))
        document.setAgenda(agenda(6, ["a", "b"]))
        XCTAssertEqual(document.agenda?.readAt, Fixture.date(28, 10, 6))
        document.setAgenda(agenda(20, ["a", "b"]))
        XCTAssertEqual(document.agenda?.readAt, Fixture.date(28, 10, 20))
    }
}
