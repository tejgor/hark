import Foundation
import CoreML
import HarkCore
import PhononCoreML
import FluidAudio

struct TranscriptionResult {
    let text: String
    let audioSeconds: Double
    let decodeSeconds: Double
    /// Time spent waiting for the queue (a preview pass still running).
    let queueSeconds: Double
    /// Where `decodeSeconds` went, when the engine reports it (0 otherwise).
    var melSeconds = 0.0
    var encoderSeconds = 0.0
    var decoderSeconds = 0.0
}

/// A loaded speech-to-text model. Every implementation runs its encoder on the
/// Neural Engine so the cleanup LLM has the GPU to itself.
protocol SpeechEngine: AnyObject, Sendable {
    var model: SpeechModelID { get }
    var isLoaded: Bool { get }
    /// Final transcription of a whole utterance (16 kHz mono).
    func transcribe(_ samples: [Float]) async throws -> TranscriptionResult
    /// Live preview while the key is held. Skips if a pass is already running,
    /// so previews never queue up in front of the final transcription.
    func preview(_ samples: [Float], completion: @escaping @Sendable (String) -> Void)
    func transcribeFile(_ url: URL) async throws -> String
    func unload() async
}

enum SpeechEngineError: LocalizedError {
    case notLoaded
    var errorDescription: String? { "The speech model is not loaded yet." }
}

// MARK: - Storage

/// Where each speech model lives. Hark keeps its own copies under
/// Application Support/Hark/Models, so deleting one never touches another
/// app's files (FluidAudio's default folder is shared between apps).
enum SpeechModelStorage {
    static var fluidRoot: URL { AppPaths.models.appendingPathComponent("FluidAudio", isDirectory: true) }

    static func fluidDirectory(for model: SpeechModelID) -> URL? {
        guard let version = FluidSpeechEngine.version(for: model), let repo = FluidSpeechEngine.repo(for: version) else { return nil }
        return fluidRoot.appendingPathComponent(repo.folderName, isDirectory: true)
    }

    /// Everything to delete for `model`, including Phonon-2's compiled
    /// Neural Engine copy in ~/Library/Caches/phonon-coreml.
    static func directories(for model: SpeechModelID) -> [URL] {
        switch model {
        case .phonon2:
            var dirs = [AppPaths.phononBundle]
            if let compiled = phononCompiledCache() { dirs.append(compiled) }
            return dirs
        case .parakeet110m:
            // Its CTC head (used for vocabulary boosting) comes from a second repo,
            // downloaded next to the model folder.
            return (fluidDirectory(for: model).map { [$0] } ?? [])
                + [fluidRoot.appendingPathComponent(Repo.parakeetCtc110m.folderName, isDirectory: true)]
        default:
            return fluidDirectory(for: model).map { [$0] } ?? []
        }
    }

    static func isInstalled(_ model: SpeechModelID) -> Bool {
        switch model {
        case .phonon2:
            return ModelDownloader.isInstalled()
        default:
            guard let dir = fluidDirectory(for: model), let version = FluidSpeechEngine.version(for: model) else { return false }
            return AsrModels.modelsExist(at: dir, version: version)
        }
    }

    private static func phononCompiledCache() -> URL? {
        let bundle = AppPaths.phononBundle
        guard let data = try? Data(contentsOf: bundle.appendingPathComponent("manifest.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("phonon-coreml", isDirectory: true)
            .appendingPathComponent(Transcriber.cacheKey(bundle: bundle, manifest: manifest), isDirectory: true)
    }
}

// MARK: - FluidAudio (Parakeet family)

/// Parakeet-family models through FluidAudio: preprocessor on the CPU,
/// encoder, decoder and joint on the Neural Engine.
///
/// FluidAudio pads anything up to 15 s to one 15 s encoder pass, so a short
/// dictation costs the same as a 15 s one (tens of ms on the ANE).
final class FluidSpeechEngine: SpeechEngine, @unchecked Sendable {
    let model: SpeechModelID
    private let manager = AsrManager(config: .default)
    private let lock = NSLock()
    private var decoderLayers = 2
    private var loaded = false
    private var previewing = false
    /// Serializes calls into the manager (it is an actor, but awaits inside a
    /// transcription could otherwise interleave a preview with the final pass).
    private let serial = SerialQueue()

    init(model: SpeechModelID) { self.model = model }

    var isLoaded: Bool { lock.withLock { loaded } }

    static func version(for model: SpeechModelID) -> AsrModelVersion? {
        switch model {
        case .phonon2: return nil
        case .parakeetV2: return .v2
        case .parakeetV3: return .v3
        case .parakeetUltra: return .ultra
        case .parakeet110m: return .tdtCtc110m
        }
    }

    /// Points FluidAudio at the catalog's pinned commits, once per process,
    /// before the first download (see "Pinned revisions" in `ModelCatalog`).
    private static let pinned: Void = { ModelRegistry.revisionOverrides = ModelCatalog.speechRevisions }()

    static func repo(for version: AsrModelVersion) -> Repo? {
        switch version {
        case .v2: return .parakeetV2
        case .v3: return .parakeetV3
        case .ultra: return .parakeetUltra
        case .tdtCtc110m: return .parakeetTdtCtc110m
        default: return nil
        }
    }

    /// What `load` is doing: downloading (0...1 of the download) or compiling
    /// for the Neural Engine (no fraction; a minute or more the first time).
    enum LoadProgress: Sendable, Equatable { case downloading(Double), compiling }

    /// Downloads on first use, loads, and runs one pass so the first
    /// dictation does not pay the Neural Engine warm-up.
    func load(progress: @escaping @Sendable (LoadProgress) -> Void) async throws {
        guard let version = Self.version(for: model), let dir = SpeechModelStorage.fluidDirectory(for: model) else {
            throw SpeechEngineError.notLoaded
        }
        try FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = Self.pinned
        let models: AsrModels
        do {
            models = try await AsrModels.downloadAndLoad(to: dir, version: version) { p in
                switch p.phase {
                // A repo load reports the download as the first half of its fraction.
                case .listing: progress(.downloading(0))
                case .downloading: progress(.downloading(min(p.fractionCompleted / 0.5, 1)))
                case .compiling: progress(.compiling)
                }
            }
        } catch {
            // A folder downloaded before the pins has no revision marker, and
            // FluidAudio checks it against the pinned commit's file list, which
            // needs the network once. Offline, keep using the files on disk;
            // the check happens on a later load.
            guard AsrModels.modelsExist(at: dir, version: version) else { throw error }
            progress(.compiling)
            models = try AsrModels.loadLocal(from: dir, version: version)
        }
        try await manager.loadModels(models)
        let layers = await manager.decoderLayerCount
        lock.withLock { decoderLayers = layers }
        _ = try? await run(Self.tone(seconds: 3))
        lock.withLock { loaded = true }
    }

    func transcribe(_ samples: [Float]) async throws -> TranscriptionResult {
        guard isLoaded else { throw SpeechEngineError.notLoaded }
        let submitted = CFAbsoluteTimeGetCurrent()
        let audioSeconds = Double(samples.count) / 16_000
        return try await serial.run { [self] in
            let start = CFAbsoluteTimeGetCurrent()
            let text = try await run(Self.padded(samples))
            return TranscriptionResult(text: text, audioSeconds: audioSeconds,
                                       decodeSeconds: CFAbsoluteTimeGetCurrent() - start,
                                       queueSeconds: start - submitted)
        }
    }

    func preview(_ samples: [Float], completion: @escaping @Sendable (String) -> Void) {
        guard samples.count > 8_000, isLoaded else { return }
        let skip: Bool = lock.withLock { if previewing { return true }; previewing = true; return false }
        guard !skip else { return }
        Task.detached(priority: .userInitiated) { [self] in
            defer { lock.withLock { previewing = false } }
            if let text = try? await serial.run({ try await self.run(samples) }) { completion(text) }
        }
    }

    func transcribeFile(_ url: URL) async throws -> String {
        guard isLoaded else { throw SpeechEngineError.notLoaded }
        return try await serial.run { [self] in
            var state = TdtDecoderState.make(decoderLayers: lock.withLock { decoderLayers })
            return try await manager.transcribe(url, decoderState: &state).text
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func unload() async {
        lock.withLock { loaded = false }
        await manager.cleanup()
    }

    private func run(_ samples: [Float]) async throws -> String {
        var state = TdtDecoderState.make(decoderLayers: lock.withLock { decoderLayers })
        return try await manager.transcribe(samples, decoderState: &state).text
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 250 ms of trailing silence, as for Phonon-2: transducers can drop a
    /// final word cut off right at the end of the buffer.
    private static func padded(_ s: [Float]) -> [Float] { s + [Float](repeating: 0, count: 4_000) }

    private static func tone(seconds: Int) -> [Float] {
        (0..<seconds * 16_000).map { Float(sin(Double($0) * 0.05)) * 0.01 }
    }
}

/// Runs async operations one at a time, in submission order.
actor SerialQueue {
    private var tail: Task<Void, Never>?

    func run<T: Sendable>(_ op: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { () async throws -> T in
            await previous?.value
            return try await op()
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }
}
