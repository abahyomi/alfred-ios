import BackgroundTasks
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
                    case .background:
                        assistant.disappeared()
                        Self.requestRefresh()
                    default: break
                    }
                }
                .onChange(of: assistant.isAwaitingName || assistant.state != .idle, initial: true) { _, isBusy in
                    // Si la pantalla se bloquea, deja de oír su nombre.
                    UIApplication.shared.isIdleTimerDisabled = isBusy
                }
        }
        .backgroundTask(.appRefresh(Self.refresh)) {
            await Self.requestRefresh()
            await Assistant.shared.updateNotices()
        }
    }

    private static let refresh = "com.alfred.asistente.avisos"

    /// iOS despierta a Alfred cuando le parece, sin hora fija, para recoger los recordatorios pedidos en otro dispositivo.
    private static func requestRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refresh)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
