import AppIntents

/// Permite decir «Oye Siri, hablar con Alfred» con la app cerrada, o ponerla en el botón Acción.
struct OpenAlfredIntent: AppIntent {
    static let title: LocalizedStringResource = "Hablar con Alfred"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Assistant.shared.listenNow()
        return .result()
    }
}

struct AlfredShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenAlfredIntent(),
            phrases: ["Hablar con \(.applicationName)", "Abre el asistente \(.applicationName)"],
            shortTitle: "Hablar con Alfred",
            systemImageName: "mic.fill")
    }
}
