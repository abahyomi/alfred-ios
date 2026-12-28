import XCTest
@testable import AlfredCore

/// Todas las pruebas ocurren el lunes 28 de diciembre de 2026 a las 10:30.
enum Fixture {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Atlantic/Canary")!
        return calendar
    }()

    static func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        // El 32 de diciembre pasa a ser el 1 de enero.
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    static let now = date(28, 10, 30)
}

final class ParserTests: XCTestCase {
    private func parse(_ text: String) -> Command {
        CommandParser(now: Fixture.now, calendar: Fixture.calendar).parse(text)
    }

    func testQuestions() {
        let cases: [(String, Command)] = [
            ("¿Qué tareas tengo para hoy?", .tasks(.today)),
            ("tareas para hoy", .tasks(.today)),
            ("Oye Alfredo, tareas para hoy", .tasks(.today)),
            ("Hola Alfred, ¿qué tengo que hacer mañana?", .tasks(.day(1))),
            ("Recuérdame mis tareas de hoy", .tasks(.today)),
            ("mis pendientes de la semana", .tasks(.week)),
            ("eventos importantes", .events(.week, importantOnly: true)),
            ("¿Tengo eventos importantes hoy?", .events(.today, importantOnly: true)),
            ("¿Qué citas tengo el viernes?", .events(.day(4), importantOnly: false)),
            ("¿Tengo alguna reunión pasado mañana?", .events(.day(2), importantOnly: false)),
            ("¿Qué tengo hoy por la mañana?", .summary(.today)),
            ("Recuérdame qué tengo hoy", .summary(.today)),
            ("Dame un resumen del día", .summary(.today)),
            ("¿Tengo tiempo el jueves?", .summary(.day(3))),
            ("¿Qué hora es?", .time),
            ("¿Qué día es hoy?", .date),
            ("¿Qué puedes hacer?", .help),
            ("Hola", .greeting),
            ("¿Quién pintó Las Meninas?", .question("¿Quién pintó Las Meninas?")),
        ]
        for (text, expected) in cases { XCTAssertEqual(parse(text), expected, text) }
    }

    /// Preguntas sobre el mundo que usan palabras de la agenda, del reloj o del clima.
    func testGeneralQuestions() {
        let questions = [
            "¿Quién inventó el calendario?", "¿Cuántos días tiene un año?", "¿A qué hora es el partido del Madrid hoy?",
            "¿Qué hora es en Tokio?", "¿Cuánto tiempo tarda la luz del Sol en llegar?", "¿Qué es la lluvia ácida?",
            "¿Cómo hacer una tortilla?", "¿Por qué el cielo es azul?", "¿Qué puedo hacer en Madrid?",
            "Hazme un resumen del Quijote", "eventos en Sevilla", "¿Qué hago si tengo fiebre?",
            "¿Cuál es la temperatura del Sol?", "¿Qué día es el Día del Padre?", "Cuéntame un chiste",
            "¿Cuándo es la final de la Champions?",
        ]
        for text in questions { XCTAssertEqual(parse(text), .question(text), text) }
        XCTAssertEqual(parse("Alfred, busca en Google qué tiempo hace en Marte"), .question("qué tiempo hace en Marte"))
        XCTAssertEqual(parse("busca recetas de paella"), .question("recetas de paella"))
    }

    func testEndsConversation() {
        for text in ["Para", "vale, para", "Alfred, para", "deja de escuchar por favor", "Gracias, eso es todo", "Adiós Alfred", "nada más"] {
            XCTAssertEqual(parse(text), .stop, text)
        }
        XCTAssertEqual(parse("Muchas gracias"), .thanks)
        XCTAssertEqual(parse("¿Para qué sirve el sol?"), .question("¿Para qué sirve el sol?"))
        XCTAssertEqual(parse("Alfred"), .greeting)
    }

    func testFollowUps() {
        let parser = CommandParser(now: Fixture.now, calendar: Fixture.calendar)
        let weather = Command.weather(.today, city: "Madrid")
        XCTAssertEqual(parser.parse("¿Y mañana?", after: weather), .weather(.day(1), city: "Madrid"))
        XCTAssertEqual(parser.parse("¿Y en Las Palmas?", after: weather), .weather(.today, city: "Las Palmas"))
        XCTAssertEqual(parser.parse("¿Y para el viernes?", after: .tasks(.today)), .tasks(.day(4)))
        XCTAssertEqual(parser.parse("¿Y quién ganó hoy?", after: weather), .question("¿Y quién ganó hoy?"))
        XCTAssertEqual(parser.parse("¿Y mañana?", after: nil), .question("¿Y mañana?"))
    }

    func testWeather() {
        let cases: [(String, Command)] = [
            ("¿Qué clima hace hoy?", .weather(.today, city: nil)),
            ("el clima", .weather(.today, city: nil)),
            ("¿Va a llover mañana en Las Palmas?", .weather(.day(1), city: "Las Palmas")),
            ("¿Qué tiempo hará en A Coruña el domingo?", .weather(.day(6), city: "A Coruña")),
            ("¿Qué tiempo hará en la semana?", .weather(.week, city: nil)),
            ("¿Cuándo va a llover?", .weather(.today, city: nil)),
            ("¿Cómo está el tiempo hoy?", .weather(.today, city: nil)),
            ("¿Cuántos grados hace?", .weather(.today, city: nil)),
            ("¿Hace frío en El Paso?", .weather(.today, city: "El Paso")),
            ("Temperatura en Málaga por la mañana", .weather(.today, city: "Málaga")),
        ]
        for (text, expected) in cases { XCTAssertEqual(parse(text), expected, text) }
    }

    func testReminderTimeAnswers() {
        let parser = CommandParser(now: Fixture.now, calendar: Fixture.calendar)
        let cases: [(String, Date?, Date, Bool)] = [
            ("A las cinco", nil, Fixture.date(28, 17), true),
            ("a las cinco", Fixture.date(29), Fixture.date(29, 17), true),
            ("Las 9 y media de la noche", nil, Fixture.date(28, 21, 30), true),
            ("8:30", Fixture.date(29), Fixture.date(29, 8, 30), true),
            ("Pues mañana a las 9", nil, Fixture.date(29, 9), true),
            ("en diez minutos", nil, Fixture.date(28, 10, 40), true),
            ("al mediodía", nil, Fixture.date(28, 12), true),
            ("mañana", nil, Fixture.date(29), false),
            ("por la tarde", Fixture.date(29), Fixture.date(29, 17), true),
            ("en un rato", nil, Fixture.date(28, 11), true),
            ("luego", nil, Fixture.date(28, 12, 30), true),
        ]
        for (text, day, date, hasTime) in cases {
            let answer = parser.reminderDate(in: text, day: day)
            XCTAssertEqual(answer?.date, date, text)
            XCTAssertEqual(answer?.hasTime, hasTime, text)
        }
        for text in ["¿Qué tiempo hace mañana?", "No", "Recuérdame llamar a Ana a las 5", "¿Quién pintó Las Meninas?", "para"] {
            XCTAssertNil(parser.reminderDate(in: text, day: Fixture.date(29)), text)
        }
    }

    func testChoosesSensibleTime() {
        func time(_ hour: Int, on day: Date?) -> Date {
            CommandParser(now: Fixture.date(28, hour, 30), calendar: Fixture.calendar).sensibleTime(on: day)
        }
        XCTAssertEqual(time(10, on: nil), Fixture.date(28, 17))
        XCTAssertEqual(time(16, on: nil), Fixture.date(28, 21))
        XCTAssertEqual(time(22, on: Fixture.date(28)), Fixture.date(29, 9))
        XCTAssertEqual(time(22, on: Fixture.date(30)), Fixture.date(30, 9))
        XCTAssertEqual(CommandParser.refusal(in: "Me da igual"), .anyTime)
        XCTAssertEqual(CommandParser.refusal(in: "No hace falta"), .noNotice)
        XCTAssertNil(CommandParser.refusal(in: "a las 5"))
    }

    func testReminders() {
        let cases: [(String, String, Date?, Bool)] = [
            ("Recuérdame comprar pan", "Comprar pan", nil, false),
            ("Recuérdame llamar a Ana mañana a las cinco", "Llamar a Ana", Fixture.date(29, 17), true),
            ("Recuérdame mañana a las 9 que tengo cita", "Tengo cita", Fixture.date(29, 9), true),
            ("Recuérdame ir al médico el lunes a las 8:30", "Ir al médico", Fixture.date(35, 8, 30), true),
            ("Recuérdame correr mañana por la mañana a las 7 de la mañana", "Correr", Fixture.date(29, 7), true),
            ("Añade una tarea pagar la luz para pasado mañana", "Pagar la luz", Fixture.date(30), false),
            ("Recuérdame sacar la basura a las 9", "Sacar la basura", Fixture.date(28, 21), true),
            ("Recuérdame estirar a las 10 y cuarto", "Estirar", Fixture.date(28, 22, 15), true),
            ("Recuérdame desayunar a las 9 de la mañana", "Desayunar", Fixture.date(29, 9), true),
            ("Recuérdame cenar a las nueve menos cuarto de la noche", "Cenar", Fixture.date(28, 20, 45), true),
            ("Apunta comer a la una y media", "Comer", Fixture.date(28, 13, 30), true),
            ("Recuérdame apagar el horno en 10 minutos", "Apagar el horno", Fixture.date(28, 10, 40), true),
            ("Recuérdame salir dentro de una hora", "Salir", Fixture.date(28, 11, 30), true),
            ("Recuérdame la reunión a las 17:15", "La reunión", Fixture.date(28, 17, 15), true),
            ("Recuérdame regar las plantas mañana por la mañana", "Regar las plantas", Fixture.date(29, 9), true),
            ("Recuérdame esta tarde llamar a Ana", "Llamar a Ana", Fixture.date(28, 17), true),
            ("Recuérdame sacar la basura por la noche", "Sacar la basura", Fixture.date(28, 21), true),
            ("Recuérdame esta tarde a las 6 ir al gimnasio", "Ir al gimnasio", Fixture.date(28, 18), true),
            ("Recuérdame esta mañana comprar pan", "Comprar pan", Fixture.date(28, 11), true),
            ("Recuérdame comer al mediodía", "Comer", Fixture.date(28, 12), true),
            ("Recuérdame en un rato mirar el horno", "Mirar el horno", Fixture.date(28, 11), true),
            ("Recuérdame beber agua en un ratito", "Beber agua", Fixture.date(28, 10, 40), true),
            ("Recuérdame llamar a Ana más tarde", "Llamar a Ana", Fixture.date(28, 12, 30), true),
            ("Recuérdame", "", nil, false),
        ]
        for (text, title, due, hasTime) in cases {
            XCTAssertEqual(parse(text), .createReminder(title: title, due: due, hasTime: hasTime), text)
        }
    }
}
