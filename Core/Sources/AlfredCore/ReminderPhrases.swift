import Foundation

/// Las muchas maneras de pedir un recordatorio: "recuérdame", "avísame", "que no se me olvide", "ponme un aviso para"...
enum ReminderPhrases {
    typealias Word = CommandParser.Word

    private static let verbs: Set = [
        "recuerdame", "recuerdamelo", "recordarme", "recuerda", "recuerdes", "recuerdas", "recordar", "recuerdeme", "recuerde",
        "acuerdame", "acuerdate", "acordarme", "avisame", "avisarme", "avisa", "avises", "avisas",
        "apunta", "apuntame", "apuntar", "apuntarme", "apuntes", "apuntas", "anota", "anotame", "anotar", "anotarme", "anotes",
        "anade", "anademe", "anadir", "agrega", "agregame", "agregar", "agendame", "agendar",
    ]
    private static let makers: Set = [
        "crea", "creame", "crear", "crees", "pon", "ponme", "poner", "ponerme", "pongas", "haz", "hazme", "hacer", "hacerme", "hagas",
        "anade", "anademe", "anadir", "agrega", "agregame", "agregar", "programa", "programame", "programar",
        "guarda", "guardame", "guardar", "apunta", "apuntame", "anota", "anotame", "quiero", "necesito", "dame",
    ]
    private static let nouns: Set = ["recordatorio", "tarea", "aviso", "nota", "alarma", "alerta", "notificacion"]
    private static let sentences: [[String]] = [
        ["que", "no", "se", "me", "olvide"], ["no", "se", "me", "olvide"], ["no", "se", "me", "puede", "olvidar"],
        ["no", "me", "dejes", "olvidar"], ["no", "dejes", "que", "se", "me", "olvide"], ["no", "dejes", "que", "olvide"],
        ["no", "me", "quiero", "olvidar"], ["no", "quiero", "olvidarme"], ["no", "quiero", "olvidar"], ["que", "no", "olvide"],
        ["que", "no", "me", "olvide"], ["no", "me", "puedo", "olvidar"], ["no", "puedo", "olvidarme"],
        ["dame", "un", "toque"], ["mandame", "un", "aviso"], ["mandame", "una", "notificacion"], ["enviame", "una", "notificacion"],
    ]
    /// Lo que puede ir antes de la petición sin cambiarla.
    private static let courtesies: Set = [
        "puedes", "podrias", "podras", "puede", "me", "te", "quiero", "quisiera", "quería", "queria", "necesito", "gustaria",
        "que", "por", "favor", "porfa", "porfavor", "oye", "mira", "vale", "bueno", "pues", "y", "tambien", "ademas", "a", "ver",
        "entonces", "hola", "pido", "si", "ok", "perfecto", "ahora", "alfred", "alfredo", "genial", "eh", "tienes", "acuerdo", "de",
    ]

    /// Separa la petición del recado. Devuelve nil si la frase no pide un recordatorio.
    static func errand(in words: [Word], isDate: ([Word]) -> Bool) -> [Word]? {
        let keys = words.map(\.key)
        guard let request = request(in: keys) else { return obligation(in: words) }

        // "Mañana a las cinco recuérdame...": la fecha también puede ir delante.
        var before = Array(words[..<request.lowerBound])
        while let first = before.first, courtesies.contains(first.key) { before.removeFirst() }
        while let last = before.last, courtesies.contains(last.key) { before.removeLast() }
        guard before.isEmpty || isDate(before) else { return nil }

        var errand = Array(words[request.upperBound...])
        while let last = errand.last, ["porfa", "gracias", "vale", "alfred", "favor"].contains(last.key) {
            errand.removeLast()
            if last.key == "favor", errand.last?.key == "por" { errand.removeLast() }
        }
        // "Recuérdame qué tengo hoy" y "recuérdame mis tareas" preguntan.
        let questions: Set = ["qué", "cuál", "cuáles", "cuándo", "dónde", "cuánto", "cuántos", "cuántas", "quién", "cómo", "mis"]
        if let first = errand.first, questions.contains(first.raw.lowercased()) { return nil }
        return errand + before
    }

    /// Si lo pide con todas las letras: "recuérdame", y no "tengo que".
    static func asks(_ words: [Word]) -> Bool { request(in: simplify(words).map(\.key)) != nil }

    /// Dónde está la petición: "recuérdame", "crea un recordatorio", "que no se me olvide".
    private static func request(in keys: [String]) -> Range<Int>? {
        for start in keys.indices {
            if let sentence = sentences.first(where: { keys[start...].starts(with: $0) }) {
                return start..<(start + sentence.count)
            }
            var end = start
            if makers.contains(keys[start]) { end += 1 }
            let hasMaker = end > start
            while end < keys.count, ["un", "una", "otro", "otra", "nuevo", "nueva"].contains(keys[end]) { end += 1 }
            if end < keys.count, nouns.contains(keys[end]), hasMaker || ["nuevo", "nueva", "otro", "otra"].contains(keys[start]) {
                return start..<(end + 1)
            }
            if verbs.contains(keys[start]) {
                // "¿Recuerdas...?" solo es una petición si lleva "me".
                let needsMe = ["recuerdas", "avisas", "recordar", "recuerde"].contains(keys[start])
                if needsMe, start == 0 || !keys[..<start].contains("me") { continue }
                // "Recuérdame crear un recordatorio de..." repite la petición.
                return start..<(start + 1)
            }
        }
        return nil
    }

    /// "Tengo que llamar a Ana mañana" también es algo que recordar; "¿tengo que hacer algo mañana?" es una pregunta.
    private static func obligation(in words: [Word]) -> [Word]? {
        var words = words[...]
        while let first = words.first, courtesies.contains(first.key), first.key != "que" { words.removeFirst() }
        let keys = words.map(\.key)
        guard keys.starts(with: ["tengo", "que"]) || keys.starts(with: ["debo"]) || keys.starts(with: ["hay", "que"]) else { return nil }
        let rest = Array(words.dropFirst(keys[0] == "debo" ? 1 : 2))
        guard rest.count > 1, let verb = rest.first?.key, verb != "hacer" || !["algo", "hoy", "manana", "el", "esta"].contains(rest[1].key),
              ["ar", "er", "ir", "rse", "rme", "rle", "rlo", "rla"].contains(where: verb.hasSuffix) else { return nil }
        return rest
    }

    /// Deja las horas y los días en las pocas formas que entiende el resto.
    static func simplify(_ words: [Word]) -> [Word] {
        var text = " " + words.map(\.raw).joined(separator: " ") + " "
        for (pattern, replacement) in rules {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        return CommandParser.words(in: text)
    }

    private static let rules: [(String, String)] = {
        let units = ["un[oa]?", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve"]
        var rules: [(String, String)] = []
        for (tens, value) in [("treinta", 3), ("cuarenta", 4), ("cincuenta", 5)] {
            for (index, unit) in units.enumerated() { rules.append((#"\b\#(tens) y \#(unit)\b"#, "\(value)\(index + 1)")) }
        }
        return rules + [
            (#"\brecuerda me\b|\brecuerdan me\b|\brecuerde me\b"#, "recuérdame"), (#"\bav[ií]sa me\b"#, "avísame"),
            (#"\bmedio d[ií]a\b"#, "mediodía"), (#"\bdel mediod[ií]a\b"#, "de la tarde"),
            (#"(\d) ?p\.? ?m\b\.?"#, "$1 de la tarde"), (#"(\d) ?a\.? ?m\b\.?"#, "$1 de la mañana"),
            (#"(\d) ?h(?:oras)?\b(?= )"#, "$1 h"), (#"\ba las (\d{1,2}(?::\d{2})?) h\b"#, "a las $1"),
            (#"\b(en|de) (\d+) h\b"#, "$1 $2 horas"), (#"(\d)min\b"#, "$1 minutos"),
            (#"\bmin\b|\bminutitos?\b"#, "minutos"),
            (#"\b(?:a eso de|sobre|hacia|a partir de|para|antes de) (las|la una)\b(?= [\d\p{L}])"#, "a $1"),
            (#"\ba la (mañana|tarde|noche)\b"#, "por la $1"), (#"\bde (mañana|hoy) (?:en|por) la\b"#, "$1 por la"),
            (#"\ba primera hora\b|\btempran(?:o|ito)\b|\bcuando me levante\b"#, "por la mañana"),
            (#"\ba última hora\b"#, "por la noche"), (#"\bhoy por la (tarde|noche)\b"#, "esta $1"),
            (#"\bmañana (tarde|noche)\b"#, "mañana por la $1"),
            (#"\btres cuartos de hora\b"#, "45 minutos"), (#"\b(?:un )?cuarto de hora\b"#, "15 minutos"),
            (#"\buna hora y media\b"#, "90 minutos"), (#"\bhora y media\b"#, "90 minutos"), (#"\bdos horas y media\b"#, "150 minutos"),
            (#"\bun par de (minutos|horas|días)\b"#, "2 $1"), (#"\bun momento\b|\bun momentito\b"#, "un ratito"),
            (#"\b(?:el )?próximo (lunes|martes|miércoles|jueves|viernes|sábado|domingo)\b"#, "el $1"),
            (#"\b(lunes|martes|miércoles|jueves|viernes|sábado|domingo) (?:que viene|próximo)\b"#, "$1"),
            (#"\b(?:la semana que viene|la próxima semana|dentro de una semana|en una semana)\b"#, "en 7 días"),
        ]
    }()
}
