import Foundation

/// Corrige lo que el oído propio de Alfred suele confundir, sobre todo su nombre. Es el mismo que Windows/core/hearing.js.
public enum Hearing {
    private static let rules: [(NSRegularExpression, String)] = [
        (#"\b(?:al|a|el) fred[ao]?\b"#, "Alfred"),
        (#"\b(?:afred|elfred|alfret|alfre|alfreds|arfred|olfred)[ao]?\b"#, "Alfred"),
        (#"^((?:oye|hola|eh|hey|buenas),? )?(?:fred[ao]?|al ser|el ser)\b"#, "$1Alfred"),
        (#"\b(oye|hola|hey|buenos días|buenas tardes|buenas noches),? fred[ao]?\b"#, "$1 Alfred"),
        (#"\btiempo hacen (las|los|el|la)\b"#, "tiempo hace en $1"),
        (#"^dales? gracias\b"#, "vale gracias"),
    ].map { (try! NSRegularExpression(pattern: $0.0, options: .caseInsensitive), $0.1) }

    public static func correct(_ text: String) -> String {
        rules.reduce(text.trimmingCharacters(in: .whitespacesAndNewlines)) { text, rule in
            rule.0.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.1)
        }
    }
}
