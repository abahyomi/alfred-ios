import XCTest
@testable import AlfredCore

final class ReplyTests: XCTestCase {
    private let reply = ReplyBuilder(now: Fixture.now, calendar: Fixture.calendar)

    func testTasks() {
        let tasks = [
            TaskItem(title: "Informe", due: Fixture.date(28, 17), hasTime: true),
            TaskItem(title: "Pan", due: Fixture.date(28), hasTime: false),
            TaskItem(title: "Luz", due: Fixture.date(26), hasTime: false),
            TaskItem(title: "Leer", due: nil, hasTime: false),
            TaskItem(title: "Dentista", due: Fixture.date(29, 9), hasTime: true),
        ]
        XCTAssertEqual(reply.tasks(tasks, period: .today),
                       "Tienes 2 tareas para hoy: Pan e Informe a las 17:00."
                           + " Además, una atrasada: Luz. Y una tarea sin fecha.")
        XCTAssertEqual(reply.tasks(tasks, period: .day(1)), "Tienes una tarea para mañana: Dentista a las 9:00.")
        XCTAssertEqual(reply.tasks([], period: .today), "No tienes tareas para hoy.")
    }

    func testEvents() {
        let events = [
            EventItem(title: "Cena", start: Fixture.date(29, 21), isAllDay: false, isImportant: false),
            EventItem(title: "Boda", start: Fixture.date(32), isAllDay: true, isImportant: true),
        ]
        XCTAssertEqual(reply.events(events, period: .week, importantOnly: true),
                       "Tienes un evento importante para los próximos siete días: Boda el viernes.")
        XCTAssertEqual(reply.events([events[0]], period: .day(1), importantOnly: true),
                       "No veo ninguno marcado como importante, pero tienes un evento para mañana: Cena a las 21:00.")
        XCTAssertEqual(reply.events([], period: .today, importantOnly: false), "No tienes eventos para hoy.")
    }

    func testWeather() throws {
        let json = """
            {"current":{"time":"2026-12-28T10:30","temperature_2m":18.6,"weather_code":2},
             "daily":{"time":["2026-12-28","2026-12-29"],"weather_code":[2,61],
             "temperature_2m_max":[21.2,19.0],"temperature_2m_min":[15.4,1.2],
             "precipitation_probability_max":[5,70]}}
            """
        let forecast = try JSONDecoder().decode(Forecast.self, from: Data(json.utf8))
        XCTAssertEqual(reply.weather(forecast, period: .today, place: "Telde"),
                       "Ahora mismo en Telde hay 19 grados y algunas nubes. Hoy, máxima de 21 grados y mínima de 15 grados.")
        XCTAssertEqual(reply.weather(forecast, period: .day(1), place: nil),
                       "Para mañana se espera lluvia, máxima de 19 grados y mínima de 1 grado, con un 70 % de probabilidad de lluvia.")
        XCTAssertEqual(reply.weather(forecast, period: .day(5), place: nil),
                       "Solo tengo la previsión de los próximos siete días.")
    }

    func testCitySearchWithoutResults() throws {
        XCTAssertNil(try JSONDecoder().decode(CitySearch.self, from: Data(#"{"generationtime_ms":0.5}"#.utf8)).results)
    }

    func testConfirmationsAndClock() {
        XCTAssertEqual(reply.created(title: "Llamar a Ana", due: Fixture.date(29, 13), hasTime: true),
                       "Hecho. Te recordaré «Llamar a Ana» mañana a las 13:00.")
        XCTAssertEqual(reply.created(title: "Pan", due: nil, hasTime: false), "He apuntado «Pan». ¿Cuándo te aviso?")
        XCTAssertEqual(reply.created(title: "Pan", due: Fixture.date(29), hasTime: false),
                       "He apuntado «Pan» para mañana. ¿A qué hora te aviso?")
        XCTAssertEqual(reply.currentTime(), "Son las 10:30.")
        XCTAssertEqual(reply.currentDate(), "Hoy es lunes, 28 de diciembre de 2026.")
    }
}
