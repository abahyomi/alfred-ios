import Foundation
import UIKit
import UserNotifications

/// Los avisos de los recordatorios. Los manda Alfred, y llegan aunque la app esté cerrada o el dispositivo bloqueado.
@MainActor
final class ReminderNotices: NSObject, UNUserNotificationCenterDelegate {
    /// Lo que la persona contesta a un aviso, sin abrir Alfred.
    enum Response {
        case done
        case later(TimeInterval)
        case text(String)
    }

    /// Recibe la respuesta con el identificador del recordatorio y su texto.
    var onResponse: ((Response, _ identifier: String, _ title: String) async -> Void)?

    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            actions: [
                UNNotificationAction(identifier: "hecho", title: "Hecho", icon: .init(systemImageName: "checkmark")),
                UNNotificationAction(identifier: "600", title: "En 10 minutos", icon: .init(systemImageName: "clock")),
                UNNotificationAction(identifier: "3600", title: "En 1 hora", icon: .init(systemImageName: "clock")),
                UNTextInputNotificationAction(
                    identifier: "texto", title: "Responder", icon: .init(systemImageName: "text.bubble"),
                    textInputButtonTitle: "Enviar", textInputPlaceholder: "Mañana a las 9, hecho, bórralo…"),
            ],
            intentIdentifiers: [])])
    }

    private static let category = "recordatorio"

    /// Programa el aviso; si ya había uno para ese recordatorio, lo sustituye. Devuelve `false` si iOS no deja avisar.
    func schedule(_ identifier: String, title: String, at date: Date) async -> Bool {
        // Sin la app en pantalla, iOS dejaría la pregunta sin contestar.
        let isUnasked = await center.notificationSettings().authorizationStatus == .notDetermined
        guard !isUnasked || UIApplication.shared.applicationState == .active else { return false }
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.body = title
        content.sound = .default
        content.categoryIdentifier = Self.category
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

    /// Los que se pospusieron desde el aviso y en Recordatorios siguen con la hora ya pasada, porque iOS durmió a Alfred antes de cambiarla.
    func postponed(among reminders: [AlfredReminder]) async -> [(identifier: String, date: Date)] {
        let known = await pending()
        return reminders.filter { $0.due <= Date() }.compactMap { reminder in
            guard let date = known.first(where: { $0.identifier == reminder.identifier })?.content.userInfo[Self.dateKey] as? Double,
                  date > Date().timeIntervalSince1970 else { return nil }
            return (reminder.identifier, Date(timeIntervalSince1970: date))
        }
    }

    private static let dateKey = "due"

    /// Contesta a lo que se ha escrito en un aviso.
    func confirm(_ text: String) {
        let content = UNMutableNotificationContent()
        content.body = text
        center.add(UNNotificationRequest(identifier: "respuesta", content: content, trigger: nil))
    }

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

    /// Los avisos de recordatorios que siguen a la vista.
    func delivered() async -> [String] {
        await center.deliveredNotifications().map(\.request).filter { $0.content.categoryIdentifier == Self.category }.map(\.identifier)
    }

    /// Los avisos que aún no han llegado.
    func pending() async -> [UNNotificationRequest] {
        await center.pendingNotificationRequests().filter { $0.identifier != Self.deafness }
    }

    /// Quita los avisos, también los que ya han llegado.
    func cancel(_ identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let request = response.notification.request
        let answer: Response? = switch response.actionIdentifier {
        case "hecho": .done
        case "texto": .text((response as? UNTextInputNotificationResponse)?.userText ?? "")
        default: TimeInterval(response.actionIdentifier).map { .later($0) }
        }
        let identifier = request.identifier
        let title = request.content.body
        Task { @MainActor in
            if let answer { await onResponse?(answer, identifier, title) }
            // iOS puede dormir a Alfred en cuanto se le dice que ha terminado.
            completionHandler()
        }
    }

    /// Con Alfred abierto, iOS no enseñaría el aviso si no se le pide.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
