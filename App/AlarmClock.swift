import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI

/// Las alarmas del dispositivo. Las hace sonar iOS, aunque Alfred esté cerrado o el teléfono en silencio.
@MainActor
enum AlarmClock {
    /// Programa una alarma; si ya existía, la sustituye. `days` va de 1 (lunes) a 7; vacío, suena una sola vez.
    static func set(_ identifier: String, title: String, at date: Date, days: [Int]) async throws {
        guard #available(iOS 26, *) else { throw AssistantError("Para poner alarmas necesito iOS 26 o posterior.") }
        guard let id = UUID(uuidString: identifier) else { throw AssistantError("No he podido poner la alarma.") }
        guard try await AlarmManager.shared.requestAuthorization() == .authorized else {
            throw AssistantError("No tengo permiso para poner alarmas. Actívalo en Ajustes, Apps, Alfred.")
        }
        // Por si se está cambiando la hora de una que ya estaba puesta.
        try? AlarmManager.shared.cancel(id: id)
        do {
            try await RealAlarm.schedule(id, title: title, at: date, days: days)
        } catch {
            throw AssistantError("El dispositivo no me ha dejado poner la alarma. Inténtalo otra vez, por favor.")
        }
    }

    static func cancel(_ identifier: String) {
        guard #available(iOS 26, *), let id = UUID(uuidString: identifier) else { return }
        try? AlarmManager.shared.cancel(id: id)
    }

    /// Las que siguen puestas. Una alarma de una sola vez desaparece después de sonar. Nil si no se puede saber.
    static var active: Set<String>? {
        guard #available(iOS 26, *), let alarms = try? AlarmManager.shared.alarms else { return nil }
        return Set(alarms.map { $0.id.uuidString.lowercased() })
    }
}

@available(iOS 26, *)
private enum RealAlarm {
    private nonisolated struct Details: AlarmMetadata {}

    static func schedule(_ id: UUID, title: String, at date: Date, days: [Int]) async throws {
        let button = AlarmButton(text: "En 10 minutos", textColor: .white, systemImageName: "zzz")
        // Con `.custom` lo pospone Alfred. La repetición del sistema exige una extensión, que complica instalar la app.
        let alert = AlarmPresentation.Alert(
            title: "\(title)", stopButton: AlarmButton(text: "Parar", textColor: .white, systemImageName: "stop.fill"),
            secondaryButton: button, secondaryButtonBehavior: .custom)
        let attributes = AlarmAttributes<Details>(
            presentation: AlarmPresentation(alert: alert), metadata: Details(), tintColor: .green)
        let snooze = SnoozeAlarmIntent()
        snooze.name = title
        _ = try await AlarmManager.shared.schedule(id: id, configuration: .alarm(
            schedule: schedule(at: date, days: days), attributes: attributes, secondaryIntent: snooze))
    }

    private static func schedule(at date: Date, days: [Int]) -> Alarm.Schedule {
        guard !days.isEmpty else { return .fixed(date) }
        let week: [Locale.Weekday] = [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday]
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        return .relative(.init(
            time: .init(hour: time.hour ?? 0, minute: time.minute ?? 0),
            repeats: .weekly(days.filter { (1...7).contains($0) }.map { week[$0 - 1] })))
    }
}

/// El botón «En 10 minutos» de la alarma.
@available(iOS 26, *)
struct SnoozeAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Posponer la alarma 10 minutos"
    static let isDiscoverable = false

    @Parameter(title: "Nombre")
    var name: String

    func perform() async throws -> some IntentResult {
        try await AlarmClock.set(UUID().uuidString, title: name, at: Date(timeIntervalSinceNow: 10 * 60), days: [])
        return .result()
    }
}
