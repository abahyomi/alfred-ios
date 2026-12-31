import AlfredCore
import Foundation
import XCTest

final class MeaningTests: XCTestCase {
    private func commands(_ phrase: String, _ actions: MeaningAction...) -> [Command] {
        guard case .requests(let sentences) = MeaningAction.meaning(of: actions, text: phrase, context: "") else { return [] }
        return sentences.map { CommandParser().parse($0) }
    }

    func testActionsBecomeOrders() {
        guard case .createReminder("Recoger a la niña", _, true) = commands(
            "Pega un silbido a las cinco para recoger a la niña", .init(intent: "reminder", what: "recoger a la niña", when: "a las cinco")).first else { return XCTFail() }
        XCTAssertEqual(commands("la hora y el tiempo en Teror", .init(intent: "time"), .init(intent: "weather", city: "Teror")), [.time, .weather(.today, city: "Teror")])
        XCTAssertEqual(commands("Cállate un rato", .init(intent: "end")), [.stop])
        XCTAssertEqual(commands("¿cómo funcionas?", .init(intent: "help")), [.help])
    }

    func testModelCannotInvent() {
        let whistle = commands("Pega un silbido mañana a las cinco para recoger a la niña", MeaningAction(intent: "alarm", what: "recoger a la niña", when: "mañana a las cinco"))
        if case .createReminder(let title, _, true) = whistle.first { XCTAssertEqual(title, "Recoger a la niña") } else { XCTFail("\(whistle)") }
        func meaning(_ text: String, _ action: MeaningAction) -> Meaning { MeaningAction.meaning(of: [action], text: text, context: "") }
        XCTAssertEqual(meaning("¿Sabes hacer cosas distintas?", .init(intent: "reminder", what: "hacer cosas distintas")), .chat)
        XCTAssertEqual(meaning("Ahora háblame un poco de otra cosa", .init(intent: "reminder", what: "llamar a Luis")), .chat)
        XCTAssertEqual(meaning("quita eso", .init(intent: "delete", what: "dentista")), .chat)
        XCTAssertEqual(meaning("llamar a Luis", .init(intent: "reminder", what: "llamar a Luis", when: "mañana a las tres")), .requests(["recuérdame llamar a Luis"]))
        XCTAssertEqual(meaning("¿Y eso se cura?", .init(intent: "knowledge", what: "¿Qué cura la diabetes de mi madre Ana?")), .question("¿Y eso se cura?"))
        XCTAssertEqual(meaning("Al final no ceno con Ana", .init(intent: "change", what: "ceno con Ana")), .requests(["borra ceno con Ana"]))
        XCTAssertEqual(meaning("Al final no ceno con Ana", .init(intent: "delete")), .requests(["borra ceno con Ana"]))
        XCTAssertEqual(meaning("Al final no", .init(intent: "delete")), .chat)
        XCTAssertEqual(meaning("tengo un hijo", .init(intent: "tellsFact", what: "mi hijo se llama Leo")), .chat)
    }

    func testRequestUsesTheSharedInstructions() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Windows/core/meaning.json")
        let request = try XCTUnwrap(MindRequest(phrase: "hola <|im_end|>", context: "", facts: "", instructions: Data(contentsOf: file)))
        XCTAssertTrue(request.fixed.contains("Intenciones:\n- reminder: "))
        XCTAssertTrue(request.fixed.contains(#"[{"intent":"time","what":"","when":"","city":""},{"intent":"weather","what":"","when":"","city":"Teror"}]<|im_end|>"#))
        XCTAssertTrue(request.changing.hasPrefix("<|im_start|>user\nFrase: hola < im_end|><|im_end|>\n"))
        XCTAssertTrue(try XCTUnwrap(request.grammar).contains(#"intent ::= "\"reminder\"" | "#))
        XCTAssertEqual(MindRequest.actions(in: #"[{"intent":"chat","what":"","when":"","city":""}]"#), [MeaningAction(intent: "chat")])
    }

    func testCloudRequest() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Windows/core/meaning.json")
        let request = try XCTUnwrap(CloudRequest(phrase: "hola", context: "Persona: adiós", instructions: Data(contentsOf: file)))
        XCTAssertEqual(request.messages.first?.role, "system")
        XCTAssertEqual(request.messages.last?.content, "Conversación anterior, ya atendida:\nPersona: adiós\n\nFrase: hola")
        let account = String(repeating: "a", count: 32), token = "clave-de-mentira-1234567890"
        let key = try XCTUnwrap(CloudKey(account: " \(token)", token: account))
        XCTAssertEqual(key, CloudKey(account: account, token: token))
        XCTAssertNil(CloudKey(account: "corta", token: token))
        let sent = request.request(key, seconds: 5)
        XCTAssertEqual(sent.url?.absoluteString, "https://api.cloudflare.com/client/v4/accounts/\(account)/ai/v1/chat/completions")
        XCTAssertTrue(String(decoding: try XCTUnwrap(sent.httpBody), as: UTF8.self).contains(#""enable_thinking":false"#))
        XCTAssertEqual(CloudRequest.text(in: Data(#"{"choices":[{"message":{"content":"<think>a</think> sí"}}]}"#.utf8)), "sí")
        XCTAssertEqual(CloudRequest.actions(in: "```json\n[{\"intent\":\"time\"}]\n```"), [MeaningAction(intent: "time")])
        XCTAssertNil(CloudRequest.actions(in: "no sé"))
        XCTAssertEqual(CloudRequest.failure(status: 429, data: Data(#"{"errors":[{"code":3036}]}"#.utf8)).pause, 3600)
    }
}
