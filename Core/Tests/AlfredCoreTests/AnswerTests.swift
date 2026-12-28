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

    func testFollowUpQuestions() throws {
        let previous = Exchange(question: "¿Quién es Rafa Nadal?", answer: "Un tenista español.")
        func body(_ question: String) throws -> String {
            String(decoding: try ExaAnswer.request(question: question, key: "k", after: previous).httpBody!, as: UTF8.self)
        }
        XCTAssertTrue(try body("¿Y cuántos años tiene?").contains("Antes he preguntado «¿Quién es Rafa Nadal?»"))
        XCTAssertTrue(try body("¿Quién pintó Las Meninas?").contains("\"query\":\"¿Quién pintó Las Meninas?\""))
        let url = WikipediaSearch.url(for: "¿Y cuántos años tiene?", after: previous).absoluteString
        XCTAssertTrue(url.contains("gsrsearch=Rafa%20Nadal%20a%C3%B1os"), url)
    }

    func testWikipedia() throws {
        XCTAssertEqual(WikipediaSearch.topic(of: "¿Quién fue Miguel de Cervantes?"), "Miguel Cervantes")
        let json = """
            {"query":{"pages":[
             {"index":2,"title":"España en el Mundial","fullurl":"https://es.wikipedia.org/wiki/B",
              "extract":"La selección de España ganó la Copa Mundial de Fútbol de 2010 (en Sudáfrica). Fue su primer título."},
             {"index":1,"title":"Mundial de 2010","fullurl":"https://es.wikipedia.org/wiki/A",
              "extract":"La Copa Mundial de 2010 [1] fue la decimonovena edición. Se jugó en Sudáfrica."}]}}
            """
        let search = try JSONDecoder().decode(WikipediaSearch.self, from: Data(json.utf8))
        let winner = search.match(for: "¿Quién ganó el Mundial de 2010?")
        XCTAssertEqual(winner?.text, "La selección de España ganó la Copa Mundial de Fútbol de 2010.")
        XCTAssertEqual(winner?.source.title, "Wikipedia: España en el Mundial")
        XCTAssertEqual(winner?.isAnswer, true)
        XCTAssertEqual(search.match(for: "¿Qué es el Mundial de 2010?")?.text,
                       "La Copa Mundial de 2010 fue la decimonovena edición. Se jugó en Sudáfrica.")
        XCTAssertEqual(search.match(for: "¿Cuánto cuesta una entrada del Mundial?")?.isAnswer, false)
        XCTAssertTrue(search.context.hasPrefix("Mundial de 2010: "))
        let first = "Cervantes " + String(repeating: "fue un gran autor ", count: 12) + "español."
        XCTAssertEqual(WikipediaSearch.opening(of: "\(first) \(first)"), first)
        XCTAssertEqual(WikipediaSearch.opening(of: "Es una isla. Está en España."), "Es una isla. Está en España.")
        XCTAssertNil(try JSONDecoder().decode(WikipediaSearch.self, from: Data(#"{"batchcomplete":true}"#.utf8)).match(for: "hola"))
    }
}
