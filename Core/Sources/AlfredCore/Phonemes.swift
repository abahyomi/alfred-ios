import Foundation

/// Escribe un texto en español como los fonemas que espera la voz de Alfred, con la notación de eSpeak.
public enum Phonemes {
    /// Los fonemas de una frase cuyos números y símbolos ya están escritos con palabras.
    public static func spanish(_ text: String) -> String {
        var result = ""
        var word = ""
        func finishWord() {
            guard !word.isEmpty else { return }
            let sounds = sounds(of: word, after: result.last)
            if !result.isEmpty, !sounds.isEmpty { result += " " }
            result += sounds
            word = ""
        }
        for character in text.lowercased().precomposedStringWithCanonicalMapping {
            if character.isLetter {
                word.append(character)
                continue
            }
            finishWord()
            // Una pausa: un signo detrás de otro no aporta nada.
            let mark: Character = character == "…" ? "." : character
            if pauses.contains(mark), let last = result.last, !pauses.contains(last) { result.append(mark) }
        }
        finishWord()
        return linked(result)
    }

    private static let pauses: Set<Character> = [".", ",", ";", ":", "?", "!"]

    /// Palabras que se pronuncian sin acento propio.
    private static let weak: Set<String> = [
        "el", "la", "los", "las", "lo", "le", "les", "me", "te", "se", "nos", "os", "mi", "mis", "tu", "tus", "su", "sus",
        "a", "de", "del", "al", "en", "con", "por", "sin", "y", "e", "o", "u", "que", "si", "quien",
    ]
    /// Palabras de dos sílabas con un acento más débil que el resto.
    private static let light: Set<String> = [
        "como", "cuando", "donde", "porque", "para", "sobre", "entre", "hasta", "desde",
    ]
    /// Palabras que no se leen como se escriben.
    private static let exceptions: [String: String] = [
        "méxico": "mˈɛxiko", "mexicano": "mˌexikˈano", "mexicana": "mˌexikˈana", "mexicanos": "mˌexikˈanos",
        "etc": "etθˈeteɾa", "google": "ɡˈuɡəl", "alfred": "alfɾˈed", "muy": "mˈuj", "ser": "sˈer", "whatsapp": "wˈatsap", "iphone": "ˈaɪfon",
        "ipad": "ˈaɪpad", "youtube": "ʝˈutub", "email": "ˈimeɪl", "wifi": "wˈifi", "online": "onlˈaɪn",
    ]

    // MARK: - Palabras

    private static func sounds(of word: String, after previous: Character?) -> String {
        if let known = exceptions[word] { return known }
        // "Rápidamente" conserva el acento de "rápida" y añade otro.
        if word.count > 7, word.hasSuffix("mente") {
            let start = sounds(of: String(word.dropLast(5)), after: previous)
            return start + "mˈente"
        }
        let letters = Array(word)
        let nuclei = nuclei(in: letters)
        guard !nuclei.isEmpty else { return spelled(letters, after: previous) }
        // El acento se busca antes de separar en sílabas los grupos como el de "patria".
        let accented = nuclei[stressedSyllable(letters, nuclei)]
        let syllables = (nuclei + hiatuses(in: letters, nuclei)).sorted()
        let stressed = syllables.firstIndex(of: accented) ?? 0

        var marks: [Int: Character] = [:]
        if light.contains(word) {
            marks[accented] = "ˌ"
        } else if !weak.contains(word) {
            marks[accented] = "ˈ"
            // Las palabras largas llevan acentos débiles, una sílaba sí y otra no, antes del principal.
            for syllable in stride(from: 0, to: stressed - 1, by: 2) { marks[syllables[syllable]] = "ˌ" }
        }
        let result = pronounce(letters, nuclei: Set(syllables), marks: marks, after: previous)
        // La "e" de "gente" o "ciencia" suena más abierta.
        return result.replacingOccurrences(
            of: #"ˈe(?=n[tdθkɡsl][ɾl]?[jw]?[aeiou][^aeiou]*$)"#, with: "ˈɛ", options: .regularExpression)
    }

    private static let letterNames: [Character: String] = [
        "b": "be", "c": "ce", "d": "de", "f": "efe", "g": "ge", "h": "hache", "j": "jota", "k": "ka", "l": "ele",
        "m": "eme", "n": "ene", "ñ": "eñe", "p": "pe", "q": "ku", "r": "erre", "s": "ese", "t": "te", "v": "uve",
        "w": "uve doble", "x": "equis", "y": "i griega", "z": "zeta",
    ]

    /// Una sigla sin vocales, como "PP" o "km", se dice letra a letra.
    private static func spelled(_ letters: [Character], after previous: Character?) -> String {
        var result = ""
        for name in letters.compactMap({ letterNames[$0] }).flatMap({ $0.split(separator: " ") }) {
            let letters = Array(String(name))
            let nuclei = nuclei(in: letters)
            guard let last = nuclei.first else { continue }
            if !result.isEmpty { result += " " }
            result += pronounce(letters, nuclei: Set(nuclei), marks: [last: "ˈ"], after: result.last ?? previous)
        }
        return result
    }

    // MARK: - Sílabas

    private static let plain: [Character: Character] = [
        "á": "a", "é": "e", "í": "i", "ó": "o", "ú": "u", "ü": "u", "à": "a", "è": "e", "ì": "i", "ò": "o", "ù": "u",
        "â": "a", "ê": "e", "î": "i", "ô": "o", "û": "u", "ä": "a", "ë": "e", "ï": "i", "ö": "o", "ã": "a", "õ": "o",
    ]
    private static let accented: Set<Character> = ["á", "é", "í", "ó", "ú"]

    private static func base(_ letter: Character) -> Character { plain[letter] ?? letter }

    /// Si la letra suena como vocal: la "u" de "que" no, la "y" de "rey" sí.
    private static func isVowel(_ letters: [Character], _ index: Int) -> Bool {
        guard letters.indices.contains(index) else { return false }
        let next = index + 1 < letters.count ? base(letters[index + 1]) : nil
        switch letters[index] {
        case "y": return next == nil || !"aeiou".contains(next!)
        case "u" where index > 0:
            let silent = letters[index - 1] == "q" || (letters[index - 1] == "g" && (next == "e" || next == "i"))
            return !(silent && (next == "e" || next == "i"))
        default: return "aeiou".contains(base(letters[index]))
        }
    }

    /// Una "i" o "u" sin tilde, que se une a la vocal de al lado.
    private static func isGlide(_ letter: Character) -> Bool { letter == "i" || letter == "u" || letter == "y" }

    /// La posición de la vocal principal de cada sílaba.
    private static func nuclei(in letters: [Character]) -> [Int] {
        var result: [Int] = []
        var index = 0
        while index < letters.count {
            guard isVowel(letters, index) else {
                index += 1
                continue
            }
            var end = index
            while isVowel(letters, end + 1) { end += 1 }
            var position = index
            while position <= end {
                let current = letters[position]
                if position < end, isGlide(current), !isHiatus(letters, position) {
                    position += 1
                    continue
                }
                result.append(position)
                position += 1
                if position <= end, isHiatus(letters, position - 1) { continue }
                // La "i" de "aire" va con la "a", salvo que empiece la sílaba siguiente.
                if position <= end, isGlide(letters[position]), base(letters[position]) != base(current),
                   position == end || !isGlide(letters[position]) || isGlide(letters[position + 1]) {
                    position += 1
                }
            }
            index = end + 1
        }
        return result
    }

    /// En "construir" y "ruido" la "u" forma su propia sílaba.
    private static func isHiatus(_ letters: [Character], _ index: Int) -> Bool {
        letters[index] == "ü" || (letters[index] == "u" && index > 0 && letters[index - 1] == "r" && letters[index + 1] == "i")
    }

    /// Tras una consonante con "r" o "l", como en "cruel" o "influencia", la "i" y la "u" suenan como vocales plenas.
    private static func hiatuses(in letters: [Character], _ nuclei: [Int]) -> [Int] {
        nuclei.compactMap { nucleus in
            let glide = nucleus - 1
            guard glide > 0, isGlide(letters[glide]), !nuclei.contains(glide), "rl".contains(letters[glide - 1]),
                  glide == 1 || !isVowel(letters, glide - 2) else { return nil }
            return glide
        }
    }

    private static func stressedSyllable(_ letters: [Character], _ nuclei: [Int]) -> Int {
        if let accent = letters.firstIndex(where: accented.contains), let syllable = nuclei.firstIndex(of: accent) {
            return syllable
        }
        let last = letters[letters.count - 1]
        let endsSoftly = "aeiouns".contains(base(last))
        return endsSoftly ? max(0, nuclei.count - 2) : nuclei.count - 1
    }

    // MARK: - Sonidos

    private static func pronounce(
        _ letters: [Character], nuclei: Set<Int>, marks: [Int: Character], after previous: Character?
    ) -> String {
        var result = ""
        var index = 0
        func letter(_ offset: Int) -> Character? {
            letters.indices.contains(index + offset) ? base(letters[index + offset]) : nil
        }
        /// "b", "d" y "g" solo suenan fuertes tras una pausa o una nasal.
        func isStrong() -> Bool {
            guard let last = result.last ?? previous else { return true }
            return pauses.contains(last) || "nmŋɲ".contains(last)
        }
        func isBeforeVowel(_ offset: Int) -> Bool { isVowel(letters, index + offset) }

        while index < letters.count {
            let next = letter(1)
            var used = 1
            if isVowel(letters, index) {
                let vowel = base(letters[index]) == "y" ? "i" : base(letters[index])
                if nuclei.contains(index) {
                    if let mark = marks[index] { result.append(mark) }
                    result.append(vowel)
                } else if nuclei.contains(index + 1) || (isBeforeVowel(1) && !nuclei.contains(index - 1)) {
                    result.append(vowel == "i" ? "j" : "w")
                } else {
                    result.append(vowel == "i" ? "ɪ" : "ʊ")
                }
                index += 1
                continue
            }
            switch letters[index] {
            case "b", "v":
                let closed = next == nil || (!isBeforeVowel(1) && !"lrsdjy".contains(next!))
                result += closed || isStrong() ? "b" : "β"
            case "c":
                if next == "h" {
                    result += "tʃ"
                    used = 2
                } else if next == "k" {
                    result += "k"
                    used = 2
                } else {
                    result += next == "e" || next == "i" ? "θ" : "k"
                }
            case "ç": result += "s"
            case "d":
                let closed = next == nil || (!isBeforeVowel(1) && !"rvhj".contains(next!))
                result += closed || isStrong() ? "d" : "ð"
            case "g":
                if (next == "e" || next == "i") {
                    result += "x"
                } else if index == 0, next == "n" {
                    break
                } else {
                    let closed = next == nil || (letters[index + 1] != "u" && !isBeforeVowel(1) && !"lr".contains(next!))
                    result += closed || isStrong() ? "ɡ" : "ɣ"
                }
            case "h", "u": break
            case "j": result += "x"
            case "l":
                if next == "l" {
                    result += index + 2 < letters.count ? "ʎ" : "l"
                    used = 2
                } else {
                    result += "l"
                }
            case "ñ": result += "ɲ"
            case "p":
                if next == "h" {
                    result += "f"
                    used = 2
                } else if index > 0 || (next != "s" && next != "t") {
                    result += next == "t" ? "pː" : "p"
                }
            case "q": result += "k"
            case "r":
                if next == "r" {
                    result += "r"
                    used = 2
                } else {
                    let strong = index == 0 || "nls".contains(letters[index - 1])
                    result += strong ? "r" : "ɾ"
                }
            case "s":
                if next == "h" {
                    result += "ʃ"
                    used = 2
                } else {
                    result += "s"
                }
            case "x": result += index == 0 ? "s" : "ks"
            case "y":
                if result.last == "n" {
                    result.removeLast()
                    result += "ɲ"
                } else {
                    result += "ʝ"
                }
            case "z": result += "θ"
            case let other where other.isASCII: result.append(other)
            default: break
            }
            // Las letras dobles de "cannes" o "matt" suenan una vez.
            if used == 1, next == letters[index], next != "c", next != "n" { used = 2 }
            index += used
        }
        return result
    }

    /// Ajusta los sonidos que dependen del siguiente, también entre palabras: "un vaso" se dice "um baso".
    private static func linked(_ sounds: String) -> String {
        var result = sounds
        for (pattern, replacement) in [
            (#"n(?= ?[bp])"#, "m"), (#"n(?=f[ɾl])"#, "m"), (#"n(?= ?[ɡx])"#, "ŋ"),
        ] {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return result
    }
}
