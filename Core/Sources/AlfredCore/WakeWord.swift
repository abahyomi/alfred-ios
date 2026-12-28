import Foundation

/// Busca el nombre del asistente en lo que se va oyendo.
public enum WakeWord {
    /// Formas en que el reconocimiento de voz suele escribir el nombre.
    private static let names: Set = ["alfred", "alfredo", "alfre", "alfret"]

    /// Lo dicho después del nombre, o nil si no se ha dicho.
    public static func command(in transcript: String) -> String? {
        let words = CommandParser.words(in: transcript)
        for index in words.indices {
            let isSplit = words[index].key == "al" && index + 1 < words.count && words[index + 1].key == "fred"
            guard isSplit || names.contains(words[index].key) else { continue }
            let command = rest(of: words, after: isSplit ? index + 1 : index)
            // "¿Cómo estás, Alfred?" lo dice todo antes del nombre.
            return command.isEmpty ? greeting(before: index, in: words) : command
        }
        // "Buenos días" también le llama, aunque no se diga el nombre.
        return words.indices.dropLast().first { index in
            salutations.contains([words[index].key, words[index + 1].key])
        }.map { rest(of: words, after: $0 - 1) }
    }

    private static let salutations: Set = [["buenos", "dias"], ["buenas", "tardes"], ["buenas", "noches"]]

    /// El saludo que va justo delante del nombre, o vacío si no hay.
    private static func greeting(before end: Int, in words: [CommandParser.Word]) -> String {
        for start in max(0, end - 6)..<end {
            let phrase = words[start..<end]
            if CommandParser.isGreeting(phrase.map(\.key)) { return phrase.map(\.raw).joined(separator: " ") }
        }
        return ""
    }

    private static func rest(of words: [CommandParser.Word], after index: Int) -> String {
        words[(index + 1)...].map(\.raw).joined(separator: " ")
    }
}
