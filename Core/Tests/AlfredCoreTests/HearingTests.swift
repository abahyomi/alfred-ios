import XCTest
@testable import AlfredCore

final class HearingTests: XCTestCase {
    func testCorrectsName() {
        let cases: [(String, String?)] = [
            ("Oye al ser, recuérdame pan", "recuérdame pan"), ("Oye Elfred qué hora es", "qué hora es"), ("Hola fred", "Hola"),
            ("Afred", ""), ("A Fred", ""), ("Al ser, qué tareas tengo hoy", "qué tareas tengo hoy"),
            ("puede al ser tarde", nil), ("Alfredo", ""),
        ]
        for (heard, command) in cases { XCTAssertEqual(WakeWord.command(in: Hearing.correct(heard)), command, heard) }
        XCTAssertEqual(Hearing.correct("¿Qué tiempo hacen las palmas?"), "¿Qué tiempo hace en las palmas?")
        XCTAssertEqual(Hearing.correct("Dale gracias"), "vale gracias")
        XCTAssertEqual(Hearing.correct("qué tareas tengo hoy"), "qué tareas tengo hoy")
    }

    func testGateOnlyPassesSpeech() {
        var gate = SoundGate(sampleRate: 1000)
        let silence = [Float](repeating: 0.001, count: 100)
        let speech = [Float](repeating: 0.1, count: 100)
        for _ in 0..<50 { XCTAssertTrue(gate.pass(silence).isEmpty) }
        // Con la primera palabra pasa también lo de justo antes.
        XCTAssertEqual(gate.pass(speech).count, 7)
        XCTAssertEqual(gate.pass(speech).count, 1)
        var passed = 0
        while !gate.pass(silence).isEmpty { passed += 1 }
        XCTAssertEqual(passed, 25)
        XCTAssertTrue(gate.hasJustClosed)
        XCTAssertTrue(gate.pass(silence).isEmpty)
        XCTAssertFalse(gate.hasJustClosed)
    }
}
