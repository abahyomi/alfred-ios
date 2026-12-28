import AlfredCore
import Foundation
import Security

/// Lo que responde Alfred, con las páginas de donde lo ha sacado.
struct Reply {
    let text: String
    var sources: [Source] = []
}

/// Responde preguntas generales: con Exa si hay clave y, si no, con Wikipedia.
enum OnlineAnswers {
    static func answer(_ question: String) async throws -> Reply {
        var warning = ""
        if let key = ExaKey.saved {
            switch try await askExa(question, key: key) {
            case .success(let reply): return reply
            case .failure(let problem): warning = problem.text
            }
        }
        let article = try await searchWikipedia(question)
        if let text = await OpenQuestions.answer(question, context: article?.text) {
            return Reply(text: warning + text, sources: article.map { [$0.source] } ?? [])
        }
        if let article { return Reply(text: "\(warning)Según Wikipedia: \(article.text)", sources: [article.source]) }
        let advice = ExaKey.saved == nil ? " Si activas la búsqueda en internet en los ajustes, podré responder a mucho más." : ""
        return Reply(text: "\(warning)No he encontrado la respuesta.\(advice)")
    }

    private struct Problem: Error { let text: String }

    private static func askExa(_ question: String, key: String) async throws -> Result<Reply, Problem> {
        let (data, status) = try await load(try ExaAnswer.request(question: question, key: key))
        switch status {
        case 200:
            guard let answer = try? JSONDecoder().decode(ExaAnswer.self, from: data), !answer.spoken.isEmpty else {
                return .failure(Problem(text: ""))
            }
            return .success(Reply(text: answer.spoken, sources: answer.sources))
        case 401, 403:
            return .failure(Problem(text: "Exa no acepta tu clave; revísala en los ajustes. "))
        case 402:
            return .failure(Problem(text: "Se ha agotado el uso gratuito de Exa de este mes. "))
        default:
            return .failure(Problem(text: ""))
        }
    }

    private static func searchWikipedia(_ question: String) async throws -> (text: String, source: Source)? {
        var request = URLRequest(url: WikipediaSearch.url(for: question), timeoutInterval: 15)
        request.setValue("AlfredApp/1.0 (asistente personal de voz)", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await load(request)
        return (try? JSONDecoder().decode(WikipediaSearch.self, from: data))?.result
    }

    private static func load(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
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
                                kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}
