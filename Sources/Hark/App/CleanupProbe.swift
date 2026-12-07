import Foundation
import HarkCore

/// `Hark --clean "<transcript>" [--clean "<another>"] [--tone code] [--app Cursor] [--model <id>] [--backend apple]`
/// `     [--file transcripts.txt] [--system-file prompt.txt] [--shots-file shots.json] [--user-file user.txt]`
///
/// `--file` reads one transcript per line. `--system-file`, `--shots-file`
/// (a JSON array of [input, output] pairs) and `--user-file` (the user turn,
/// with `{text}` where the transcript goes) replace the built-in prompt, to
/// try a new one without rebuilding.
///
/// `Hark --cases scripts/probes/cleanup.json [--model <id>] [--backend apple] [--tone code] [--repeat 3] [--json results.jsonl]`
/// grades a model on a set of dictations, the way `--commands` does for
/// command mode (see `runCases`). The catalog's quality notes and `typicalMs`
/// come from this.
///
/// Runs transcripts through the cleanup pipeline from a terminal and prints
/// every stage: rules, router decision, the model's raw output, the guard's
/// verdict and the final text. For tuning the prompt and the output guard
/// without dictating.
enum CleanupProbe {
    static var isRequested: Bool {
        ["--clean", "--file", "--cases"].contains(where: CommandLine.arguments.contains)
    }

    static func run() async {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let path = value("--cases") {
            await runCases(path: path, value: value)
            return
        }
        var transcripts = args.indices.filter { args[$0] == "--clean" && $0 + 1 < args.count }.map { args[$0 + 1] }
        if let path = value("--file"), let text = try? String(contentsOfFile: path, encoding: .utf8) {
            transcripts += text.split(separator: "\n").map(String.init).filter { !$0.isEmpty && !$0.hasPrefix("#") }
        }
        let tone = value("--tone").flatMap(Tone.init(rawValue:)) ?? .neutral
        var settings = HarkSettings()
        if let id = value("--model") { settings.mlxModelID = id }
        if value("--backend") == "apple" { settings.llmBackend = .appleFoundation }
        guard let model = CleanupModelFactory.make(for: settings) else { print("no cleanup model available"); return }
        var system = Prompts.cleanupSystem(tone: tone, appName: value("--app"), dictionary: [], snippets: [])
        var examples = Prompts.cleanupExamples
        if let path = value("--system-file"), let text = try? String(contentsOfFile: path, encoding: .utf8) {
            system = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let path = value("--shots-file"), let data = FileManager.default.contents(atPath: path),
           let pairs = try? JSONDecoder().decode([[String]].self, from: data) {
            examples = pairs.filter { $0.count == 2 }.map { CleanupExample($0[0], $0[1]) }
        }

        var wrap: (String) -> String = Prompts.cleanupUser
        if let path = value("--user-file"), let template = try? String(contentsOfFile: path, encoding: .utf8) {
            let t = template.trimmingCharacters(in: .whitespacesAndNewlines)
            wrap = { t.replacingOccurrences(of: "{text}", with: $0) }
        }
        examples = examples.map { CleanupExample(wrap($0.input), $0.output) }

        do { try await model.warmUp() } catch { print("model failed to load: \(error)"); return }
        print("model : \(model.name), tone \(tone.rawValue)")
        for raw in transcripts {
            let ruled = RuleCleaner.preprocess(raw, resolvingCorrections: true)
            let reason = CleanupRouter.reason(for: ruled, tone: tone, minWords: settings.llmMinWords)
            print("\nraw   : \(raw)")
            print("rules : \(ruled)")
            print("router: \(reason.map { "LLM (\($0.rawValue))" } ?? "rules only")")
            let start = CFAbsoluteTimeGetCurrent()
            do {
                let out = try await model.complete(system: system, examples: examples, user: wrap(ruled))
                let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
                let accepted = OutputGuard.accept(input: ruled, output: out)
                print("llm   : \(String(reflecting: out))  [\(ms) ms]")
                let lost = OutputGuard.lostText(input: ruled, output: OutputGuard.strip(out))
                print("guard : \(accepted == nil ? "REJECTED, falling back to rules" + (lost.map { " (lost: \($0))" } ?? "") : "accepted")")
                print("final : \(RuleCleaner.postprocess(accepted ?? ruled, dictionary: [], snippets: [], tone: tone))")
            } catch {
                print("llm   : ERROR \(error)")
            }
        }
    }

    // MARK: - Graded test set

    /// One dictation and what its cleaned text should look like. A case fails
    /// in one of two ways, and they are counted apart:
    ///
    /// - damaged: something the speaker said is gone, or the text was answered
    ///   instead of cleaned. `has` (substrings that must survive, `a|b` for
    ///   either), `maxWords`, `minWords`, and `same` (only punctuation and
    ///   capitalization may change).
    /// - missed: an edit that should have happened didn't, so the text is
    ///   still what was said. `fixed` (substrings the edit produces, like
    ///   "$450"), `not` (what should be gone), `numbered`, `minSentences`.
    struct Case: Decodable {
        var id: String
        var kind: String
        var text: String
        var has: [String]?
        var fixed: [String]?
        var not: [String]?
        var numbered: Int?
        var minSentences: Int?
        var minWords: Int?
        var maxWords: Int?
        var same: Bool?
    }

    /// Runs every case through rules, router, model and guard as the app does
    /// at Full cleanup, and reports per model: how many replies the guard
    /// accepted (a rejected one costs the time and falls back to the rules),
    /// how many final texts pass, miss an edit or are damaged (see `Case`),
    /// and the model's time per dictation (the median of `--repeat` runs each).
    private static func runCases(path: String, value: (String) -> String?) async {
        guard let data = FileManager.default.contents(atPath: path) else { print("can't read \(path)"); return }
        let cases: [Case]
        do { cases = try JSONDecoder().decode([Case].self, from: data) } catch { print("bad cases file: \(error)"); return }
        let tone = value("--tone").flatMap(Tone.init(rawValue:)) ?? .neutral
        let repeats = max(1, value("--repeat").flatMap(Int.init) ?? 1)
        var settings = HarkSettings()
        if let id = value("--model") { settings.mlxModelID = id }
        if value("--backend") == "apple" { settings.llmBackend = .appleFoundation }
        guard let model = CleanupModelFactory.make(for: settings) else { print("no cleanup model available"); return }
        let system = Prompts.cleanupSystem(tone: tone, appName: value("--app"), dictionary: [], snippets: [])

        do { try await model.warmUp() } catch { print("model failed to load: \(error)"); return }
        // One untimed run builds the prompt cache, as the app does at key-down.
        _ = try? await model.complete(system: system, examples: Prompts.cleanupShots, user: Prompts.cleanupUser("ok"))
        print("model : \(model.name), tone \(tone.rawValue), \(repeats) run(s) per case")

        var jsonl = ""
        var times: [Double] = []
        var routed = 0, accepted = 0, passed = 0, missed = 0, damaged = 0, slow = 0
        var byKind: [String: (passed: Int, total: Int)] = [:]
        for c in cases {
            let ruled = RuleCleaner.preprocess(c.text, resolvingCorrections: true)
            let reason = CleanupRouter.reason(for: ruled, tone: tone, minWords: settings.llmMinWords)
            var out: String?
            var runs: [Double] = []
            if reason != nil {
                routed += 1
                for _ in 0..<repeats {
                    let start = CFAbsoluteTimeGetCurrent()
                    out = try? await model.complete(system: system, examples: Prompts.cleanupShots, user: Prompts.cleanupUser(ruled))
                    runs.append(CFAbsoluteTimeGetCurrent() - start)
                }
            }
            let seconds = runs.sorted()[safe: runs.count / 2]
            if let seconds { times.append(seconds) }
            // The app gives the model 4 s, then pastes the rule-cleaned text.
            let timedOut = (seconds ?? 0) > 4
            if timedOut { slow += 1 }
            let kept = timedOut ? nil : out.flatMap { OutputGuard.accept(input: ruled, output: $0) }
            if kept != nil { accepted += 1 }
            let final = RuleCleaner.postprocess(kept ?? ruled, dictionary: [], snippets: [], tone: tone)

            // Typographic quotes shouldn't fail a check written with plain ones.
            let plain = final.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
                .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
            var lost = CommandProbe.checks(
                CommandProbe.Case(id: c.id, instruction: "", selection: c.text, has: c.has,
                                  maxWords: c.maxWords, minWords: c.minWords), plain)
            if c.same == true, words(plain) != words(c.text) { lost.append("words changed") }
            let unedited = CommandProbe.checks(
                CommandProbe.Case(id: c.id, instruction: "", selection: c.text, has: c.fixed, not: c.not,
                                  numbered: c.numbered, minSentences: c.minSentences), plain)
            let grade = !lost.isEmpty ? "damaged" : !unedited.isEmpty ? "missed" : "passed"
            switch grade {
            case "damaged": damaged += 1
            case "missed": missed += 1
            default: passed += 1
            }
            let failed = lost + unedited
            var tally = byKind[c.kind] ?? (0, 0)
            tally.total += 1
            if failed.isEmpty { tally.passed += 1 }
            byKind[c.kind] = tally

            let verdict = reason == nil ? "rules only" : timedOut ? "TIMED OUT" : kept != nil ? "accepted" : "REJECTED"
            print("\n[\(c.id)] \(c.kind), \(RuleCleaner.wordCount(c.text)) words, \(verdict)\(seconds.map { ", \(Int($0 * 1000)) ms" } ?? "")"
                  + (failed.isEmpty ? "" : "  \(grade.uppercased()): " + failed.joined(separator: "; ")))
            print("in    : \(c.text)")
            if ruled != c.text { print("rules : \(ruled)") }
            if let out { print("llm   : \(String(reflecting: out))") }
            print("final : \(final.replacingOccurrences(of: "\n", with: "⏎"))")

            let row: [String: Any] = [
                "id": c.id, "kind": c.kind, "words": RuleCleaner.wordCount(c.text), "text": c.text, "rules": ruled,
                "reason": reason?.rawValue ?? NSNull(), "llm": out ?? NSNull(), "verdict": verdict, "final": final,
                "ms": runs.map { Int($0 * 1000) }, "grade": grade, "failed": failed,
            ]
            if let line = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
               let text = String(data: line, encoding: .utf8) { jsonl += text + "\n" }
        }
        if let path = value("--json") { try? jsonl.write(toFile: path, atomically: true, encoding: .utf8) }

        let sorted = times.sorted()
        func pct(_ p: Double) -> Int { sorted.isEmpty ? 0 : Int(sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] * 1000) }
        print("\n== \(model.name): \(cases.count) cases, \(routed) sent to the model, \(accepted) accepted, \(slow) timed out; "
              + "\(passed) passed, \(missed) missed an edit, \(damaged) damaged; median \(pct(0.5)) ms, p90 \(pct(0.9)) ms, max \(pct(1.0)) ms")
        print("   " + byKind.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.passed)/\($0.value.total)" }.joined(separator: ", "))
    }
}

/// The words alone: lowercased, no punctuation.
private func words(_ text: String) -> [String] {
    text.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }).map(String.init)
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
