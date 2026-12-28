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
    }

    func testMouthShapes() {
        XCTAssertEqual(MouthShape.shapes(for: "mañana"), [.a, .a, .a])
        XCTAssertEqual(MouthShape.shapes(for: "Qué"), [.e])
        XCTAssertEqual(MouthShape.shapes(for: "reunión"), [.e, .u, .i, .o])
        XCTAssertEqual(MouthShape.shapes(for: "17"), [.o, .e, .o, .e])
        XCTAssertEqual(MouthShape.shapes(for: "¡!"), [])
    }
}
