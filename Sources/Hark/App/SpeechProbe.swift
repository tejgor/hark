import Foundation
import AVFoundation
import HarkCore

/// `Hark --asr <model> <audio> [<audio> ...] [--runs 5]`
///
/// Loads one speech model (downloading it into Hark's model folder if needed)
/// and times transcription of each file the way a dictation does: whole
/// utterance, 16 kHz mono, warm. Prints the text and the median time, to fill
/// in `ModelCatalog.speech` and to compare models.
/// `<model>` is a `SpeechModelID` raw value (phonon2, parakeetV2, ...).
enum SpeechProbe {
    static var isRequested: Bool { CommandLine.arguments.contains("--asr") }

    static func run() async {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--asr"), i + 1 < args.count,
              let id = SpeechModelID(rawValue: args[i + 1]) else {
            print("usage: Hark --asr <\(SpeechModelID.allCases.map(\.rawValue).joined(separator: "|"))> <audio files> [--runs N]")
            return
        }
        var runs = 5
        if let r = args.firstIndex(of: "--runs"), r + 1 < args.count, let n = Int(args[r + 1]) { runs = max(1, n) }
        let files = args[(i + 2)...].enumerated().filter { off, a in
            !a.hasPrefix("--") && !(off > 0 && args[i + 2 + off - 1] == "--runs")
        }.map { URL(fileURLWithPath: $0.element) }

        let loadStart = CFAbsoluteTimeGetCurrent()
        let engine: SpeechEngine
        do {
            switch id {
            case .phonon2:
                let bundle = try await ModelDownloader().ensureModel()
                let e = PhononEngine()
                try await e.load(bundle: bundle)
                engine = e
            default:
                let e = FluidSpeechEngine(model: id)
                try await e.load { _ in }
                engine = e
            }
        } catch {
            print("load failed: \(error)")
            return
        }
        print(String(format: "model : %@ (loaded in %.1f s)", ModelCatalog.speechSpec(for: id).name, CFAbsoluteTimeGetCurrent() - loadStart))

        var all: [Double] = []
        for url in files {
            guard let samples = readMono16k(url) else { print("\n\(url.lastPathComponent): unreadable"); continue }
            var times: [Double] = []
            var text = ""
            for _ in 0..<runs {
                guard let r = try? await engine.transcribe(samples) else { break }
                times.append(r.decodeSeconds)
                text = r.text
            }
            all += times
            let sorted = times.sorted()
            let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
            print(String(format: "\n%@ (%.1f s audio): median %.0f ms over %d runs", url.lastPathComponent,
                         Double(samples.count) / 16_000, median * 1000, times.count))
            print("text  : \(text)")
        }
        let sorted = all.sorted()
        if !sorted.isEmpty { print(String(format: "\noverall median: %.0f ms", sorted[sorted.count / 2] * 1000)) }
    }

    /// Any file AVFoundation reads, mixed to mono and resampled to 16 kHz.
    static func readMono16k(_ url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: input)) != nil else { return nil }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * 16_000 / file.processingFormat.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, let data = output.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }
}

/// `Hark --models` lists every model Hark knows about with its size on disk;
/// `--delete <speech id | cleanup repo>` removes one (same code as Settings › Models).
/// `--pins` compares each pinned commit in `ModelCatalog` with its repo's
/// current one on Hugging Face and prints what to paste to move a pin forward.
enum ModelsProbe {
    static var isRequested: Bool { CommandLine.arguments.contains("--models") }

    @MainActor static func run() {
        let args = CommandLine.arguments
        if args.contains("--pins") { checkPins(); return }
        let library = ModelLibrary.shared
        if let i = args.firstIndex(of: "--delete"), i + 1 < args.count {
            let target = args[i + 1]
            do {
                if let speech = SpeechModelID(rawValue: target) { try library.deleteSpeech(speech) }
                else { try library.deleteCleanup(target) }
                print("deleted \(target)")
            } catch {
                print("could not delete \(target): \(error.localizedDescription)")
            }
        }
        let (cleanup, speech) = ModelLibrary.scan(known: library.knownCleanupModelIDs)
        func size(_ b: Int64) -> String { b > 0 ? DiskUsage.format(b) : "-" }
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s + " " : s.padding(toLength: n, withPad: " ", startingAt: 0) }
        print("speech models (\(SpeechModelStorage.fluidRoot.deletingLastPathComponent().path))")
        for e in speech {
            print("  " + pad(e.id.rawValue, 16) + pad(size(e.bytes), 11) + (e.installed ? "installed" : ""))
        }
        print("cleanup models (\(HubStorage.root.path))")
        for e in cleanup {
            print("  " + pad(e.id, 40) + pad(size(e.bytes), 11) + (e.bytes == 0 ? "" : e.complete ? "complete" : "incomplete"))
        }
    }

    /// Asks Hugging Face for each pinned repo's current commit. A repo that has
    /// moved is not a problem: the pin is what protects a release. Review what
    /// changed upstream before moving a pin, then re-test the model.
    private static func checkPins() {
        func json(_ url: String) -> Any? {
            guard let u = URL(string: url), let data = try? Data(contentsOf: u) else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        }
        var pins: [(repo: String, revision: String)] = [(ModelCatalog.phonon2.repo, ModelCatalog.phonon2.revision)]
        pins += ModelCatalog.speechRevisions.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        pins += ModelCatalog.cleanup.map { ($0.id, $0.revision) }
        var moved = 0
        for pin in pins {
            let name = pin.repo.padding(toLength: 46, withPad: " ", startingAt: 0)
            guard let info = json("https://huggingface.co/api/models/\(pin.repo)") as? [String: Any],
                  let head = info["sha"] as? String else {
                print("  \(name) could not be checked (offline, or the repo is gone)")
                continue
            }
            if head == pin.revision {
                print("  \(name) current   \(pin.revision.prefix(12))")
                continue
            }
            moved += 1
            let when = (info["lastModified"] as? String).map { " on " + $0.prefix(10) } ?? ""
            print("  \(name) MOVED     pinned \(pin.revision.prefix(12)), repo is at \(head)\(when)")
            guard pin.repo == ModelCatalog.phonon2.repo else { continue }
            // Phonon-2 also pins checksums: print the repo's own for the new commit.
            let sums = (URL(string: "https://huggingface.co/\(pin.repo)/resolve/\(head)/SHA256SUMS")
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? ""
            for file in ModelCatalog.phonon2.files {
                let line = sums.split(separator: "\n").first { $0.hasSuffix(" " + file.path) || $0.hasSuffix("*" + file.path) || $0.hasSuffix("./" + file.path) }
                let sum = line?.split(separator: " ").first.map(String.init) ?? "?"
                print("      (\"\(file.path)\", \"\(sum)\"),\(sum == file.sha256 ? "  // unchanged" : "")")
            }
        }
        print(moved == 0 ? "all \(pins.count) pins match their repos" : "\(moved) of \(pins.count) repos have moved since they were pinned")
    }
}
