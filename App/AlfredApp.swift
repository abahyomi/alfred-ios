import SwiftUI

@main
struct AlfredApp: App {
    @Environment(\.scenePhase) private var phase
    private let assistant = Assistant.shared

    var body: some Scene {
        WindowGroup {
            ConversationView(assistant: assistant)
                .onChange(of: phase, initial: true) {
                    switch phase {
                    case .active: assistant.appeared()
                    case .background: assistant.disappeared()
                    default: break
                    }
                }
                .onChange(of: assistant.isAwaitingName || assistant.state != .idle, initial: true) { _, isBusy in
                    // Si la pantalla se bloquea, deja de oír su nombre.
                    UIApplication.shared.isIdleTimerDisabled = isBusy
                }
        }
    }
}
