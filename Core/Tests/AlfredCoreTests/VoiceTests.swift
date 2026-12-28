import XCTest
@testable import AlfredCore

final class VoiceTests: XCTestCase {
    func testWakeWord() {
        XCTAssertEqual(WakeWord.command(in: "Alfred, ¿qué hora es?"), "qué hora es")
        XCTAssertEqual(WakeWord.command(in: "estaba hablando y oye Alfredo qué tiempo hace"), "qué tiempo hace")
        XCTAssertEqual(WakeWord.command(in: "al Fred eventos de hoy"), "eventos de hoy")
        XCTAssertEqual(WakeWord.command(in: "Alfred recuérdame llamar a Alfredo"), "recuérdame llamar a Alfredo")
        XCTAssertEqual(WakeWord.command(in: "Alfred"), "")
        XCTAssertNil(WakeWord.command(in: "qué hora es"))
        XCTAssertNil(WakeWord.command(in: ""))
        XCTAssertEqual(WakeWord.command(in: "Hola Alfred"), "Hola")
        XCTAssertEqual(WakeWord.command(in: "¿Cómo estás, Alfred?"), "Cómo estás")
        XCTAssertEqual(WakeWord.command(in: "pues eso, buenos días Alfred"), "buenos días")
        XCTAssertEqual(WakeWord.command(in: "Buenas tardes"), "Buenas tardes")
        XCTAssertEqual(WakeWord.command(in: "buenas noches, ¿qué tengo mañana?"), "buenas noches qué tengo mañana")
        XCTAssertEqual(WakeWord.command(in: "buenos días Alfred qué día es hoy"), "qué día es hoy")
        XCTAssertNil(WakeWord.command(in: "hola, ¿cómo estás?"))
        XCTAssertNil(WakeWord.command(in: "hace buenos"))
    }

    func testMouthShapes() {
        XCTAssertEqual(MouthShape.shapes(for: "mañana"), [.a, .a, .a])
        XCTAssertEqual(MouthShape.shapes(for: "Qué"), [.e])
        XCTAssertEqual(MouthShape.shapes(for: "reunión"), [.e, .u, .i, .o])
        XCTAssertEqual(MouthShape.shapes(for: "17"), [.o, .e, .o, .e])
        XCTAssertEqual(MouthShape.shapes(for: "¡!"), [])
    }
}
