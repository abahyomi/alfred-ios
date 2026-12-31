import AlfredCore
import Foundation
import Observation
import Security

/// La inteligencia de internet, si la persona pone su clave gratuita de Cloudflare. Solo recibe lo que ella dice: ni su agenda, ni sus correos,
/// ni lo que ha enseñado a Alfred. Equivale a Windows/cloud.js.
@MainActor
@Observable
final class CloudMind {
    static let shared = CloudMind()

    private(set) var isOn = CloudMind.saved != nil
    private(set) var problem: String?
    @ObservationIgnored private var pausedUntil = Date.distantPast
    @ObservationIgnored private var key = CloudMind.saved

    /// Si falla o se acaba lo gratuito, se sigue un rato con la inteligencia del dispositivo.
    var isReady: Bool { key != nil && Date() >= pausedUntil }

    /// Prueba la clave y la guarda si funciona. Devuelve el problema, si lo hay.
    func save(account: String, token: String) async -> String? {
        guard let key = CloudKey(account: account, token: token) else {
            return "El «Account ID» son 32 letras y números, y la clave es más larga. Copia los dos otra vez de la página de Cloudflare."
        }
        let (text, problem, _) = await send(CloudRequest(system: "Responde solo: sí", prompt: "¿Funcionas?", longest: 20), with: key, seconds: 20)
        guard text != nil else { return problem }
        guard Self.store(key) else { return "No se ha podido guardar la clave. Inténtalo de nuevo." }
        self.key = key
        (isOn, self.problem, pausedUntil) = (true, nil, .distantPast)
        return nil
    }

    func remove() {
        _ = Self.store(nil)
        key = nil
        (isOn, problem) = (false, nil)
    }

    /// Nil si no contesta: entonces se usa la inteligencia del dispositivo.
    func respond(to request: CloudRequest?) async -> String? {
        guard let request, let key, isReady else { return nil }
        let (text, problem, pause) = await send(request, with: key, seconds: request.isMeaning ? 6 : 15)
        guard !Task.isCancelled else { return nil }
        self.problem = problem
        if pause > 0 { pausedUntil = Date(timeIntervalSinceNow: pause) }
        return text
    }

    private func send(_ request: CloudRequest, with key: CloudKey, seconds: TimeInterval) async -> (text: String?, problem: String?, pause: TimeInterval) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request.request(key, seconds: seconds))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 {
                let text = CloudRequest.text(in: data)
                return (text, text == nil ? "La inteligencia de internet no ha contestado nada." : nil, 0)
            }
            let (problem, pause) = CloudRequest.failure(status: status, data: data)
            return (nil, problem, pause)
        } catch {
            return (nil, "No he podido conectar con la inteligencia de internet.", 30)
        }
    }

    // MARK: - Llavero

    nonisolated private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "cloudflare", kSecAttrAccount: "key"]
    }

    private static var saved: CloudKey? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(CloudKey.self, from: data)
    }

    private static func store(_ key: CloudKey?) -> Bool {
        SecItemDelete(item as CFDictionary)
        guard let key else { return true }
        guard let data = try? JSONEncoder().encode(key) else { return false }
        // Alfred también contesta con la pantalla bloqueada.
        let new = item.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}
