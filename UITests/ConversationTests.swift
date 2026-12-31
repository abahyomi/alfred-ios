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
        ask("Recuérdame llamar a Ana mañana a las cinco",
            expecting: "Te recordaré «Llamar a Ana» mañana a las 17:00", meanwhile: allowNotifications)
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
        launch(hearing: "pues eso es todo y muy buenas tardes ¿qué día es hoy?|¿qué hora es?|chao")
        waitForFace("En reposo")
        waitForFace("Escuchando")
        capture("3-escuchando")
        waitForFace("Hablando")
        for frame in 1...6 {
            capture("4-hablando-\(frame)")
            usleep(500_000)
        }
        XCTAssertTrue(reply(matching: "Hoy es .*").waitForExistence(timeout: 40))
        waitForFace("Escuchando")
        XCTAssertTrue(reply(matching: "(Son las|Es la) .*").waitForExistence(timeout: 40))
        XCTAssertTrue(reply(matching: "¡Hasta luego! Si me necesitas, llámame.").waitForExistence(timeout: 40))
        waitForFace("En reposo")
        XCTAssertEqual(app.staticTexts["estado"].label, "Di «Alfred» o toca el micrófono")
        capture("5-de-vuelta")
    }

    private func reply(matching pattern: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", pattern)).firstMatch
    }

    /// Pregunta lo que falta en los recordatorios y, a su hora, el aviso llega con la app cerrada.
    func testRemindersNotify() {
        launch(hearing: "")
        ask("En un minuto recuérdame ir a la cocina para ver cómo está el pollo",
            expecting: "Te recordaré «Ir a la cocina", meanwhile: allowNotifications)
        app.terminate()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let notice = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Ir a la cocina'")).firstMatch
        let arrived = notice.waitForExistence(timeout: 90)
        capture("9-aviso")
        XCTAssertTrue(arrived, "No llega el aviso del recordatorio")

        launch(hearing: "")
        ask("Oye, ¿me puedes recordar beber agua?", expecting: "¿Cuándo te aviso\\?")
        ask("en un rato", expecting: "Te recordaré «Beber agua» (hoy|mañana)")
        ask("recuérdame", expecting: "¿Qué quieres que te recuerde\\?")
        ask("llamar a Luis mañana por la tarde", expecting: "Te recordaré «Llamar a Luis» mañana a las 17:00")
        ask("¿Cómo estás, Alfred?", expecting: "Estoy muy bien")
        ask("vale, gracias", expecting: "De nada")
        app.terminate()
        springboard.activate()
        sleep(2)
        capture("9-icono")
    }

    /// Crea, cambia y borra eventos y recordatorios, y siempre pregunta antes de borrar.
    func testChangesAgenda() {
        launch(hearing: "")
        ask("Ponme una cita con el dentista mañana a las 10", expecting: "He apuntado «Cita con el dentista» en tu calendario para mañana a las 10:00")
        ask("Pasa la cita con el dentista a las 11", expecting: "El evento «Cita con el dentista» queda para mañana a las 11:00")
        ask("¿Qué eventos tengo mañana?", expecting: "Cita con el dentista a las 11:00")
        ask("bórralo", expecting: "¿Borro el evento «Cita con el dentista»")
        ask("no", expecting: "no borro nada")
        ask("Cancela la cita con el dentista", expecting: "¿Borro el evento «Cita con el dentista», mañana a las 11:00")
        ask("sí", expecting: "He borrado el evento «Cita con el dentista»")
        ask("Recuérdame regar las plantas mañana a las 9", expecting: "Te recordaré «Regar las plantas» mañana a las 9:00", meanwhile: allowNotifications)
        ask("Cambia el recordatorio de regar las plantas a las 12", expecting: "El recordatorio «Regar las plantas» queda para mañana a las 12:00")
        capture("12-cambios")
        ask("Borra el recordatorio de regar las plantas", expecting: "¿Borro el recordatorio «Regar las plantas»")
        ask("sí", expecting: "He borrado el recordatorio «Regar las plantas»")
    }

    /// Aprende datos y órdenes, los usa después de cerrar la app, los enseña en los ajustes y los olvida.
    func testLearns() {
        launch(hearing: "")
        ask("Aprende que mi madre se llama Ana", expecting: "Aprendido: tu madre se llama Ana")
        ask("¿Cómo se llama mi perro?", expecting: "Eso no me lo has enseñado todavía")
        ask("Cuando diga modo trabajo, dime la hora y mis tareas de hoy", expecting: "Cuando digas «modo trabajo», haré esto")
        ask("Cuando diga modo luz, enciende la luz del salón", expecting: "No sé hacer «enciende la luz del salón»|haré esto")
        capture("15-aprende")
        app.terminate()
        launch(hearing: "")
        ask("¿Cómo se llama mi madre?", expecting: "Tu madre se llama Ana")
        ask("Modo trabajo", expecting: "(Son las|Es la) .*(tarea|pendiente)")
        ask("¿Qué has aprendido?", expecting: "He aprendido esto: .*tu madre se llama Ana")
        capture("15-aprendido")
        app.buttons["Ajustes"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Lo que he aprendido'")).firstMatch
        find(row)
        row.tap()
        XCTAssertTrue(app.staticTexts["Mi madre se llama Ana"].waitForExistence(timeout: 5))
        capture("15-ajustes")
        app.navigationBars["Lo que he aprendido"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Listo"].waitForExistence(timeout: 5))
        app.buttons["Listo"].tap()
        ask("Cántame los minutos del reloj", expecting: ".+")
        ask("No, me refiero a la hora", expecting: "(Son las|Es la) .*¿Quieres que lo recuerde para cuando digas «Cántame los minutos del reloj»")
        ask("sí", expecting: "Aprendido. Cuando digas «Cántame los minutos del reloj»")
        ask("Olvida lo de mi madre", expecting: "¿Olvido que tu madre se llama Ana")
        ask("sí", expecting: "Olvidado")
    }

    /// Lo que pasó de verdad: preguntar algo, enseñarle una orden y borrar todo, sin que una cosa se mezcle con la otra.
    func testChangesTopic() {
        launch(hearing: "")
        ask("¿Puedes aprender cosas nuevas?", expecting: "Sí, puedo aprender")
        ask("Recuérdame", expecting: "¿Qué quieres que te recuerde")
        ask("Cuando te diga si hay trabajo, ve a mi correo del trabajo y mira si hay nuevos mensajes", expecting: "Cuando digas «hay trabajo», haré esto")
        ask("¿Hay trabajo?", expecting: "Aún no tengo ninguna cuenta de correo")
        ask("Recuérdame comprar pan mañana a las cinco", expecting: "Te recordaré «Comprar pan»", meanwhile: allowNotifications)
        ask("Recuérdame llamar a Ana mañana a las seis", expecting: "Te recordaré «Llamar a Ana»")
        ask("Elimina los recordatorios", expecting: "¿Borro \\d+ recordatorios")
        ask("todos", expecting: "He borrado \\d+ recordatorios")
        capture("17-cambia-de-tema")
    }

    /// Con una clave inventada, Cloudflare la rechaza y Alfred lo explica sin guardarla.
    func testRejectsWrongCloudKey() {
        launch(hearing: "")
        app.buttons["Ajustes"].tap()
        let account = app.textFields["Account ID"]
        find(account)
        account.tap()
        account.typeText(String(repeating: "0", count: 32))
        app.secureTextFields["API Token"].tap()
        app.secureTextFields["API Token"].typeText("clave-de-mentira-1234567890\n")
        let answer = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No se ha encendido. Cloudflare no'")).firstMatch
        let found = answer.waitForExistence(timeout: 30)
        capture("18-inteligencia-de-internet")
        XCTAssertTrue(found)
    }

    /// El simulador no siempre pregunta por el permiso de las alarmas: basta con que se ponga o lo explique.
    func testSetsAlarm() {
        launch(hearing: "")
        ask("Pon una alarma en 2 minutos", expecting: "Alarma puesta para|No tengo permiso para poner alarmas", meanwhile: allowNotifications)
        capture("13-alarma")
        guard reply(matching: ".*Alarma puesta.*").exists else { return }
        app.terminate()
        sleep(125)
        capture("13-alarma-sonando")
        launch(hearing: "")
        ask("¿Qué alarmas tengo?", expecting: "No tienes ninguna alarma puesta")
    }

    /// Pospone un recordatorio desde el propio aviso.
    func testAnswersFromNotice() {
        launch(hearing: "")
        ask("En un minuto recuérdame sacar la pizza", expecting: "Te recordaré «Sacar la pizza»", meanwhile: allowNotifications)
        app.terminate()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let notice = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Sacar la pizza'")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 90))
        let later = springboard.buttons["En 1 hora"]
        let banner = springboard.descendants(matching: .any)["NotificationShortLookView"].firstMatch
        if banner.exists { banner.press(forDuration: 1.5) }
        if !later.waitForExistence(timeout: 4) {
            // El aviso ya se ha ido: está en el centro de notificaciones.
            capture("14-sin-aviso")
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.001))
                .press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8)))
            if banner.waitForExistence(timeout: 5) { banner.press(forDuration: 1.5) }
        }
        let isOffered = later.waitForExistence(timeout: 10)
        capture("14-botones")
        XCTAssertTrue(isOffered, "El aviso no enseña los botones")
        later.tap()
        let tapped = Date()
        // iOS tiene que despertar a Alfred: si se abre antes de que acabe, se queda sin posponer.
        // Cuando acaba, iOS lo duerme; en un simulador lento puede tardar más de un minuto.
        sleep(25)
        while app.state == .runningBackground, Date().timeIntervalSince(tapped) < 180 { sleep(5) }
        capture("15-despues-\(app.state.rawValue)-\(Int(Date().timeIntervalSince(tapped)))s")
        launch(hearing: "")
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let times = [0, 60].map { time.string(from: tapped + 3600 + $0) }.joined(separator: "|")
        ask("Borra el recordatorio de sacar la pizza", expecting: "¿Borro el recordatorio «Sacar la pizza», (hoy|mañana) a las (\(times))")
        ask("sí", expecting: "He borrado")
    }

    /// Con el oído propio: responde a su nombre con la app fuera de la pantalla.
    func testAnswersInBackground() {
        app.launchEnvironment["SONIDO_SIMULADO"] = "6:Alfred, ¿qué hora es?|12:¿Qué día es hoy?|12:chao|8:Alfred, recuérdame comprar pan mañana a las cinco"
        app.launchEnvironment["SIN_MOVIMIENTO"] = "1"
        app.launchEnvironment["VOZ_ESTRICTA"] = "1"
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
        waitForFace("En reposo")
        XCUIDevice.shared.press(.home)
        // Alfred también tiene que fabricar las frases que oye: en un simulador lento tarda más que en decirlas.
        sleep(170)
        capture("10-segundo-plano")
        // Con el micrófono abierto, el simulador puede decir que sigue delante aunque se vea la pantalla de inicio.
        XCTAssertTrue([.runningBackground, .runningForeground].contains(app.state), "iOS ha suspendido Alfred")
        app.activate()
        app.buttons["Mostrar chat"].tap()
        sleep(2)
        capture("11-vuelta")
        for pattern in ["(Son las|Es la) .*", "Hoy es .*", "¡Hasta luego!.*", ".*Te recordaré «Comprar pan» mañana a las 17:00.*"] {
            XCTAssertTrue(reply(matching: pattern).waitForExistence(timeout: 5), pattern)
        }
    }

    /// iOS solo pregunta la primera vez. Después no hay que esperar tanto: se pasaría el aviso que se está probando.
    private func allowNotifications() {
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: Self.isAllowed ? 3 : 120) { allow.tap() }
        Self.isAllowed = true
    }

    private static var isAllowed = false

    /// Descarga la inteligencia propia y entiende frases que las reglas no saben. Solo se lanza a propósito: ocupa más de un giga.
    func testOwnMind() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CON_INTELIGENCIA"] == "1")
        app.launchEnvironment["SIN_APPLE"] = "1"
        launch(hearing: "")
        app.buttons["Ajustes"].tap()
        let download = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Descargar'")).firstMatch
        find(download)
        download.tap()
        sleep(5)
        capture("16-descarga")
        let isReady = app.buttons["Quitarla"].waitForExistence(timeout: 900)
        capture("16-inteligencia")
        XCTAssertTrue(isReady)
        // Sin tarjeta gráfica tarda minutos en leer las instrucciones.
        let active = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Activa'")).firstMatch
        for minute in 1...3 {
            if active.waitForExistence(timeout: 60) { break }
            capture("16-preparando-\(minute)")
        }
        let isActive = active.waitForExistence(timeout: 900)
        capture("16-preparada")
        XCTAssertTrue(isActive)
        // Al volver a abrirse, ya las tiene leídas.
        app.terminate()
        launch(hearing: "")
        app.buttons["Ajustes"].tap()
        XCTAssertTrue(active.waitForExistence(timeout: 60), "Ha vuelto a leer las instrucciones")
        app.buttons["Listo"].tap()
        understand()
    }

    private func understand() {
        ask("Pega un silbido mañana a las cinco para recoger a la niña", expecting: "Te recordaré «Recoger a la niña» mañana a las 17:00", within: 330, meanwhile: allowNotifications)
        ask("¿Voy muy liado mañana?", expecting: "Recoger a la niña .*17:00", within: 330)
        ask("Hoy ha sido un día horrible", expecting: "[^?]{20,}", within: 330)
        waitForFace("En reposo", within: 330)
        capture("16-charla")
        ask("¿Me da tiempo a ir al gimnasio mañana antes de lo de la niña?", expecting: "[^¿]*Recoger a la niña.*", within: 330)
        waitForFace("En reposo", within: 330)
        capture("16-entiende")
    }

    /// Al elegir una voz se oye una muestra y queda guardada.
    func testChoosesVoice() {
        launch(hearing: "")
        app.buttons["Ajustes"].tap()
        let voice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Voz 2'")).firstMatch
        find(voice)
        voice.tap()
        XCTAssertTrue(voice.isSelected)
        capture("8-ajustes")
        app.buttons["Listo"].tap()
        waitForFace("En reposo")
        app.buttons["Ajustes"].tap()
        find(voice)
        XCTAssertTrue(voice.isSelected)
    }

    /// Baja por los ajustes hasta encontrarlo.
    private func find(_ element: XCUIElement) {
        _ = element.waitForExistence(timeout: 3)
        for _ in 1...6 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists)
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

    private func waitForFace(_ mode: String, within seconds: TimeInterval = 40) {
        let face = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'cara' AND value == %@", mode)).firstMatch
        let found = face.waitForExistence(timeout: seconds)
        if !found { capture("fallo") }
        XCTAssertTrue(found, "La cara no llega a «\(mode)»")
    }

    private func ask(_ question: String, expecting pattern: String, within seconds: TimeInterval = 40, meanwhile action: () -> Void = {}) {
        let field = app.textFields["Escribe a Alfred"]
        app.buttons["Escribir"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "El teclado no se abre solo")
        field.typeText(question + "\n")
        action()
        let reply = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".*(\(pattern)).*")).firstMatch
        let found = reply.waitForExistence(timeout: seconds)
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
