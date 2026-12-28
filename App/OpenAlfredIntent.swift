import AppIntents

/// Permite decir «Oye Siri, abre el asistente Alfred» o poner la app en el botón Acción.
struct OpenAlfredIntent: AppIntent {
    static let title: LocalizedStringResource = "Hablar con Alfred"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult { .result() }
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
