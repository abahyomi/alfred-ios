import AlfredCore
import Foundation
import Security

/// Lo que responde Alfred, con las páginas de donde lo ha sacado.
struct Reply {
    let text: String
    var sources: [Source] = []
    /// Si con la búsqueda en internet activada respondería mejor.
    var offersSearch = false
}

/// Responde preguntas generales: con Exa si hay clave y, si no, con Wikipedia.
enum OnlineAnswers {
    static func answer(_ question: String, after previous: Exchange?, facts: [Lesson] = []) async throws -> Reply {
        var warning = ""
        let key = ExaKey.saved
        if let key {
            switch try await askExa(question, key: key, after: previous) {
            case .success(let reply): return reply
            case .failure(let problem): warning = problem.text + " "
            }
        }

        let search = try await searchWikipedia(question, after: previous)
        let match = search?.match(for: question)
        let sources = match.map { [$0.source] } ?? []
        if let text = await OpenQuestions.answer(question, context: search?.context, after: previous, facts: facts) {
            return Reply(text: warning + text, sources: sources, offersSearch: key == nil)
        }
        let text = switch match {
        case let match? where match.isAnswer: "Según Wikipedia: \(match.text)"
        case let match?: "No he encontrado la respuesta exacta. Esto es lo más parecido en Wikipedia: \(match.text)"
        case nil: "No he encontrado la respuesta. Si la sabes, enséñamela: di «aprende que…»."
        }
        return Reply(text: warning + text, sources: sources, offersSearch: key == nil)
    }

    /// Comprueba una clave con una pregunta de verdad. Devuelve el problema, si lo hay.
    static func problem(withKey key: String) async -> String? {
        do {
            switch try await askExa("¿Cuál es la capital de España?", key: key, after: nil) {
            case .success: return nil
            case .failure(let problem): return problem.text
            }
        } catch {
            return error.localizedDescription
        }
    }

    private struct Problem: Error { let text: String }

    private static func askExa(_ question: String, key: String, after previous: Exchange?) async throws -> Result<Reply, Problem> {
        let request = try ExaAnswer.request(question: question, key: key, after: previous)
        var (data, status) = try await load(request)
        if status == 429 || status >= 500 {
            // Suele ser un pico de uso: un segundo intento basta casi siempre.
            try await Task.sleep(for: .seconds(1.5))
            (data, status) = try await load(request)
        }
        let problem: String
        switch status {
        case 200:
            if let answer = try? JSONDecoder().decode(ExaAnswer.self, from: data), !answer.spoken.isEmpty {
                return .success(Reply(text: answer.spoken, sources: answer.sources))
            }
            problem = "Exa no ha dado ninguna respuesta."
        case 401: problem = "Exa no reconoce tu clave; revísala en los ajustes."
        case 402: problem = "Se ha agotado el uso gratuito de Exa de este mes."
        case 403: problem = "Exa no permite usar tu cuenta ahora mismo; entra en su web para ver el motivo."
        case 429, 500...: problem = "La búsqueda en internet está saturada ahora mismo."
        default: problem = "La búsqueda en internet ha fallado con el código \(status)."
        }
        return .failure(Problem(text: problem))
    }

    private static func searchWikipedia(_ question: String, after previous: Exchange?) async throws -> WikipediaSearch? {
        var request = URLRequest(url: WikipediaSearch.url(for: question, after: previous), timeoutInterval: 15)
        request.setValue("AlfredApp/1.0 (asistente personal de voz)", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await load(request)
        return try? JSONDecoder().decode(WikipediaSearch.self, from: data)
    }

    private static func load(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await {
                do { return try await URLSession.shared.data(for: request) } catch URLError.networkConnectionLost {
                    // Una conexión que se había quedado abierta y ya no valía: con otra nueva suele funcionar.
                    return try await URLSession.shared.data(for: request)
                }
            }()
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw AssistantError("No he podido buscarlo en internet. Comprueba la conexión e inténtalo de nuevo.")
        }
    }
}

/// La clave de Exa de la persona, guardada en el llavero del dispositivo.
enum ExaKey {
    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "exa", kSecAttrAccount: "api-key",
    ]

    static var saved: String? {
        var result: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Una clave vacía borra la guardada. Devuelve `false` si el llavero la rechaza.
    static func save(_ key: String) -> Bool {
        SecItemDelete(item as CFDictionary)
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return true }
        let new = item.merging([kSecValueData: Data(key.utf8),
                                kSecAttrAccessible: accessibility]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }

    /// Alfred también contesta con la pantalla bloqueada.
    private static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    /// Las versiones anteriores guardaban la clave de forma que no se podía leer con la pantalla bloqueada.
    static func allowWhenLocked() {
        SecItemUpdate(item as CFDictionary, [kSecAttrAccessible: accessibility] as CFDictionary)
    }
}
