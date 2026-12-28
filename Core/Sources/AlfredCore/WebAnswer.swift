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

/// Una pregunta general y lo que se respondió, para entender la siguiente.
public struct Exchange: Equatable, Sendable {
    public let question: String
    public let answer: String

    public init(question: String, answer: String) {
        self.question = question
        self.answer = answer
    }

    /// "¿Y cuántos años tiene?" no se entiende sola.
    static func isFollowUp(_ question: String) -> Bool {
        ["y", "pero", "entonces"].contains(CommandParser.words(in: question).first?.key)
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

    public static func request(question: String, key: String, after previous: Exchange? = nil, now: Date = Date()) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.exa.ai/answer")!, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let date = now.formatted(.iso8601.year().month().day())
        var query = question
        var context = ""
        if let previous {
            let summary = "«\(previous.question)», y la respuesta fue: «\(previous.answer.prefix(300))»"
            if Exchange.isFollowUp(question) {
                query = "\(question) (Antes he preguntado \(summary))"
            } else {
                context = " La pregunta anterior fue \(summary). Tenla en cuenta solo si la nueva se refiere a ella."
            }
        }
        request.httpBody = try JSONEncoder().encode([
            "query": query,
            "systemPrompt": """
                Eres Alfred, un asistente de voz. Responde siempre en español, en una a tres frases cortas que \
                suenen bien leídas en voz alta. No uses listas, formato, enlaces ni citas. Hoy es \(date). \
                Si las fuentes no aclaran la respuesta, dilo.\(context)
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

/// Lo que encuentra la Wikipedia en español.
public struct WikipediaSearch: Decodable, Sendable {
    struct Query: Decodable { let pages: [Page] }
    struct Page: Decodable { let index: Int?; let title: String; let extract: String?; let fullurl: String? }

    public struct Match: Equatable, Sendable {
        public let text: String
        public let source: Source
        /// Si parece responder a la pregunta o solo habla del mismo tema.
        public let isAnswer: Bool
    }

    private let query: Query?

    public static func url(for question: String, after previous: Exchange? = nil) -> URL {
        var topic = topic(of: question)
        if let previous, Exchange.isFollowUp(question) { topic = "\(Self.topic(of: previous.question)) \(topic)" }
        var parts = URLComponents(string: "https://es.wikipedia.org/w/api.php")!
        parts.queryItems = [
            ("action", "query"), ("format", "json"), ("formatversion", "2"), ("redirects", "1"),
            ("generator", "search"), ("gsrsearch", topic), ("gsrlimit", "5"),
            ("prop", "extracts|info"), ("inprop", "url"), ("exintro", "1"), ("explaintext", "1"),
        ].map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents deja el "+" tal cual y el servidor lo leería como un espacio.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    /// Las palabras de la pregunta que ayudan a encontrar el artículo.
    private static func keywords(of question: String) -> [CommandParser.Word] {
        let noise: Set = [
            "y", "pero", "entonces", "a", "de", "del", "en", "al", "con", "se", "su", "lo", "para", "tiene",
            "que", "quien", "quienes", "cual", "cuales", "es", "son", "fue", "fueron", "era", "como", "donde", "cuando",
            "cuanto", "cuantos", "cuanta", "cuantas", "por", "esta", "el", "la", "los", "las", "un", "una", "hay",
            "significa", "dime", "sabes", "cuentame", "sobre", "me", "puedes", "decir", "decirme", "explicame",
        ]
        let words = CommandParser.words(in: question)
        let useful = words.filter { !noise.contains($0.key) }
        return useful.isEmpty ? words : useful
    }

    static func topic(of question: String) -> String { keywords(of: question).map(\.raw).joined(separator: " ") }

    // MARK: - Elegir la respuesta

    /// "¿Quién es...?" y "¿Qué es...?" se responden con el principio del artículo; el resto, con la frase que más se acerque.
    public func match(for question: String) -> Match? {
        let pages = (query?.pages ?? []).sorted { ($0.index ?? 0) < ($1.index ?? 0) }.compactMap { page -> (String, Source)? in
            guard let extract = page.extract, !extract.isEmpty, let url = page.fullurl.flatMap(URL.init(string:)) else { return nil }
            return (Self.clean(extract), Source(title: "Wikipedia: \(page.title)", url: url))
        }
        guard let first = pages.first else { return nil }

        let keys = CommandParser.words(in: question).map(\.key)
        let isDefinition = zip(keys, keys.dropFirst()).contains { pair in
            ["que", "quien", "quienes"].contains(pair.0) && ["es", "son", "fue", "fueron", "era", "significa"].contains(pair.1)
        }
        if isDefinition || keys.count <= 2 {
            return Match(text: Self.opening(of: first.0), source: first.1, isAnswer: true)
        }

        let keywords = Self.keywords(of: question).map(\.key)
        var best: (score: Double, text: String, source: Source)?
        for (rank, page) in pages.enumerated() {
            let title = Set(CommandParser.words(in: page.1.title).map { Self.stem($0.key) })
            for (position, sentence) in Self.sentences(in: page.0).prefix(15).enumerated() {
                let words = Set(CommandParser.words(in: sentence).map { Self.stem($0.key) })
                let found = keywords.reduce(0.0) { total, keyword in
                    let related = Self.related[keyword] ?? []
                    if words.contains(Self.stem(keyword)) || words.contains(where: { word in related.contains { word.hasPrefix($0) } }) {
                        return total + 1
                    }
                    return total + (title.contains(Self.stem(keyword)) ? 0.6 : 0)
                }
                let score = found / Double(keywords.count) - 0.05 * Double(rank) - 0.02 * Double(position)
                if score > best?.score ?? 0 { best = (score, sentence, page.1) }
            }
        }
        if let best, best.score >= 0.7 { return Match(text: best.text, source: best.source, isAnswer: true) }
        return Match(text: Self.opening(of: first.0), source: first.1, isAnswer: false)
    }

    /// El principio de los artículos encontrados, para que lo lea el modelo de Apple.
    public var context: String {
        (query?.pages ?? []).sorted { ($0.index ?? 0) < ($1.index ?? 0) }.prefix(4)
            .map { "\($0.title): \(Self.clean($0.extract ?? "").prefix(900))" }
            .joined(separator: "\n\n")
    }

    /// Principios de palabra con los que un artículo suele responder a cada verbo.
    private static let related: [String: [String]] = [
        "gano": ["campeon", "vencio", "ganador", "ganad"], "murio": ["fallec", "muert", "muri"], "nacio": ["nacid", "nacim"],
        "mide": ["altura", "metros", "longitud", "kilometros"], "pesa": ["peso", "kilo", "tonelada"],
        "distancia": ["kilometros"], "habitantes": ["poblacion", "habitant"], "invento": ["invent", "patent"],
        "escribio": ["escrit", "autor", "obra", "novela"], "pinto": ["pint", "cuadro", "oleo"],
        "empezo": ["comenz", "inici", "empez"], "termino": ["final", "termin", "acab"], "descubrio": ["descub"],
        "fundo": ["fundad", "fundac"], "construyo": ["constru"], "cuesta": ["precio", "coste"],
    ]

    /// Lo bastante corto para que "habitantes" y "habitante" coincidan.
    private static func stem(_ word: String) -> String {
        word.count < 5 || word.allSatisfy(\.isNumber) ? word : String(word.prefix(max(4, min(6, word.count - 2))))
    }

    /// Las aclaraciones entre paréntesis (fechas, pronunciación) estorban al escucharlas.
    private static func clean(_ text: String) -> String {
        var text = text.replacingOccurrences(of: "\u{200B}", with: "")
        for pattern in [#"\s*\([^()]*\)"#, #"\s*\([^()]*\)"#, #"\s*\[[^\]]*\]"#] {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func sentences(in text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        for word in text.split(separator: " ") {
            current += current.isEmpty ? word : " \(word)"
            // Un punto tras una o dos letras suele ser una abreviatura ("a. C.", "Dr.").
            guard word.hasSuffix("."), word.count > 3 || word.dropLast().allSatisfy(\.isNumber) else { continue }
            sentences.append(current)
            current = ""
        }
        return current.isEmpty ? sentences : sentences + [current]
    }

    /// Las primeras frases: escuchar un artículo entero cansa.
    static func opening(of text: String) -> String {
        var opening = ""
        for sentence in sentences(in: text) {
            if !opening.isEmpty, opening.count + sentence.count > 320 { break }
            opening += opening.isEmpty ? sentence : " \(sentence)"
        }
        return opening
    }
}
