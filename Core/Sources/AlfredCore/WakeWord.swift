import Foundation

/// Busca el nombre del asistente en lo que se va oyendo.
public enum WakeWord {
    /// Formas en que el reconocimiento de voz suele escribir el nombre.
    private static let names: Set = ["alfred", "alfredo", "alfre", "alfret"]

    /// Lo dicho después del nombre, o nil si no se ha dicho.
    public static func command(in transcript: String) -> String? {
        let words = CommandParser.words(in: transcript)
        for index in words.indices {
            if names.contains(words[index].key) { return rest(of: words, after: index) }
            if words[index].key == "al", index + 1 < words.count, words[index + 1].key == "fred" {
                return rest(of: words, after: index + 1)
            }
        }
        return nil
    }

    private static func rest(of words: [CommandParser.Word], after index: Int) -> String {
        words[(index + 1)...].map(\.raw).joined(separator: " ")
    }
}
