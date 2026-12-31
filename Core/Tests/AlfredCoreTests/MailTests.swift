import XCTest
@testable import AlfredCore

/// Un servidor que contesta a cada orden según cómo empieza, en trozos pequeños para probar los cortes.
private actor FakeServer: MailTransport {
    private var output = Data("* OK Gimap ready\r\n".utf8)
    private(set) var commands: [String] = []
    private let isAccepted: Bool

    init(isAccepted: Bool = true) { self.isAccepted = isAccepted }

    func send(_ data: Data) {
        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        let tag = line.prefix { $0 != " " }
        let command = String(line.dropFirst(tag.count + 1))
        commands.append(command)
        var text = ""
        if command.hasPrefix("LOGIN"), !isAccepted {
            output += Data("\(tag) NO [AUTHENTICATIONFAILED] Invalid credentials\r\n".utf8)
            return
        }
        if command.hasSuffix("is:important\"") { text = "* SEARCH 7\r\n" }
        else if command.hasPrefix("UID SEARCH") { text = "* SEARCH 5 7 9\r\n" }
        else if command.hasPrefix("UID FETCH") {
            let headers = [
                (7, "Subject: =?UTF-8?Q?Reuni=C3?=\r\n =?UTF-8?Q?=B3n_del_viernes?=\r\nFrom: =?iso-8859-1?B?QW5hIFDpcmV6?= <ana@ejemplo.com>\r\n\r\n"),
                (9, "From: \"Tienda, S.L.\" <hola@tienda.es>\r\nSubject: Oferta\r\n a9 OK {3}\r\n\r\n"),
                (5, "From: <solo@ejemplo.com>\r\n\r\n"),
            ].filter { command.contains("\($0.0)") }
            for (id, header) in headers {
                text += "* 1 FETCH (UID \(id) BODY[HEADER.FIELDS (FROM SUBJECT)] {\(header.utf8.count)}\r\n\(header))\r\n"
            }
        }
        output += Data("\(text)\(tag) OK done\r\n".utf8)
    }

    func receive() -> Data? {
        guard !output.isEmpty else { return nil }
        let part = output.prefix(11)
        output = Data(output.dropFirst(11))
        return Data(part)
    }
}

final class MailTests: XCTestCase {
    private func read(_ query: MailQuery, from server: FakeServer) async throws -> MailSummary {
        var session = MailSession(server)
        return try await session.read(address: "yo@gmail.com", password: "abcd efgh", query: query, now: Fixture.now, calendar: Fixture.calendar)
    }

    func testReadsImportantMail() async throws {
        let server = FakeServer()
        let query = MailQuery(importantOnly: true, isToday: false)
        let summary = try await read(query, from: server)
        XCTAssertEqual(summary, MailSummary(address: "yo@gmail.com", total: 3, important: 1,
                                            items: [MailItem(sender: "Ana Pérez", subject: "Reunión del viernes")]))
        XCTAssertEqual(query.reply([summary]), "Tienes un correo importante. Ana Pérez, «Reunión del viernes».")
        let commands = await server.commands
        XCTAssertEqual(commands.first, "LOGIN \"yo@gmail.com\" \"abcdefgh\"")
        XCTAssertTrue(commands.contains("EXAMINE INBOX"))
    }

    func testReadsEverythingNewestFirst() async throws {
        let query = MailQuery(importantOnly: false, isToday: true)
        let summary = try await read(query, from: FakeServer())
        XCTAssertEqual(summary.items.map(\.sender), ["Tienda, S.L.", "Ana Pérez", "solo@ejemplo.com"])
        XCTAssertEqual(summary.items.map(\.subject), ["Oferta a9 OK {3}", "Reunión del viernes", "sin asunto"])
        XCTAssertEqual(query.search(now: Fixture.now, calendar: Fixture.calendar), "in:inbox after:1798416000")
        let empty = MailSummary(address: "otra@gmail.com", total: 0, important: 0, items: [])
        XCTAssertTrue(query.reply([summary, empty]).hasPrefix("En yo, tienes 3 correos de hoy, uno importante. Tienda"))
        XCTAssertTrue(query.reply([summary, empty]).hasSuffix("En otra, hoy no te ha llegado ningún correo."))
    }

    func testRejectedPassword() async {
        do {
            _ = try await read(MailQuery(importantOnly: false, isToday: false), from: FakeServer(isAccepted: false))
            XCTFail("Tenía que fallar")
        } catch { XCTAssertEqual(error as? MailError, .rejected) }
    }

    func testQuoting() { XCTAssertEqual(MailText.quoted("a\"b\\c\r\nd"), #""a\"b\\cd""#) }

    func testPhrases() {
        func parse(_ text: String) -> Command { CommandParser(now: Fixture.now, calendar: Fixture.calendar).parse(text) }
        let cases: [(String, Command)] = [
            ("¿Tengo correos importantes?", .mail(.init(importantOnly: true, isToday: false))),
            ("Alfred, léeme los correos de hoy", .mail(.init(importantOnly: false, isToday: true))),
            ("¿Cuántos correos tengo?", .mail(.init(importantOnly: false, isToday: false))),
            ("mis emails", .mail(.init(importantOnly: false, isToday: false))),
            ("¿Hay correos nuevos?", .mail(.init(importantOnly: false, isToday: false))),
            ("¿Tengo mensajes de WhatsApp?", .chats), ("léeme los mensajes", .chats), ("¿Quién me ha escrito?", .chats),
        ]
        for (text, command) in cases { XCTAssertEqual(parse(text), command, text) }
        for text in ["¿Qué es un correo electrónico?", "¿A qué hora abre Correos?", "¿Quién inventó WhatsApp?"] {
            XCTAssertEqual(parse(text), .question(text), text)
        }
        for text in ["manda un correo a Ana", "mándale un mensaje a Ana", "borra el correo de Ana"] {
            XCTAssertEqual(parse(text), .cannotWrite, text)
        }
        XCTAssertNotEqual(parse("borra el recordatorio de mandar un correo a Ana"), .cannotWrite)
        guard case .createReminder = parse("recuérdame mandar un correo a Ana mañana") else { return XCTFail("Es un recordatorio") }
    }

    func testChats() {
        var inbox = ChatInbox()
        XCTAssertTrue(inbox.tell(now: Fixture.now).hasPrefix("Aún no"))
        inbox.receive(sender: "Ana", group: nil, text: "Hola", at: Fixture.date(28, 9))
        inbox.receive(sender: "Luis", group: "Familia", text: "¿Cenamos?\n", at: Fixture.date(28, 10))
        inbox.receive(sender: "Ana", group: "", text: "¿Vienes?", at: Fixture.date(28, 10))
        inbox.receive(sender: "Ana", group: nil, text: " ", at: Fixture.date(28, 10))
        XCTAssertEqual(inbox.tell(now: Fixture.now),
                       "Tienes 3 mensajes nuevos de WhatsApp. De Ana: «Hola», «¿Vienes?». De Luis en Familia: «¿Cenamos?».")
        XCTAssertEqual(inbox.tell(now: Fixture.now), "No tienes mensajes nuevos de WhatsApp. El último fue de Ana: «¿Vienes?».")
        inbox.receive(sender: "Ana", group: nil, text: "Uno", at: Fixture.date(28, 11))
        inbox.receive(sender: "Ana", group: nil, text: "Dos", at: Fixture.date(28, 11))
        // El iPad lo lee de la memoria compartida, y el iPhone ya no lo repite.
        var document = SharedDocument(device: .init(id: "a", name: "el iPhone", kind: "iphone"))
        document.setChats(inbox)
        let shared = SharedDocument(data: document.data)!.chats!
        XCTAssertEqual(shared, inbox)
        var iPad = ChatInbox()
        XCTAssertEqual(iPad.tell(others: [shared], now: Fixture.date(28, 12)), "Tienes 2 mensajes nuevos de WhatsApp. De Ana: «Uno», «Dos».")
        XCTAssertTrue(inbox.tell(others: [iPad], now: Fixture.date(28, 12)).hasPrefix("No tienes"))
        inbox = ChatInbox()
        inbox.receive(sender: "Ana", group: nil, text: "Viejo", at: Fixture.date(24))
        XCTAssertEqual(inbox.tell(now: Fixture.date(32)), "No tienes mensajes nuevos de WhatsApp.")
    }
}
