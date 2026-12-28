#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import AlfredCore

final class AnswerTests: XCTestCase {
    func testSpelling() {
        let cases = [
            ("Dentista a las 17:30.", "Dentista a las cinco y media de la tarde."),
            ("Comer a las 13:00.", "Comer a la una de la tarde."),
            ("Son las 8:45.", "Son las nueve menos cuarto de la mañana."),
            ("Hoy es lunes, 28 de diciembre de 2026.", "Hoy es lunes, veintiocho de diciembre de dos mil veintiséis."),
            ("Hay 21 grados y 21 tareas.", "Hay veintiún grados y veintiuna tareas."),
            ("Un 70 % de lluvia.", "Un setenta por ciento de lluvia."),
            ("Mide 3,5 km y costó 1.250 €.", "Mide tres coma cinco kilómetros y costó mil doscientos cincuenta euros."),
            ("Hace -3 grados.", "Hace menos tres grados."),
            ("Te recordaré «Llamar a Ana» hoy.", "Te recordaré Llamar a Ana hoy."),
        ]
        for (text, expected) in cases { XCTAssertEqual(SpokenText.spell(text), expected) }
    }

    func testSentences() {
        XCTAssertEqual(SpokenText.sentences(in: "Hecho. Te recordaré pan. ¿Algo más para hoy?"),
                       ["Hecho. Te recordaré pan.", "¿Algo más para hoy?"])
        XCTAssertEqual(SpokenText.sentences(in: " ... "), [])
    }

    func testMouthFollowsSound() {
        let clip = SpeechClip(text: "la luz", samples: Array(repeating: 0.5, count: 1000) + Array(repeating: 0, count: 1000),
                              sampleRate: 1000)
        XCTAssertEqual(clip.mouth(at: 0.1), .a)
        XCTAssertEqual(clip.mouth(at: 1.5), .closed)
        XCTAssertEqual(clip.mouth(at: 9), .closed)
        XCTAssertEqual(clip.wav.count, 44 + 4000)
        XCTAssertEqual(SpeechClip(text: "", samples: [], sampleRate: 44100).mouth(at: 0), .closed)
    }

    func testExaAnswer() throws {
        let json = """
            {"requestId":"x","answer":"Ganó **España** ([fifa.com](https://www.fifa.com/a)). Fue en 2010 [1].",
             "citations":[{"title":"A","url":"https://www.fifa.com/a"},{"url":"https://www.fifa.com/b"},{"url":"https://es.wikipedia.org/x"}]}
            """
        let answer = try JSONDecoder().decode(ExaAnswer.self, from: Data(json.utf8))
        XCTAssertEqual(answer.spoken, "Ganó España. Fue en 2010.")
        XCTAssertEqual(answer.sources.map(\.title), ["fifa.com", "es.wikipedia.org"])
        let request = try ExaAnswer.request(question: "¿Quién ganó?", key: "k", now: Fixture.now)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertTrue(String(decoding: request.httpBody!, as: UTF8.self).contains("2026-12-28"))
    }

    func testWikipedia() throws {
        XCTAssertEqual(WikipediaSearch.topic(of: "¿Quién fue Miguel de Cervantes?"), "Miguel de Cervantes")
        let json = """
            {"query":{"pages":[{"title":"Miguel de Cervantes","fullurl":"https://es.wikipedia.org/wiki/Miguel_de_Cervantes",
             "extract":"Miguel de Cervantes Saavedra (Alcalá de Henares, 1547) fue un novelista."}]}}
            """
        let result = try JSONDecoder().decode(WikipediaSearch.self, from: Data(json.utf8)).result
        XCTAssertEqual(result?.text, "Miguel de Cervantes Saavedra fue un novelista.")
        let first = "Cervantes " + String(repeating: "fue un gran autor ", count: 12) + "español."
        XCTAssertEqual(WikipediaSearch.opening(of: "\(first) \(first)"), first)
        XCTAssertEqual(WikipediaSearch.opening(of: "Es una isla. Está en España."), "Es una isla. Está en España.")
        XCTAssertNil(try JSONDecoder().decode(WikipediaSearch.self, from: Data(#"{"batchcomplete":true}"#.utf8)).result)
    }
}
