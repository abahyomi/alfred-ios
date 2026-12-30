import AlfredCore
import Foundation

// Equivale a evaluar.js, pero con las reglas y el motor del iPhone.
struct Case: Decodable {
    let kind: String
    let said: String
    var context: String?
}

let accepted: [String: [String]] = [
    "events": ["events", "summary", "find"], "tasks": ["tasks", "summary"], "summary": ["summary", "events", "tasks", "advice"], "stop": ["stop", "thanks"],
    "unable": ["unable", "cannotWrite"], "chat": ["chat", "greeting"], "change": ["edit"],
]
let arguments = CommandLine.arguments
let model = URL(fileURLWithPath: arguments[1])
let folder = URL(fileURLWithPath: arguments[2])
let instructions = try Data(contentsOf: URL(fileURLWithPath: arguments[3]))
let now = ISO8601DateFormatter().date(from: "2026-12-29T10:00:00Z")!

func name(_ value: some Any) -> String { String("\(value)".prefix { $0 != "(" }) }
func notice(_ text: String) { print("::notice::\(text)") }
func seconds(_ since: Date) -> String { String(format: "%.1f s", -since.timeIntervalSinceNow) }

let engine = MindEngine()
var start = Date()
await engine.prepare(model, fixed: MindRequest(phrase: "hola", context: "", facts: "", instructions: instructions)!.fixed)
var summary = ["leer las instrucciones \(seconds(start))"]
await engine.close()
start = Date()
await engine.prepare(model, fixed: MindRequest(phrase: "hola", context: "", facts: "", instructions: instructions)!.fixed)
summary.append("volver a abrir \(seconds(start))")

for set in ["conversaciones", "nuevas", "frases"] {
    let data = try Data(contentsOf: folder.appending(path: "\(set).json"))
    let cases = try (try? JSONDecoder().decode([Case].self, from: data))
        ?? JSONDecoder().decode([String: [String]].self, from: data).flatMap { kind, all in all.map { Case(kind: kind, said: $0) } }
    var good = 0
    var times: [Double] = []
    var failures: [String] = []
    for each in cases {
        let parser = CommandParser(now: now)
        let context = each.context ?? ""
        let command = parser.parse(each.said)
        var kinds = [name(command)]
        var reply: String?
        if Lessons().request(in: each.said) != nil {
            kinds = ["fact"]
        } else if !parser.isCertain(command, for: each.said) {
            let begin = Date()
            reply = await engine.respond(to: MindRequest(phrase: each.said, context: context, facts: "", instructions: instructions)!, with: model)
            times.append(-begin.timeIntervalSinceNow)
            if let reply, let actions = MindRequest.actions(in: reply) {
                switch MeaningAction.meaning(of: actions, text: each.said, context: context) {
                case .requests(let sentences): kinds = sentences.map { name(parser.parse($0)) }
                case let other: kinds = [name(other)]
                }
            } else {
                kinds = ["nada"]
            }
        }
        if kinds.contains(where: (accepted[each.kind] ?? [each.kind]).contains) { good += 1 } else { failures.append("\(each.said) -> \(kinds) \(reply ?? "sin respuesta")") }
    }
    times.sort()
    summary.append("\(set) \(good)/\(cases.count), mediana \(String(format: "%.1f", times[times.count / 2])) s, peor \(String(format: "%.1f", times.last!)) s")
    if set != "nuevas" { notice(failures.prefix(9).joined(separator: "%0A")) }
}
for (system, prompt) in [("Eres Alfred, un asistente personal de voz. Sigue la conversación con brevedad, en español.", "La persona dice: Hoy ha sido un día horrible")] {
    start = Date()
    let reply = await engine.respond(to: MindRequest(system: system, prompt: prompt), with: model)
    summary.append("charla en \(seconds(start)): \(reply ?? "sin respuesta")")
}
notice("Motor del iPhone: \(summary.joined(separator: "; "))".replacingOccurrences(of: "\n", with: " "))
