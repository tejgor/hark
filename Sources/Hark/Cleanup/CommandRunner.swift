import Foundation
import HarkCore
import NaturalLanguage

/// Command mode: applies a spoken instruction to the selected text (or writes
/// from the instruction alone) with the local model. Shared by
/// `DictationController` and `Hark --command` (CommandProbe).
enum CommandRunner {
    /// Everything about how a command is put to the model. `standard` is what
    /// the app uses; the probe swaps parts out to try variants.
    struct Prompt {
        var system: String
        var user: (_ instruction: String, _ selection: String?) -> String
        var examples: [CommandExample]
        var maxTokens: (_ instruction: String, _ selection: String?) -> Int?
        /// Ask once more, with a nudge, when the guard rejects the first reply.
        var retry: Bool
        /// Run replies through `CommandGuard`; off means strip and accept anything non-empty.
        var guardOutput: Bool
        var thinking: Bool
        var retryTemperature: Float = 0.7

        /// MLX models get the tuned prompt and the worked examples. Apple's
        /// model gets a plain prompt and no examples (`Prompts.appleCommandSystem`):
        /// it sees examples only as text inside its instructions, and copied
        /// from them (a declined meeting came back with the excuse from the
        /// "shorter" example; a request inside the selection got carried out).
        static func standard(for model: CleanupModel) -> Prompt {
            let apple = model.id == ModelCatalog.appleCleanupID
            return Prompt(system: apple ? Prompts.appleCommandSystem : Prompts.commandSystem,
                   user: apple ? { Prompts.appleCommandUser(instruction: $0, selection: $1) }
                               : { Prompts.commandUser(instruction: $0, selection: $1) },
                   examples: apple ? [] : Prompts.commandExamples,
                   maxTokens: { Prompts.commandMaxTokens(instruction: $0, selection: $1, thinking: false) },
                   retry: true,
                   guardOutput: true,
                   thinking: false)
        }

        func shots() -> [CleanupExample] {
            examples.map { CleanupExample(user($0.instruction, $0.selection), $0.output) }
        }
    }

    struct Attempt {
        let raw: String
        let rejection: CommandGuard.Rejection?
    }

    enum Outcome {
        /// The model's text, ready to paste.
        case edited
        /// No usable reply: the model failed, timed out or every reply was rejected.
        case failed(String)

        var label: String {
            switch self {
            case .edited: return "edited"
            case .failed(let why): return "FAILED (\(why))"
            }
        }
    }

    struct Result {
        /// The edit; on failure the selection unchanged (nothing to paste).
        let text: String
        let outcome: Outcome
        let attempts: [Attempt]
        let seconds: Double
    }

    static func run(model: CleanupModel, instruction rawInstruction: String, selection: String?,
                    prompt: Prompt? = nil, timeout: Double = 20) async -> Result {
        let prompt = prompt ?? .standard(for: model)
        let start = CFAbsoluteTimeGetCurrent()
        let selection = selection.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let instruction = Prompts.commandInstruction(rawInstruction)
        let shots = prompt.shots()
        let user = prompt.user(instruction, selection)
        let maxTokens = prompt.maxTokens(instruction, selection)
        var attempts: [Attempt] = []
        var why = "no reply"

        var message = user
        for round in 0..<(prompt.retry ? 2 : 1) {
            let remaining = timeout - (CFAbsoluteTimeGetCurrent() - start)
            guard remaining > 1 else { why = "timed out"; break }
            let raw: String
            do {
                var options = CompletionOptions(maxTokens: maxTokens, thinking: prompt.thinking)
                if round > 0 {
                    // Greedy decoding gives a model that returned the text
                    // unchanged the same reply again, nudge or not: sample instead.
                    options.temperature = prompt.retryTemperature
                    // Reasoning that ran out of room once would again: answer directly.
                    if attempts.last?.rejection == .truncated { options.thinking = false }
                }
                let (system, m, o) = (prompt.system, message, options)
                raw = try await withTimeout(seconds: remaining) {
                    try await model.complete(system: system, examples: shots, user: m, options: o)
                }
            } catch is TimeoutError {
                why = "timed out"; break
            } catch {
                why = "\(error)"; break
            }
            let verdict: Swift.Result<String, CommandGuard.Rejection> = prompt.guardOutput
                ? CommandGuard.check(instruction: instruction, selection: selection, output: raw, guess: languageGuess)
                : { let s = OutputGuard.strip(raw); return s.isEmpty ? .failure(.empty) : .success(s) }()
            switch verdict {
            case .success(let text):
                attempts.append(Attempt(raw: raw, rejection: nil))
                return Result(text: text, outcome: .edited, attempts: attempts, seconds: CFAbsoluteTimeGetCurrent() - start)
            case .failure(let reason):
                attempts.append(Attempt(raw: raw, rejection: reason))
                why = reason.rawValue
                if round == 0 { message = user + Prompts.commandRetryNudge(for: reason, instruction: instruction) }
            }
        }
        return Result(text: selection ?? "", outcome: .failed(why), attempts: attempts,
                      seconds: CFAbsoluteTimeGetCurrent() - start)
    }

    /// Apple's language identifier, for `CommandGuard`'s check that an edit
    /// didn't switch language unasked. Short English replies ("Deployment
    /// successful. No issues detected.") fooled the word-list heuristic.
    static let languageGuess: CommandGuard.LanguageGuess = { text in
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return Dictionary(uniqueKeysWithValues: recognizer.languageHypotheses(withMaximum: 3).map { ($0.key.rawValue, $0.value) })
    }
}
