import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Source: Decodable, Equatable, Sendable {
    public let title: String
    public let url: URL

    public init(title: String, url: URL) {
        self.title = title
        self.url = url
    }
}

/// Respuesta de https://api.exa.ai/answer
public struct ExaAnswer: Decodable, Sendable {
    public struct Citation: Decodable, Sendable {
        let title: String?
        let url: String
    }

    public let answer: String
    public let citations: [Citation]?

    public static func request(question: String, key: String, now: Date = Date()) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.exa.ai/answer")!, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let date = now.formatted(.iso8601.year().month().day())
        request.httpBody = try JSONEncoder().encode([
            "query": question,
            "systemPrompt": """
                Eres Alfred, un asistente de voz. Responde siempre en español, en una a tres frases cortas que \
                suenen bien leídas en voz alta. No uses listas, formato, enlaces ni citas. Hoy es \(date). \
                Si las fuentes no aclaran la respuesta, dilo.
                """,
        ])
        return request
    }

    /// El texto sin las citas ni el formato que a veces añade el modelo.
    public var spoken: String {
        var text = answer
        for (pattern, replacement) in [
            (#"\s*\(\[[^\]]*\]\([^)]*\)(?:,\s*\[[^\]]*\]\([^)]*\))*\)"#, ""),
            (#"\[([^\]]+)\]\([^)]*\)"#, "$1"), (#"\s*\[\d+\]"#, ""), (#"[*_#`]"#, ""), (#"\s+"#, " "),
        ] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// Hasta tres páginas distintas.
    public var sources: [Source] {
        var hosts: Set<String> = []
        return (citations ?? []).compactMap { citation in
            guard let url = URL(string: citation.url), url.scheme == "https", let host = url.host,
                  hosts.insert(host).inserted else { return nil }
            return Source(title: host.replacingOccurrences(of: "www.", with: ""), url: url)
        }.prefix(3).map { $0 }
    }
}

/// Primera página que encuentra la Wikipedia en español.
public struct WikipediaSearch: Decodable, Sendable {
    struct Query: Decodable { let pages: [Page] }
    struct Page: Decodable { let title: String; let extract: String?; let fullurl: String? }

    private let query: Query?

    public static func url(for question: String) -> URL {
        var parts = URLComponents(string: "https://es.wikipedia.org/w/api.php")!
        parts.queryItems = [
            ("action", "query"), ("format", "json"), ("formatversion", "2"), ("redirects", "1"),
            ("generator", "search"), ("gsrsearch", topic(of: question)), ("gsrlimit", "1"),
            ("prop", "extracts|info"), ("inprop", "url"), ("exintro", "1"), ("explaintext", "1"), ("exsentences", "3"),
        ].map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents deja el "+" tal cual y el servidor lo leería como un espacio.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    /// Quita las palabras de la pregunta que no ayudan a encontrar el artículo.
    static func topic(of question: String) -> String {
        let noise: Set = [
            "que", "quien", "quienes", "cual", "cuales", "es", "son", "fue", "fueron", "era", "como", "donde", "cuando",
            "cuanto", "cuantos", "cuanta", "cuantas", "por", "esta", "el", "la", "los", "las", "un", "una", "hay",
            "significa", "dime", "sabes", "cuentame", "sobre", "me", "puedes", "decir", "decirme", "explicame",
        ]
        let words = CommandParser.words(in: question)
        let useful = words.filter { !noise.contains($0.key) }
        return (useful.isEmpty ? words : useful).map(\.raw).joined(separator: " ")
    }

    /// Las primeras frases: escuchar un artículo entero cansa.
    static func opening(of text: String) -> String {
        var opening = ""
        var sentence = ""
        for word in text.split(separator: " ") {
            sentence += sentence.isEmpty ? word : " \(word)"
            // Un punto tras una o dos letras suele ser una abreviatura ("a. C.", "Dr.").
            guard word.hasSuffix("."), word.count > 3 else { continue }
            if !opening.isEmpty, opening.count + sentence.count > 320 { return opening }
            opening += opening.isEmpty ? sentence : " \(sentence)"
            sentence = ""
        }
        return opening.isEmpty ? sentence : opening
    }

    public var result: (text: String, source: Source)? {
        guard let page = query?.pages.first, let extract = page.extract, !extract.isEmpty,
              let url = page.fullurl.flatMap(URL.init(string:)) else { return nil }
        // Las aclaraciones entre paréntesis (fechas, pronunciación) estorban al escucharlas.
        let text = extract
            .replacingOccurrences(of: #"\s*\([^()]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\[[^\]]*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return (Self.opening(of: text), Source(title: "Wikipedia: \(page.title)", url: url))
    }
}
