import Foundation

/// How fast a model feels in use, relative to the others in its list.
public enum SpeedTier: Int, Comparable, Sendable {
    case instant, fast, moderate, slow

    public static func < (a: SpeedTier, b: SpeedTier) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .instant: return "Fastest"
        case .fast: return "Fast"
        case .moderate: return "Moderate"
        case .slow: return "Slow"
        }
    }

    /// Upper bounds (ms) for instant, fast and moderate; anything above is slow.
    public static let cleanupBounds = (100.0, 200.0, 450.0)
    /// Transcription is a much shorter step, so its scale is tighter.
    public static let speechBounds = (35.0, 80.0, 200.0)

    /// Classifies a latency (a cleanup pass by default).
    public init(milliseconds ms: Double, bounds: (Double, Double, Double) = SpeedTier.cleanupBounds) {
        if ms < bounds.0 { self = .instant }
        else if ms < bounds.1 { self = .fast }
        else if ms < bounds.2 { self = .moderate }
        else { self = .slow }
    }
}

/// A suggested MLX cleanup model.
///
/// `typicalMs` is the median warm cleanup on the reference Mac (M5 Pro) over
/// the dictations in `scripts/probes/cleanup.json`: corrections, fillers,
/// run-ons, lists, numbers and a few long ones, 19 words at the median (real
/// use sends it about 23). Time grows with length (about
/// 4 ms a word on 0.6B, 7 on 1.7B). Older or smaller chips are slower in
/// proportion to their memory bandwidth (an M1 is roughly 2-3x these numbers).
/// Re-measure, and re-check the notes, with
/// `Hark --cases scripts/probes/cleanup.json --model <id> --repeat 3`, from a
/// release-channel build (last done 7 Dec 2026).
public struct CleanupModelSpec: Identifiable, Hashable, Sendable {
    public let id: String
    /// The commit of the Hugging Face repo that Hark downloads (see "Pinned
    /// revisions" below).
    public let revision: String
    public let name: String
    public let downloadMB: Int
    public let typicalMs: Int
    public let note: String

    public var tier: SpeedTier { SpeedTier(milliseconds: Double(typicalMs)) }
}

public enum ModelCatalog {
    /// Reference Mac for the catalog's latency numbers.
    public static let referenceChip = "M5 Pro"

    public static let cleanup: [CleanupModelSpec] = [
        CleanupModelSpec(id: "mlx-community/Qwen3-0.6B-4bit", revision: "73e3e38d981303bc594367cd910ea6eb48349da8",
                         name: "Qwen3 0.6B", downloadMB: 335, typicalMs: 110,
                         note: "Default. Fastest and smallest, and cleans up as well as 1.7B."),
        CleanupModelSpec(id: "mlx-community/Qwen3-1.7B-4bit", revision: "3b1b1768f8f8cf8351c712464f906e86c2b8269e",
                         name: "Qwen3 1.7B", downloadMB: 940, typicalMs: 170,
                         note: "No better at cleanup than 0.6B, slower and three times the memory. Much better at commands."),
        CleanupModelSpec(id: "mlx-community/Qwen3-4B-4bit", revision: "4dcb3d101c2a062e5c1d4bb173588c54ea6c4d25",
                         name: "Qwen3 4B", downloadMB: 2_150, typicalMs: 390,
                         note: "Most capable: makes the most edits in testing. Up to ~1.7 s on long dictations, ~2.5 GB in memory."),
    ]

    public static func cleanupSpec(for id: String) -> CleanupModelSpec? { cleanup.first { $0.id == id } }

    /// The revision to download for an MLX repo: the pinned commit for a
    /// suggested model, the repo's `main` for one the user typed in themselves.
    public static func cleanupRevision(for id: String) -> String { cleanupSpec(for: id)?.revision ?? "main" }
}

// MARK: - Pinned revisions
//
// Every model Hark suggests is downloaded from one fixed commit of its Hugging
// Face repo, never from the repo's moving `main` branch: a commit's files can't
// change, so whoever controls a repo later can't change what a released Hark
// downloads. To move a model forward, change its commit here (and Phonon-2's
// checksums) and ship a release; `Hark --models --pins` lists the pins next to
// each repo's current commit and prints the new values.

/// Phonon-2's repo, commit and the files the Swift runner needs, each with its
/// SHA-256. The checksums ship in the app, so a download is checked against
/// what was reviewed for this release, not against a file from the same server.
public struct PhononPin: Sendable {
    public let repo: String
    public let revision: String
    /// Path in the repo and lowercase hex SHA-256, in download order.
    public let files: [(path: String, sha256: String)]
}

extension ModelCatalog {
    public static let phonon2 = PhononPin(
        repo: "FermionResearch/Phonon-2-CoreML",
        revision: "48af304c8db8bcc25307c206c199612f48479954",
        files: [
            ("manifest.json", "ab3fb5dfd3fc07b1d8a24379d04418f458d0443ba6359d3a5ab2f098a7d64089"),
            ("decoder.bin", "36fa7202dda85c603af60d930ab88d7e9f0d2a619490aff46f5384db924cfa70"),
            ("Phonon-2.mlpackage/Manifest.json", "6ebc9309aea0e16bda9c7558521fef6307fac0afba9a5b4959fea45ed7cd0429"),
            ("Phonon-2.mlpackage/Data/com.apple.CoreML/model.mlmodel", "4f6790ec94fe4429b10397c013563d0a51119953ff6d3da466bbcb23a25dee2a"),
            ("Phonon-2.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "93aa991318a00ed492fdbb724e7bca4e6a69c6cf671ab4f14a14ef6101e7648b"),
        ])

    /// Commits for the FluidAudio (Parakeet family) repos, keyed by repo path.
    /// Parakeet TDT-CTC 110M loads two repos: the model and its CTC head.
    public static let speechRevisions: [String: String] = [
        "FluidInference/parakeet-tdt-0.6b-v2-coreml": "ee09c569f73759e6d44c9bd16766f477b2b36d39",
        "FluidInference/parakeet-tdt-0.6b-v3-coreml": "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe",
        "FluidInference/parakeet-ultra-coreml": "95eaa59a39d4394f047a4dc5cce480388a60d1b6",
        "FluidInference/parakeet-tdt-ctc-110m-coreml": "9bc92ead6e8f17eca92a869fd578ae76842b82ba",
        "FluidInference/parakeet-ctc-110m-coreml": "accdafd8cf8a2ff1cabe3c11e54416b405d409aa",
    ]
}

/// A speech-to-text model. All of them run their encoder on the Neural Engine.
public enum SpeechModelID: String, Codable, CaseIterable, Identifiable, Sendable {
    /// FermionResearch/Phonon-2-CoreML through PhononCoreML.
    case phonon2
    /// The rest load through FluidAudio; Parakeet Ultra is the default.
    case parakeetV2, parakeetV3, parakeetUltra, parakeet110m

    public var id: String { rawValue }
    /// Key in `ModelSpeedLog`.
    public var speedKey: String { "speech." + rawValue }
}

public struct SpeechModelSpec: Identifiable, Hashable, Sendable {
    public let id: SpeechModelID
    public let name: String
    public let languages: String
    public let downloadMB: Int
    /// Median warm transcription time on the reference Mac over 1.5 s, 6 s and
    /// 12 s clips (short clips are faster, long ones up to ~2x this).
    /// Re-measure with `Hark --asr <model> <audio files>` (SpeechProbe), from a
    /// release-channel build (last done 7 Dec 2026, on clips spoken by `say`).
    public let typicalMs: Int
    public let note: String

    public var tier: SpeedTier { SpeedTier(milliseconds: Double(typicalMs), bounds: SpeedTier.speechBounds) }
}

extension ModelCatalog {
    public static let speech: [SpeechModelSpec] = [
        SpeechModelSpec(id: .phonon2, name: "Phonon-2", languages: "English", downloadMB: 330, typicalMs: 23,
                        note: "Parakeet v3 retrained for English, among the fastest. Writes numbers as words (cleanup converts them)."),
        SpeechModelSpec(id: .parakeetV2, name: "Parakeet TDT 0.6B v2", languages: "English", downloadMB: 450, typicalMs: 47,
                        note: "NVIDIA's English model. Writes digits and times itself."),
        SpeechModelSpec(id: .parakeetV3, name: "Parakeet TDT 0.6B v3", languages: "25 European languages", downloadMB: 470, typicalMs: 51,
                        note: "Multilingual, detects the language. Good punctuation and names."),
        SpeechModelSpec(id: .parakeetUltra, name: "Parakeet Ultra", languages: "25 European languages", downloadMB: 615, typicalMs: 54,
                        note: "Default. Further-trained v3. The most accurate in testing, including names and jargon."),
        SpeechModelSpec(id: .parakeet110m, name: "Parakeet TDT-CTC 110M", languages: "English", downloadMB: 320, typicalMs: 23,
                        note: "Smallest; as fast as Phonon-2 but weakest on names and jargon."),
    ]

    public static func speechSpec(for id: SpeechModelID) -> SpeechModelSpec {
        speech.first { $0.id == id }!
    }

    /// Stored with the Apple model so the speed log and model list can name it.
    public static let appleCleanupID = "apple.foundation-models"
}
