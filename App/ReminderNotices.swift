import Foundation
import UserNotifications

/// Los avisos de los recordatorios. Los manda Alfred, y llegan aunque la app esté cerrada o el dispositivo bloqueado.
@MainActor
final class ReminderNotices: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    /// Programa el aviso; si ya había uno para ese recordatorio, lo sustituye. Devuelve `false` si iOS no deja avisar.
    func schedule(_ identifier: String, title: String, at date: Date) async -> Bool {
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = "Me pediste que te lo recordara."
        content.sound = .default
        // El sistema rechaza un intervalo de cero o negativo.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            return true
        } catch {
            return false
        }
    }

    /// Identificadores de los recordatorios que aún tienen que avisar.
    func pending() async -> [String] { await center.pendingNotificationRequests().map(\.identifier) }

    func cancel(_ identifiers: [String]) { center.removePendingNotificationRequests(withIdentifiers: identifiers) }

    /// Con Alfred abierto, iOS no enseñaría el aviso si no se le pide.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
