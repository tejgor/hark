import Foundation
import CoreML
import PhononCoreML
import HarkCore

/// Phonon-2 on the Apple Neural Engine via the PhononCoreML package.
///
/// Why this path: the Core ML build runs the five-value encoder on the ANE
/// (roughly an hour of audio in seconds) and the small TDT decoder on the
/// CPU, leaving the GPU free for the cleanup LLM.
/// A 10 s dictation is one encoder call on the 10 s function, i.e. a few ms.
///
/// `Transcriber` is synchronous and not thread-safe, so every call goes through
/// one serial queue (which is also what makes this class safe to share).
final class PhononEngine: SpeechEngine, @unchecked Sendable {
    let model = SpeechModelID.phonon2

    /// The most audio a live preview pass looks at: just under 15 s, so it is
    /// always a single encoder pass.
    static let previewSamples = 232_000

    private let queue = DispatchQueue(label: "hark.phonon", qos: .userInteractive)
    private var transcriber: Transcriber?
    private(set) var isLoaded = false  // written on `queue`; a stale read only skips a preview
    private var busy = false   // only touched on `queue`

    /// Loads (and on first run compiles) the model, then runs a dummy pass so
    /// the first real dictation does not pay the ANE warm-up cost.
    func load(bundle: URL) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    var options = Transcriber.Options()
                    options.computeUnits = .cpuAndNeuralEngine
                    // Each encoder function is compiled for the Neural Engine on first
                    // use per Mac (~1-2 min each, cached per app afterwards). Skip the
                    // 35 s function: it added ~80 s of compile, and a dictation over
                    // 15 s that arrived before it was ready blocked until it finished.
                    // Longer audio is read in 15 s windows cut at pauses instead.
                    options.functions = [5, 10, 15]
                    options.singleShotMaxSeconds = 15
                    // 15 s alone serves any utterance up to 15 s, so the app is usable
                    // after one compile; 5 s and 10 s follow in the background.
                    options.eagerFunctions = [15]
                    options.backgroundLoad = true
                    options.progress = { phase, seconds in
                        if phase.hasPrefix("loaded") { Log.timing.notice("Phonon-2 \(phase, privacy: .public) at \(seconds, format: .fixed(precision: 1)) s") }
                    }
                    let started = CFAbsoluteTimeGetCurrent()
                    let t = try Transcriber(bundle: bundle, options: options)
                    // A function's first inference is slow (~100 ms measured), so
                    // spend it here rather than on a dictation.
                    _ = try? t.transcribe(Self.tone(seconds: 12))
                    self.transcriber = t
                    self.isLoaded = true
                    Log.timing.notice("Phonon-2 ready in \(CFAbsoluteTimeGetCurrent() - started, format: .fixed(precision: 1)) s")
                    cont.resume()
                    // Same for the 5 s and 10 s functions once they are in.
                    let queue = self.queue
                    DispatchQueue.global(qos: .utility).async {
                        t.waitForBackgroundLoads()
                        queue.async { for seconds in [1, 7] { _ = try? t.transcribe(Self.tone(seconds: seconds)) } }
                    }
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Final transcription of a whole utterance (16 kHz mono).
    /// `melSeconds`/`encoderSeconds`/`decoderSeconds` are summed over windows,
    /// so on long audio (windows run in parallel) they can exceed the wall time.
    func transcribe(_ samples: [Float]) async throws -> TranscriptionResult {
        let submitted = CFAbsoluteTimeGetCurrent()
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard let t = self.transcriber else { return cont.resume(throwing: SpeechEngineError.notLoaded) }
                let start = CFAbsoluteTimeGetCurrent()
                do {
                    t.resetTiming()
                    let r = try t.transcribe(Self.padded(samples))
                    let timing = t.timing
                    cont.resume(returning: TranscriptionResult(text: r.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                                  audioSeconds: Double(samples.count) / 16_000,
                                                  decodeSeconds: CFAbsoluteTimeGetCurrent() - start,
                                                  queueSeconds: start - submitted,
                                                  melSeconds: timing.melS, encoderSeconds: timing.encS, decoderSeconds: timing.decS))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Live preview while the key is held. Skips if a pass is already running,
    /// so previews never queue up in front of the final transcription.
    /// Pass at most `previewSamples` (the tail of the utterance).
    func preview(_ samples: [Float], completion: @escaping @Sendable (String) -> Void) {
        queue.async {
            guard let t = self.transcriber, !self.busy, samples.count > 8_000 else { return }
            self.busy = true
            defer { self.busy = false }
            let tail = samples.count > Self.previewSamples ? Array(samples.suffix(Self.previewSamples)) : samples
            if let r = try? t.transcribe(tail) {
                completion(r.text)
            }
        }
    }

    func transcribeFile(_ url: URL) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard let t = self.transcriber else { return cont.resume(throwing: SpeechEngineError.notLoaded) }
                do { cont.resume(returning: try t.transcribe(url: url).text) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    /// Frees the model. Waits for any pass in flight.
    func unload() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                self.transcriber = nil
                self.isLoaded = false
                cont.resume()
            }
        }
    }

    /// Adds 250 ms of silence: transducer models sometimes drop a final word
    /// that is cut off right at the end of the buffer.
    private static func padded(_ s: [Float]) -> [Float] {
        s + [Float](repeating: 0, count: 4_000)
    }

    /// A quiet tone for warm-up passes. It must not be silence: the library
    /// skips silent audio, so zeros would never reach the Neural Engine.
    private static func tone(seconds: Int) -> [Float] {
        (0..<seconds * 16_000).map { Float(sin(Double($0) * 0.05)) * 0.01 }
    }
}
