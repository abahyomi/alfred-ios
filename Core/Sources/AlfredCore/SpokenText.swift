import Foundation

/// Prepara un texto para leerlo en voz alta: la voz propia de Alfred no sabe leer cifras ni símbolos.
public enum SpokenText {
    /// Las frases que hay que decir, ya escritas con palabras.
    public static func sentences(in text: String) -> [String] {
        var sentences: [String] = []
        let words = text.split(whereSeparator: \.isWhitespace)
        var current: [Substring] = []
        for (index, word) in words.enumerated() {
            current.append(word)
            let endsSentence = word.last.map { ".!?…:;".contains($0) } ?? false
            // "Hecho." solo suena cortado: se une a la frase siguiente.
            if (endsSentence && current.count > 2) || current.count >= 40 || index == words.count - 1 {
                sentences.append(spell(current.joined(separator: " ")))
                current = []
            }
        }
        return sentences.filter { $0.contains(where: \.isLetter) }
    }

    static func spell(_ text: String) -> String {
        var text = text
        for (symbol, words) in [("«", ""), ("»", ""), ("\"", ""), ("“", ""), ("”", ""), ("*", ""), ("%", " por ciento"),
                                ("€", " euros"), ("$", " dólares"), ("°C", " grados"), ("º", " "), ("°", " grados"),
                                ("&", " y "), (" km/h", " kilómetros por hora"), ("(", ", "), (")", ",")] {
            text = text.replacingOccurrences(of: symbol, with: words)
        }
        for (unit, words) in [("km", "kilómetros"), ("kg", "kilos"), ("cm", "centímetros"), ("mm", "milímetros"), ("m", "metros")] {
            text = replace(#"(\d) ?\#(unit)\b"#, in: text) { "\($0[1]) \(words)" }
        }
        text = replace(#"\b(?:(a )?las? )?(\d{1,2}):(\d{2})\b"#, in: text) { match in
            guard let hour = Int(match[2]), let minute = Int(match[3]), hour < 24, minute < 60 else { return match[0] }
            return match[1] + time(hour: hour, minute: minute)
        }
        // Los siglos y los reyes: "siglo XVI", "Alfonso XII".
        text = replace(#"\b(?:[IVX]{2,}|(?<=siglo )[IVX])\b"#, in: text) { roman($0[0]).map(String.init) ?? $0[0] }
        // Miles con punto (1.250) y decimales con coma o punto (3,5).
        text = replace(#"\b\d{1,3}(?:\.\d{3})+\b"#, in: text) { $0[0].replacingOccurrences(of: ".", with: "") }
        text = replace(#"\b(\d+)[.,](\d+)\b"#, in: text) { match in
            "\(number(match[1])) coma \(match[2].hasPrefix("0") ? match[2].map { number(String($0)) }.joined(separator: " ") : number(match[2]))"
        }
        text = replace(#"-(\d)"#, in: text) { "menos \($0[1])" }
        text = replace(#"\b(\d+)\b(?: (\p{L}+))?"#, in: text) { match in
            let next = match[2]
            guard !next.isEmpty else { return number(match[1]) }
            return "\(agree(number(match[1]), with: next)) \(next)"
        }
        return replace(#"\s+([,.;:])|\s{2,}"#, in: text) { $0[1].isEmpty ? " " : $0[1] }
            .trimmingCharacters(in: .whitespaces)
    }

    private static func time(hour: Int, minute: Int) -> String {
        let shown = minute > 30 ? hour + 1 : hour
        let twelve = (shown + 11) % 12 + 1
        let article = twelve == 1 ? "la una" : "las \(number(String(twelve)))"
        let minutes = switch minute {
        case 0: ""
        case 15: " y cuarto"
        case 30: " y media"
        case 45: " menos cuarto"
        case 31...: " menos \(number(String(60 - minute)))"
        default: " y \(number(String(minute)))"
        }
        let part = switch hour {
        case 0..<6: "de la madrugada"
        case 6..<12: "de la mañana"
        case 12: "del mediodía"
        case 13..<21: "de la tarde"
        default: "de la noche"
        }
        return "\(article)\(minutes) \(part)"
    }

    private static func roman(_ text: String) -> Int? {
        guard text.range(of: "^X{0,3}(IX|IV|V?I{0,3})$", options: .regularExpression) != nil else { return nil }
        let values = text.map { $0 == "X" ? 10 : $0 == "V" ? 5 : 1 }
        return values.indices.reduce(0) { total, index in
            let isSubtracted = index + 1 < values.count && values[index] < values[index + 1]
            return total + (isSubtracted ? -values[index] : values[index])
        }
    }

    private static func number(_ digits: String) -> String {
        guard let value = Int(digits), digits.count < 13 else { return digits }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.numberStyle = .spellOut
        return formatter.string(from: NSNumber(value: value)) ?? digits
    }

    /// "veintiuno" pasa a "veintiún grados" o "veintiuna tareas".
    private static func agree(_ number: String, with noun: String) -> String {
        guard number.hasSuffix("uno") else { return number }
        let connectors: Set = ["de", "del", "y", "a", "en", "por", "con", "es", "coma", "que"]
        if connectors.contains(noun.lowercased()) { return number }
        if noun.hasSuffix("a") || noun.hasSuffix("as") { return number.dropLast() + "a" }
        return number.hasSuffix("veintiuno") ? number.dropLast(3) + "ún" : String(number.dropLast())
    }

    /// Sustituye cada coincidencia; los grupos que faltan llegan vacíos.
    private static func replace(_ pattern: String, in text: String, with transform: ([String]) -> String) -> String {
        let regex = try! NSRegularExpression(pattern: pattern)
        let source = text as NSString
        var result = ""
        var position = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let groups = (0..<match.numberOfRanges).map { index in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            result += source.substring(with: NSRange(location: position, length: match.range.location - position))
            result += transform(groups)
            position = match.range.location + match.range.length
        }
        return result + source.substring(from: position)
    }
}
