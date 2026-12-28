/// Postura de la boca para cada vocal, con la que se anima la cara al hablar.
public enum MouthShape: Equatable, Sendable {
    case closed, a, e, i, o, u

    /// Las posturas por las que pasa la boca al decir una palabra.
    public static func shapes(for word: String) -> [MouthShape] {
        var shapes: [MouthShape] = []
        var previous: Character?
        for letter in CommandParser.normalize(word) {
            switch letter {
            case "a": shapes.append(.a)
            case "e": shapes.append(.e)
            case "i", "y": shapes.append(.i)
            case "o": shapes.append(.o)
            // En "que" y "qui" la u no suena.
            case "u" where previous != "q": shapes.append(.u)
            // Las cifras se leen con palabras: basta con que la boca se mueva.
            case _ where letter.isNumber: shapes += [.o, .e]
            default: break
            }
            previous = letter
        }
        return shapes
    }
}
