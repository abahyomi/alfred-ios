import Foundation
import UIKit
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
        // Sin la app en pantalla, iOS dejaría la pregunta sin contestar.
        let isUnasked = await center.notificationSettings().authorizationStatus == .notDetermined
        guard !isUnasked || UIApplication.shared.applicationState == .active else { return false }
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.body = title
        content.sound = .default
        content.userInfo = [Self.dateKey: date.timeIntervalSince1970]
        // El sistema rechaza un intervalo de cero o negativo.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            return true
        } catch {
            return false
        }
    }

    /// Programa los que falten y mueve los que hayan cambiado de hora.
    func update(with reminders: [AlfredReminder]) async {
        // Sin la app en pantalla, iOS no puede preguntar por el permiso.
        guard await center.notificationSettings().authorizationStatus != .notDetermined || UIApplication.shared.applicationState == .active
        else { return }
        let known = await pending()
        for reminder in reminders where reminder.due > Date() {
            let date = known.first { $0.identifier == reminder.identifier }?.content.userInfo[Self.dateKey] as? Double
            // Recordatorios guarda la hora sin segundos: menos de un minuto no es un cambio.
            if let date, abs(date - reminder.due.timeIntervalSince1970) < 60 { continue }
            _ = await schedule(reminder.identifier, title: reminder.title, at: reminder.due)
        }
    }

    private static let dateKey = "due"

    // MARK: - Aviso de que ya no escucha

    private static let deafness = "sin-escuchar"

    /// Avisa de que Alfred ha dejado de esperar su nombre, si antes de ese tiempo no vuelve a poder.
    func warnOfDeafness(in seconds: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.body = "He dejado de escuchar. Ábreme un momento para que vuelva a responder a mi nombre."
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
        center.add(UNNotificationRequest(identifier: Self.deafness, content: content, trigger: trigger))
    }

    func clearDeafness() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.deafness])
        center.removeDeliveredNotifications(withIdentifiers: [Self.deafness])
    }

    /// Los avisos que aún no han llegado.
    func pending() async -> [UNNotificationRequest] {
        await center.pendingNotificationRequests().filter { $0.identifier != Self.deafness }
    }

    func cancel(_ identifiers: [String]) { center.removePendingNotificationRequests(withIdentifiers: identifiers) }

    /// Con Alfred abierto, iOS no enseñaría el aviso si no se le pide.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
