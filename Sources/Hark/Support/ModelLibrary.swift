import Foundation
import HarkCore

/// What is on disk for each model Hark can use, how big it is, how fast it has
/// been on this Mac, and deleting it.
@MainActor
final class ModelLibrary: ObservableObject {
    static let shared = ModelLibrary()

    struct CleanupEntry: Identifiable, Equatable {
        let id: String            // Hugging Face repo
        let spec: CleanupModelSpec?
        let bytes: Int64
        let complete: Bool
        var name: String { spec?.name ?? id }
    }

    struct SpeechEntry: Identifiable, Equatable {
        let id: SpeechModelID
        let bytes: Int64
        let installed: Bool
    }

    /// Catalog suggestions plus any other cleanup model found on disk.
    @Published private(set) var cleanup: [CleanupEntry] = []
    @Published private(set) var speech: [SpeechEntry] = []
    @Published private(set) var isScanning = false
    @Published private(set) var speed: ModelSpeedLog

    /// nil for preview libraries, which never touch the disk or UserDefaults.
    private let speedFile: URL?
    private let knownKey = "HarkKnownCleanupModels"
    private var saveWork: DispatchWorkItem?

    private init() {
        let file = AppPaths.support.appendingPathComponent("model-speed.json")
        speedFile = file
        speed = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ModelSpeedLog.self, from: $0) } ?? ModelSpeedLog()
    }

    /// A fixed, in-memory library for snapshots and previews. `refresh()` and
    /// the delete methods do nothing; nothing is read from or written to disk.
    init(preview cleanup: [CleanupEntry], speech: [SpeechEntry], speed: ModelSpeedLog = ModelSpeedLog()) {
        speedFile = nil
        self.cleanup = cleanup
        self.speech = speech
        self.speed = speed
    }

    private var isPreview: Bool { speedFile == nil }

    // MARK: - Speed

    func recordCleanup(_ seconds: Double, model: String) {
        speed.record(seconds, for: model)
        rememberCleanupModel(model)
        scheduleSave()
    }

    func recordSpeech(_ seconds: Double, model: SpeechModelID) {
        speed.record(seconds, for: model.speedKey)
        scheduleSave()
    }

    private func scheduleSave() {
        guard let url = speedFile else { return }
        saveWork?.cancel()
        let log = speed
        let work = DispatchWorkItem { if let data = try? JSONEncoder().encode(log) { try? data.write(to: url, options: .atomic) } }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2, execute: work)
    }

    // MARK: - Scan

    /// Cleanup models Hark has loaded, so custom ones show up in the list
    /// without listing everything else in the shared Hugging Face cache.
    private var knownCleanupModels: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: knownKey) ?? [])
    }

    func rememberCleanupModel(_ id: String) {
        guard !isPreview, id != ModelCatalog.appleCleanupID, !knownCleanupModels.contains(id) else { return }
        UserDefaults.standard.set(Array(knownCleanupModels.union([id])).sorted(), forKey: knownKey)
    }

    private var rescan = false

    func refresh() {
        guard !isPreview else { return }
        // A request during a scan (e.g. right after a delete) runs once that scan ends.
        guard !isScanning else { rescan = true; return }
        isScanning = true
        let known = knownCleanupModels
        Task.detached(priority: .utility) {
            let (cleanup, speech) = Self.scan(known: known)
            await MainActor.run {
                self.cleanup = cleanup
                self.speech = speech
                self.isScanning = false
                if self.rescan { self.rescan = false; self.refresh() }
            }
        }
    }

    /// Walks the model folders. Slow-ish (sizes every file), so call it off the main thread.
    nonisolated static func scan(known: Set<String>) -> ([CleanupEntry], [SpeechEntry]) {
        let onDisk = Set(HubStorage.cachedRepoIDs())
        // Suggestions always; other cached repos only if Hark used them or
        // they are MLX conversions (the cache is shared with Python tools).
        var ids = ModelCatalog.cleanup.map(\.id)
        let extra = onDisk.filter { !ids.contains($0) && (known.contains($0) || $0.hasPrefix("mlx-community/")) }
        ids += extra.sorted()
        let cleanup = ids.map { id -> CleanupEntry in
            let present = onDisk.contains(id)
            return CleanupEntry(id: id, spec: ModelCatalog.cleanupSpec(for: id),
                                bytes: present ? DiskUsage.bytes(at: HubStorage.directory(for: id)) : 0,
                                complete: present && HubStorage.isComplete(id))
        }
        let speech = SpeechModelID.allCases.map { m -> SpeechEntry in
            let dirs = SpeechModelStorage.directories(for: m)
            return SpeechEntry(id: m, bytes: dirs.reduce(0) { $0 + DiskUsage.bytes(at: $1) },
                               installed: SpeechModelStorage.isInstalled(m))
        }
        return (cleanup, speech)
    }

    var knownCleanupModelIDs: Set<String> { isPreview ? [] : knownCleanupModels }
    // MARK: - Delete

    func deleteCleanup(_ id: String) throws {
        guard !isPreview else { return }
        let dir = HubStorage.directory(for: id)
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
        speed.forget(id)
        scheduleSave()
        refresh()
    }

    func deleteSpeech(_ id: SpeechModelID) throws {
        guard !isPreview else { return }
        for dir in SpeechModelStorage.directories(for: id) where FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
        speed.forget(id.speedKey)
        scheduleSave()
        refresh()
    }

    var totalBytes: Int64 { cleanup.reduce(0) { $0 + $1.bytes } + speech.reduce(0) { $0 + $1.bytes } }
}
