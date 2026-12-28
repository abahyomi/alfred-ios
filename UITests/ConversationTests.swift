import XCTest

/// Recorre la app como lo haría una persona, escribiendo en lugar de hablar.
final class ConversationTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launch()
    }

    func testAnswersQuestions() {
        capture("1-inicio")
        ask("¿Qué hora es?", expecting: "Son las|Es la")
        ask("Recuérdame llamar a Ana mañana a las cinco", expecting: "Te recordaré «Llamar a Ana» mañana a las 17:00")
        ask("¿Qué tareas tengo mañana?", expecting: "Llamar a Ana a las 17:00")
        ask("Eventos importantes", expecting: "eventos? para|No tienes eventos|ninguno marcado")
        ask("¿Qué tiempo hace en Madrid?", expecting: "Ahora mismo en Madrid hay")
        capture("2-conversacion")
    }

    /// El simulador puede no tener micrófono: basta con que la app responda y siga abierta.
    func testMicrophoneKeepsAppAlive() {
        app.buttons["Hablar"].tap()
        sleep(9)
        capture("3-microfono")
        XCTAssertEqual(app.state, .runningForeground)
        ask("¿Qué hora es?", expecting: "Son las|Es la")
    }

    private func ask(_ question: String, expecting pattern: String) {
        let field = app.textFields["O escribe aquí"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(question + "\n")
        let reply = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".*(\(pattern)).*")).firstMatch
        let found = reply.waitForExistence(timeout: 20)
        if !found { capture("fallo") }
        XCTAssertTrue(found, question)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
