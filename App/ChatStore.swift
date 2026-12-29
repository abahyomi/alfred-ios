import AlfredCore
import AppIntents
import Foundation

/// Los WhatsApp que el iPhone le pasa a Alfred. Con la memoria compartida activada, `Assistant` los lleva a los otros dispositivos.
actor ChatStore {
    static let shared = ChatStore()

    private let file = URL.applicationSupportDirectory.appending(path: "whatsapp.json")
    private(set) lazy var inbox = (try? JSONDecoder().decode(ChatInbox.self, from: Data(contentsOf: file))) ?? ChatInbox()

    func receive(sender: String, group: String?, text: String) throws {
        inbox.receive(sender: sender, group: group, text: text, at: Date())
        try save()
    }

    func tell(others: [ChatInbox]) -> String {
        let text = inbox.tell(others: others)
        try? save()
        return text
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        // Los mensajes llegan también con el iPhone bloqueado.
        try JSONEncoder().encode(inbox).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// La acción de Atajos que recibe cada notificación de WhatsApp.
struct SaveChatIntent: AppIntent {
    static let title: LocalizedStringResource = "Guardar WhatsApp en Alfred"
    static let description = IntentDescription("Guarda un mensaje para que Alfred te lo lea cuando se lo pidas.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Quién escribe") var sender: String
    @Parameter(title: "Grupo") var group: String?
    @Parameter(title: "Mensaje") var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Guardar \(\.$text) de \(\.$sender) en Alfred") { \.$group }
    }

    func perform() async throws -> some IntentResult {
        try await ChatStore.shared.receive(sender: sender, group: group, text: text)
        await Assistant.shared.shareChats()
        return .result()
    }
}
