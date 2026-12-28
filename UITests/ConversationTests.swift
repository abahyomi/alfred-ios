import AVFoundation
import XCTest

/// Recorre la app como lo haría una persona.
final class ConversationTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    func testAnswersQuestions() {
        launch(hearing: "")
        capture("1-reposo")
        ask("¿Qué hora es?", expecting: "Son las|Es la")
        ask("Recuérdame llamar a Ana mañana a las cinco", expecting: "Te recordaré «Llamar a Ana» mañana a las 17:00")
        ask("¿Qué tareas tengo mañana?", expecting: "Llamar a Ana a las 17:00")
        ask("Eventos importantes", expecting: "eventos?( importantes?)? para|No tienes eventos|ninguno marcado")
        // Sin clave de Exa responde Wikipedia, a veces resumida por Apple Intelligence.
        ask("¿Quién fue Miguel de Cervantes?", expecting: "[Ee]scritor|[Nn]ovelista|Quijote|[Pp]oeta")
        capture("2-internet")
        ask("¿Quién ganó el Mundial de 2010?", expecting: "España")
        ask("¿Qué tiempo hace en Madrid?", expecting: "Ahora mismo en Madrid hay")
        capture("2-conversacion")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(2)
            capture("2-conversacion-horizontal")
            XCUIDevice.shared.orientation = .portrait
        }
    }

    /// Oye su nombre, responde, sigue escuchando sin que se le llame otra vez y para cuando se le pide.
    func testKeepsConversationOpen() {
        launch(hearing: "buenos días Alfred ¿qué día es hoy?|¿qué hora es?|deja de escuchar")
        waitForFace("En reposo")
        waitForFace("Escuchando")
        capture("3-escuchando")
        waitForFace("Hablando")
        for frame in 1...6 {
            capture("4-hablando-\(frame)")
            usleep(500_000)
        }
        XCTAssertTrue(reply(matching: "Hoy es .*").exists)
        waitForFace("Escuchando")
        XCTAssertTrue(reply(matching: "(Son las|Es la) .*").waitForExistence(timeout: 40))
        XCTAssertTrue(reply(matching: "Vale. Si me necesitas, llámame.").waitForExistence(timeout: 40))
        waitForFace("En reposo")
        XCTAssertEqual(app.staticTexts["estado"].label, "Di «Alfred» o toca el micrófono")
        capture("5-de-vuelta")
    }

    private func reply(matching pattern: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", pattern)).firstMatch
    }

    /// Sin hora, Alfred la pregunta; al llegar, iOS avisa aunque la app esté cerrada.
    func testReminderNotifies() {
        launch(hearing: "")
        ask("Recuérdame beber agua", expecting: "¿Cuándo te aviso\\?")
        ask("en un minuto", expecting: "Te recordaré «Beber agua» hoy")
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let notice = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Beber agua'")).firstMatch
        let arrived = notice.waitForExistence(timeout: 100)
        capture("9-aviso")
        XCTAssertTrue(arrived, "No llega el aviso del recordatorio")
    }

    /// Al elegir una voz se oye una muestra y queda guardada.
    func testChoosesVoice() {
        launch(hearing: "")
        app.buttons["Ajustes"].tap()
        let voice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Voz 2'")).firstMatch
        XCTAssertTrue(voice.waitForExistence(timeout: 10))
        voice.tap()
        XCTAssertTrue(voice.isSelected)
        capture("8-ajustes")
        app.buttons["Listo"].tap()
        waitForFace("En reposo")
        app.buttons["Ajustes"].tap()
        XCTAssertTrue(voice.waitForExistence(timeout: 10))
        XCTAssertTrue(voice.isSelected)
    }

    /// Con el reconocimiento real, que en el simulador no oye nada: la app debe seguir abierta.
    func testMicrophoneKeepsAppAlive() {
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
        sleep(4)
        capture("6-esperando-nombre")
        app.buttons["Hablar"].tap()
        waitForFace("Escuchando")
        sleep(9)
        capture("7-tras-escuchar")
        XCTAssertEqual(app.state, .runningForeground)
        app.buttons["Detener"].tap()
        waitForFace("En reposo")
        ask("¿Qué hora es?", expecting: "Son las|Es la")
    }

    /// Deja constancia de las voces en español que trae el sistema.
    func testListsSpanishVoices() {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("es") }
        let list = XCTAttachment(string: voices
            .map { "\($0.language) \($0.name) sexo:\($0.gender.rawValue) calidad:\($0.quality.rawValue) \($0.identifier)" }
            .joined(separator: "\n"))
        list.name = "voces"
        list.lifetime = .keepAlways
        add(list)
        XCTAssertFalse(voices.isEmpty)
    }

    private func launch(hearing phrase: String) {
        app.launchEnvironment["FRASES_SIMULADAS"] = phrase
        app.launchEnvironment["SIN_MOVIMIENTO"] = "1"
        // Si la voz propia falla, la app se cierra en vez de recurrir a la del sistema.
        app.launchEnvironment["VOZ_ESTRICTA"] = "1"
        app.launch()
    }

    private func waitForFace(_ mode: String) {
        let face = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'cara' AND value == %@", mode)).firstMatch
        let found = face.waitForExistence(timeout: 40)
        if !found { capture("fallo") }
        XCTAssertTrue(found, "La cara no llega a «\(mode)»")
    }

    private func ask(_ question: String, expecting pattern: String) {
        let field = app.textFields["Escribe a Alfred"]
        app.buttons["Escribir"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "El teclado no se abre solo")
        field.typeText(question + "\n")
        let reply = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".*(\(pattern)).*")).firstMatch
        let found = reply.waitForExistence(timeout: 40)
        if !found { capture("fallo") }
        XCTAssertTrue(found, question)
        sleep(1)
        // En el iPad, el campo sigue debajo del chat; en el iPhone queda el texto de estado.
        let limit = field.exists ? field.frame.minY : app.staticTexts["estado"].frame.minY
        let isVisible = reply.frame.maxY <= limit
        if !isVisible { capture("fallo") }
        XCTAssertTrue(isVisible, "La respuesta a «\(question)» queda tapada")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
