import Foundation
import HarkCore

/// `Hark --command "<instruction>" [--selection "<text>"] [--model <id>] [--backend apple]`
/// `Hark --commands scripts/probes/commands.json [--only id,id] [--json results.jsonl]`
/// `     [--system-file prompt.txt] [--user-file user.txt] [--user-nosel-file user.txt] [--shots-file shots.json]`
/// `     [--max-tokens N|legacy] [--no-retry] [--guard strip] [--think]`
///
/// Runs spoken edit instructions through the command-mode pipeline from a
/// terminal, the way CleanupProbe does for cleanup: the model's raw output,
/// the guard's verdict, the retry if there was one, and the final text.
/// Without `--model` or `--backend` it uses the model the app picks for
/// commands with default settings (`CommandModelChoice`).
///
/// `--commands` reads a JSON array of cases: `{"id", "instruction",
/// "selection" (or null), ...checks}`. The checks are rough hints for reading
/// the results, not a grade (`has`: substrings that must appear, `a|b` for
/// either; `not`: substrings that must not; `shorter`, `longer`, `bullets`,
/// `numbered`, `maxLines`, `maxWords`, `minWords`, `minSentences`,
/// `maxSentences`, `minQuestions`).
///
/// The overrides replace parts of the prompt to try a variant without
/// rebuilding: `--system-file` the system prompt, `--user-file` the user turn
/// with `{instruction}` and `{selection}` placeholders (`--user-nosel-file`
/// when nothing is selected), `--shots-file` a JSON array of
/// [instruction, selection or "", output] examples (`none` for no examples).
/// `--guard strip` and `--no-retry` turn off `CommandGuard` and the retry,
/// `--max-tokens legacy` sizes the reply like cleanup does: together with the
/// pre-tuning prompt files they reproduce command mode as it first shipped.
/// `--think` lets Qwen3 reason before answering.
enum CommandProbe {
    static var isRequested: Bool { CommandLine.arguments.contains("--command") || CommandLine.arguments.contains("--commands") }

    struct Case: Decodable {
        var id: String
        var instruction: String
        var selection: String?
        var has: [String]?
        var not: [String]?
        var shorter: Bool?
        var longer: Bool?
        var bullets: Int?
        var numbered: Int?
        var maxLines: Int?
        var maxWords: Int?
        var minWords: Int?
        var minSentences: Int?
        var maxSentences: Int?
        var minQuestions: Int?
    }

    static func run() async {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        func file(_ flag: String) -> String? {
            value(flag).flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var cases: [Case] = []
        if let instruction = value("--command") {
            cases.append(Case(id: "cli", instruction: instruction, selection: value("--selection")))
        }
        if let path = value("--commands") {
            guard let data = FileManager.default.contents(atPath: path) else { print("can't read \(path)"); return }
            do { cases += try JSONDecoder().decode([Case].self, from: data) } catch { print("bad cases file: \(error)"); return }
        }
        if let only = value("--only") {
            let ids = Set(only.split(separator: ",").map(String.init))
            cases = cases.filter { ids.contains($0.id) }
        }

        var settings = HarkSettings()
        if let id = value("--model") { settings.mlxModelID = id }
        if value("--backend") == "apple" { settings.llmBackend = .appleFoundation }
        // Without --model or --backend: the model the app would pick for commands.
        let explicit = value("--model") != nil || value("--backend") != nil
        guard let model = explicit ? CleanupModelFactory.make(for: settings)
                : CleanupModelFactory.make(CleanupModelFactory.commandChoice(for: settings)) else {
            print("no model available"); return
        }

        var prompt = CommandRunner.Prompt.standard(for: model)
        if let text = file("--system-file") { prompt.system = text }
        if let template = file("--user-file") {
            let nosel = file("--user-nosel-file")
            prompt.user = { instruction, selection in
                if let selection, !selection.isEmpty {
                    return template.replacingOccurrences(of: "{instruction}", with: instruction)
                        .replacingOccurrences(of: "{selection}", with: selection)
                }
                return (nosel ?? template).replacingOccurrences(of: "{instruction}", with: instruction)
                    .replacingOccurrences(of: "{selection}", with: "")
            }
        }
        if let path = value("--shots-file"), path != "none" {
            guard let data = FileManager.default.contents(atPath: path),
                  let rows = try? JSONDecoder().decode([[String]].self, from: data) else { print("bad shots file"); return }
            prompt.examples = rows.filter { $0.count == 3 }.map { CommandExample($0[0], $0[1].isEmpty ? nil : $0[1], $0[2]) }
        }
        if args.contains("--think") {
            prompt.thinking = true
            prompt.maxTokens = { Prompts.commandMaxTokens(instruction: $0, selection: $1, thinking: true) }
        }
        if let budget = value("--max-tokens") { prompt.maxTokens = budget == "legacy" ? { _, _ in nil } : { _, _ in Int(budget) } }
        if args.contains("--no-retry") { prompt.retry = false }
        if let t = value("--retry-temp").flatMap(Float.init) { prompt.retryTemperature = t }
        if value("--guard") == "strip" { prompt.guardOutput = false }
        if let path = value("--shots-file"), path == "none" { prompt.examples = [] }

        do { try await model.warmUp() } catch { print("model failed to load: \(error)"); return }
        // One untimed run so the first case doesn't pay for building the prompt cache.
        _ = await CommandRunner.run(model: model, instruction: "Make it shorter.", selection: "This is a test.", prompt: prompt)
        print("model : \(model.name)")

        var jsonl = ""
        var times: [Double] = []
        var hintFails = 0, edited = 0
        for c in cases {
            let result = await CommandRunner.run(model: model, instruction: c.instruction, selection: c.selection, prompt: prompt)
            times.append(result.seconds)
            let failed = checks(c, result.text)
            if !failed.isEmpty { hintFails += 1 }
            if case .edited = result.outcome { edited += 1 }

            print("\n[\(c.id)] \(c.instruction)")
            if let s = c.selection { print("sel   : \(s.replacingOccurrences(of: "\n", with: "⏎"))") }
            for (i, attempt) in result.attempts.enumerated() {
                print("llm\(i + 1)  : \(String(reflecting: attempt.raw))")
                print("guard : \(attempt.rejection.map { "REJECTED (\($0.rawValue))" } ?? "accepted")")
            }
            print("final : \(result.text.replacingOccurrences(of: "\n", with: "⏎"))")
            print("result: \(result.outcome.label), \(Int(result.seconds * 1000)) ms" + (failed.isEmpty ? "" : "  HINTS FAILED: " + failed.joined(separator: "; ")))

            let row: [String: Any] = [
                "id": c.id, "instruction": c.instruction, "selection": c.selection ?? NSNull(), "output": result.text,
                "raw": result.attempts.map(\.raw), "outcome": result.outcome.label, "ms": Int(result.seconds * 1000),
                "hintsFailed": failed,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
               let line = String(data: data, encoding: .utf8) { jsonl += line + "\n" }
        }
        if let out = value("--json") { try? jsonl.write(toFile: out, atomically: true, encoding: .utf8) }

        let sorted = times.sorted()
        func pct(_ p: Double) -> Int { sorted.isEmpty ? 0 : Int(sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] * 1000) }
        print("\n== \(model.name): \(cases.count) cases, \(edited) edited, \(cases.count - hintFails) passed the hints; median \(pct(0.5)) ms, p90 \(pct(0.9)) ms, max \(pct(1.0)) ms")
    }

    /// The case's hints that the output fails.
    static func checks(_ c: Case, _ out: String) -> [String] {
        var failed: [String] = []
        let lower = out.lowercased()
        for h in c.has ?? [] where !h.split(separator: "|").contains(where: { lower.contains($0.lowercased()) }) {
            failed.append("missing \"\(h)\"")
        }
        for n in c.not ?? [] where lower.contains(n.lowercased()) { failed.append("contains \"\(n)\"") }
        let outWords = RuleCleaner.wordCount(out)
        let inWords = RuleCleaner.wordCount(c.selection ?? "")
        if c.shorter == true, outWords >= inWords { failed.append("not shorter") }
        if c.longer == true, outWords <= inWords { failed.append("not longer") }
        if let n = c.maxWords, outWords > n { failed.append("\(outWords) words > \(n)") }
        if let n = c.minWords, outWords < n { failed.append("\(outWords) words < \(n)") }
        let lines = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let n = c.bullets, lines.filter({ $0.hasPrefix("-") || $0.hasPrefix("*") || $0.hasPrefix("•") }).count < n {
            failed.append("fewer than \(n) bullets")
        }
        if let n = c.numbered, lines.filter({ $0.range(of: #"^\d+[.)]"#, options: .regularExpression) != nil }).count < n {
            failed.append("fewer than \(n) numbered lines")
        }
        if let n = c.maxLines, lines.count > n { failed.append("\(lines.count) lines > \(n)") }
        let sentences = out.split(whereSeparator: { ".?!".contains($0) })
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        if let n = c.minSentences, sentences < n { failed.append("\(sentences) sentences < \(n)") }
        if let n = c.maxSentences, sentences > n { failed.append("\(sentences) sentences > \(n)") }
        if let n = c.minQuestions, out.filter({ $0 == "?" }).count < n { failed.append("fewer than \(n) questions") }
        return failed
    }
}
