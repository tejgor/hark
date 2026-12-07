import Foundation
import HarkCore
import MLX
import MLXLLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A small local language model used for transcript cleanup and command mode.
///
/// Both backends run on the GPU, while Phonon-2 runs on the Neural Engine, so
/// the two models never compete for the same silicon.
protocol CleanupModel: AnyObject {
    /// Stable id for speed tracking and the model list (the Hugging Face repo for MLX).
    var id: String { get }
    var name: String { get }
    var isLoaded: Bool { get }
    func warmUp() async throws
    /// `examples` are worked input/output pairs, given to the model as earlier
    /// turns of the conversation rather than as text inside the instructions.
    func complete(system: String, examples: [CleanupExample], user: String, options: CompletionOptions) async throws -> String
    /// Free the weights and caches. The next call reloads them.
    func unload() async
}

extension CleanupModel {
    func complete(system: String, examples: [CleanupExample] = [], user: String) async throws -> String {
        try await complete(system: system, examples: examples, user: user, options: CompletionOptions())
    }
}

/// How to generate one reply. The defaults are cleanup's: greedy, no reasoning,
/// and room for a little more than the input.
struct CompletionOptions: Sendable {
    /// Caps the reply; nil sizes it for cleanup (a little over the input).
    var maxTokens: Int?
    /// Lets a model with a reasoning mode (Qwen3) reason before it answers;
    /// callers strip the reasoning (`OutputGuard.strip`).
    var thinking = false
    /// 0 is greedy (the same prompt always gets the same reply).
    var temperature: Float = 0
}

// MARK: - MLX (default: Qwen3 0.6B 4-bit, ~350 MB resident)

/// Holds system-prompt KV caches between dictations. Only ever touched
/// inside `ModelContainer.perform`, which serializes access.
///
/// Two of them, most recent last: cleanup and command mode use different
/// prompts, and with one slot each would evict the other, so a command right
/// after a dictation (the usual order) paid for its whole prompt again.
private final class PrefixCacheBox: @unchecked Sendable {
    struct Entry {
        /// Identifies the cached prefix: the system prompt plus the example turns.
        let key: String
        let tokens: [Int]
        let cache: [KVCache]
    }
    private(set) var entries: [Entry] = []
    let capacity = 2

    func entry(for key: String) -> Entry? {
        guard let i = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let e = entries.remove(at: i)
        entries.append(e)
        return e
    }

    func store(_ e: Entry) {
        entries.removeAll { $0.key == e.key }
        entries.append(e)
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
    }

    func reset() { entries = [] }
}

final class MLXCleanupModel: CleanupModel {
    let modelID: String
    private var container: ModelContainer?
    private var loading: Task<ModelContainer, Error>?
    private let prefix = PrefixCacheBox()
    /// Token ids that end a turn (looked up once per load).
    private var stopTokens: Set<Int> = []
    /// Flips to false if the prefix-cache path ever misbehaves at runtime.
    private var prefixCacheWorks = true
    /// Download progress (0...1) while the weights are fetched on first use.
    /// Called from a background thread.
    var onDownloadProgress: (@Sendable (Double) -> Void)?

    init(modelID: String) {
        self.modelID = modelID
        // MLX keeps freed GPU buffers around for reuse; without a cap that pool
        // grows to hundreds of MB. 64 MB is plenty for a 0.6B model's working set.
        Memory.cacheLimit = 64 * 1024 * 1024
    }

    var id: String { modelID }
    var name: String { ModelCatalog.cleanupSpec(for: modelID)?.name ?? modelID }
    var isLoaded: Bool { container != nil }

    /// Read by chat templates that have a reasoning mode (Qwen3): the prompt
    /// then ends with an empty think block, so the model goes straight to the
    /// answer. Templates without the switch ignore it.
    private static func templateContext(thinking: Bool) -> [String: any Sendable] { ["enable_thinking": thinking] }

    private static func chat(system: String, examples: [CleanupExample], user: String) -> [Chat.Message] {
        [.system(system)] + examples.flatMap { [Chat.Message.user($0.input), .assistant($0.output)] } + [.user(user)]
    }

    private func loadedContainer() async throws -> ModelContainer {
        if let container { return container }
        if let loading { return try await loading.value }
        let id = modelID
        let report = onDownloadProgress
        let task = Task { () throws -> ModelContainer in
            // `progressHandler:` must be labelled: the macro only reads a labelled
            // argument and silently drops a trailing closure (no progress at all).
            // A suggested model loads from its pinned commit (`ModelCatalog`).
            try await #huggingFaceLoadModelContainer(
                configuration: ModelConfiguration(id: id, revision: ModelCatalog.cleanupRevision(for: id)),
                progressHandler: { progress in report?(progress.fractionCompleted) })
        }
        loading = task
        do {
            let c = try await task.value
            var stops = Set<Int>()
            for marker in ["<|im_end|>", "<|endoftext|>", "<end_of_turn>", "<eos>"] {
                let ids = await c.encode(marker)
                if ids.count == 1 { stops.insert(ids[0]) }
            }
            stopTokens = stops
            container = c
            loading = nil
            return c
        } catch {
            loading = nil
            throw error
        }
    }

    func warmUp() async throws {
        // Loads weights, compiles kernels, and fills nothing else: a 1-token run.
        _ = try await complete(system: "Reply with OK.", user: "OK")
    }

    func unload() async {
        loading?.cancel()
        loading = nil
        container = nil
        prefix.reset()
        Memory.clearCache()
    }

    func complete(system: String, examples: [CleanupExample], user: String, options: CompletionOptions) async throws -> String {
        let container = try await loadedContainer()
        // Cleanup output is never much longer than the input.
        let maxTokens = options.maxTokens ?? min(512, RuleCleaner.wordCount(user) * 3 + 24)
        let thinking = options.thinking
        let params = GenerateParameters(maxTokens: maxTokens, temperature: options.temperature)
        if prefixCacheWorks {
            do {
                if let text = try await completeWithPrefixCache(container, system: system, examples: examples, user: user, params: params, thinking: thinking) {
                    return text
                }
            } catch {
                NSLog("Hark: prefix cache path failed, using ChatSession: \(error)")
            }
            prefixCacheWorks = false
            prefix.reset()
        }
        let history = examples.flatMap { [Chat.Message.user($0.input), .assistant($0.output)] }
        let session = ChatSession(container, instructions: system, history: history,
                                  generateParameters: params,
                                  additionalContext: Self.templateContext(thinking: thinking))
        return try await session.respond(to: user)
    }

    /// Prompt prefix caching: the system prompt and the example turns (the bulk
    /// of the input) are run through the model once and their KV cache kept. Each dictation copies that
    /// cache and only processes its own few dozen tokens, which on a 0.6B model
    /// turns ~250 prompt tokens of prefill into ~30.
    ///
    /// Returns nil if the cache did not end up the expected size, so the caller
    /// falls back to the plain ChatSession path.
    private func completeWithPrefixCache(_ container: ModelContainer, system: String, examples: [CleanupExample], user: String, params: GenerateParameters, thinking: Bool) async throws -> String? {
        let box = prefix
        let stops = stopTokens
        let maxTokens = params.maxTokens ?? 512
        let template = Self.templateContext(thinking: thinking)
        let key = ([system, "\(thinking)"] + examples.flatMap { [$0.input, $0.output] }).joined(separator: "\u{1}")

        let tokens: [Int]? = try await container.perform { context in
            let full = try await context.processor.prepare(input: UserInput(
                chat: Self.chat(system: system, examples: examples, user: user), additionalContext: template))
            let fullTokens = full.text.tokens.asArray(Int.self)

            // (Re)build the prefix cache when the fixed part changed (tone, app, dictionary).
            var cached = box.entry(for: key)
            if cached == nil {
                // Render once more with a different user message; the shared
                // leading tokens are the reusable prefix.
                let probe = try await context.processor.prepare(input: UserInput(
                    chat: Self.chat(system: system, examples: examples, user: "§"), additionalContext: template))
                let probeTokens = probe.text.tokens.asArray(Int.self)
                var n = 0
                while n < min(fullTokens.count, probeTokens.count) && fullTokens[n] == probeTokens[n] { n += 1 }
                n = max(0, n - 1) // stay clear of a merge at the boundary
                guard n > 8 else { return nil }
                let prefixTokens = Array(fullTokens[..<n])
                let cache = try context.model.newCache(parameters: params)
                // Creating the iterator runs the prompt through the model into `cache`.
                _ = try TokenIterator(input: LMInput(tokens: MLXArray(prefixTokens.map(Int32.init))),
                                      model: context.model, cache: cache, parameters: params)
                eval(cache.flatMap { $0.state })
                // Trust the cache's own count of what it holds rather than an
                // assumption about how the iterator splits prefill and first step.
                guard let held = cache.first?.offset, held > 8, held <= prefixTokens.count else { return nil }
                let entry = PrefixCacheBox.Entry(key: key, tokens: Array(prefixTokens[..<held]), cache: cache)
                box.store(entry)
                cached = entry
            }

            guard let cached, fullTokens.count > cached.tokens.count,
                  Array(fullTokens[..<cached.tokens.count]) == cached.tokens else { return nil }

            let working = cached.cache.map { $0.copy() }
            let suffix = Array(fullTokens[cached.tokens.count...])
            var iterator = try TokenIterator(input: LMInput(tokens: MLXArray(suffix.map(Int32.init))),
                                             model: context.model, cache: working, parameters: params)
            var out: [Int] = []
            while out.count < maxTokens, let t = iterator.next() {
                if stops.contains(t) { break }
                out.append(t)
            }
            return out
        }
        guard let tokens else { return nil }
        var text = await container.decode(tokenIds: tokens)
        for marker in ["<|im_end|>", "<|endoftext|>", "<end_of_turn>"] {
            if let r = text.range(of: marker) { text = String(text[..<r.lowerBound]) }
        }
        return text
    }
}

// MARK: - Apple Foundation Models (macOS 26+, Apple Intelligence enabled)

#if canImport(FoundationModels)
@available(macOS 26.0, *)
final class AppleCleanupModel: CleanupModel {
    var id: String { ModelCatalog.appleCleanupID }
    var name: String { "Apple on-device model" }
    /// The system owns this model's memory; nothing to load or free here.
    var isLoaded: Bool { true }
    func unload() async {}

    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(let reason): return "Apple Intelligence is unavailable (\(reason))."
        @unknown default: return "Apple Intelligence is unavailable."
        }
    }

    func warmUp() async throws {
        LanguageModelSession().prewarm()
    }

    func complete(system: String, examples: [CleanupExample], user: String, options: CompletionOptions) async throws -> String {
        // A fresh session per request so earlier dictations never leak into context.
        var instructions = system
        if !examples.isEmpty {
            instructions += "\n\nExamples:\n" + examples.map { "Input: \($0.input)\nOutput: \($0.output)" }.joined(separator: "\n\n")
        }
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: user, options: GenerationOptions(temperature: Double(options.temperature), maximumResponseTokens: options.maxTokens))
        return response.content
    }
}
#endif

enum CleanupModelFactory {
    static func make(for settings: HarkSettings) -> CleanupModel? {
        switch settings.llmBackend {
        case .appleFoundation:
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *), AppleCleanupModel.isAvailable { return AppleCleanupModel() }
            #endif
            // Fall back to MLX when Apple Intelligence is off or unsupported.
            return MLXCleanupModel(modelID: settings.mlxModelID)
        case .mlx:
            return MLXCleanupModel(modelID: settings.mlxModelID)
        }
    }

    static var appleModelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return AppleCleanupModel.isAvailable }
        #endif
        return false
    }

    /// Which model command mode should use (see `CommandModelChoice`). Only
    /// models already on disk count: commands never start a download.
    static func commandChoice(for settings: HarkSettings) -> CommandModelChoice {
        var candidates = CommandModelChoice.capableMLX
        if case .mlx(let pinned) = settings.commandModel { candidates.append(pinned) }
        let downloaded = Set(candidates.filter(HubStorage.isComplete))
        return CommandModelChoice.pick(settings: settings, appleAvailable: appleModelAvailable, downloaded: downloaded)
    }

    static func make(_ choice: CommandModelChoice) -> CleanupModel {
        switch choice {
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *) { return AppleCleanupModel() }
            #endif
            return MLXCleanupModel(modelID: HarkSettings().mlxModelID) // not reached: picked only when available
        case .mlx(let id):
            return MLXCleanupModel(modelID: id)
        }
    }
}
