import Foundation
import Combine
import HarkCore

/// Which build this is. Local builds (`scripts/install.sh`) are "Hark Dev",
/// bundle ID `ai.hark.Hark.dev`; releases are "Hark", `ai.hark.Hark`. The two
/// have separate permissions (TCC is keyed on bundle ID and signature),
/// settings (UserDefaults is per bundle ID) and history, and share the
/// downloaded models.
enum AppChannel {
    static let releaseBundleID = "ai.hark.Hark"
    static var isDev: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".dev") ?? false }

    /// The first time a dev build runs, it starts from the release build's
    /// settings and history, so switching to it doesn't mean setting up again.
    static func importReleaseDataIfNeeded() {
        guard isDev else { return }
        let defaults = UserDefaults.standard
        let flag = "HarkDevImportedReleaseData"
        guard !defaults.bool(forKey: flag) else { return }
        defaults.set(true, forKey: flag)
        if let release = UserDefaults.standard.persistentDomain(forName: releaseBundleID) {
            for (key, value) in release where key.hasPrefix("Hark") && defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        let fm = FileManager.default
        let releaseHistory = AppPaths.base.appendingPathComponent("Hark/history.json")
        if fm.fileExists(atPath: releaseHistory.path), !fm.fileExists(atPath: AppPaths.historyFile.path) {
            try? fm.copyItem(at: releaseHistory, to: AppPaths.historyFile)
        }
    }
}

enum AppPaths {
    static var base: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    /// Settings-like files (history, timings): per channel.
    static var support: URL {
        let url = base.appendingPathComponent(AppChannel.isDev ? "Hark Dev" : "Hark", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// Downloaded speech models: shared by the dev and release builds, so
    /// neither downloads them again (deleting one in either removes it for both).
    static var models: URL {
        let url = base.appendingPathComponent("Hark/Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static var phononBundle: URL { models.appendingPathComponent("Phonon-2-CoreML", isDirectory: true) }
    static var historyFile: URL { support.appendingPathComponent("history.json") }
}

/// Settings persisted as one JSON blob in UserDefaults.
@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    private let key = "HarkSettings.v1"

    @Published var settings: HarkSettings {
        didSet { save() }
    }
    /// False for preview stores, which never touch UserDefaults.
    private let persists: Bool

    private init() {
        persists = true
        if let data = UserDefaults.standard.data(forKey: key),
           let s = try? JSONDecoder().decode(HarkSettings.self, from: data) {
            settings = s
        } else {
            settings = HarkSettings()
        }
    }

    /// An in-memory store for snapshots and previews: starts from `settings`,
    /// never reads or writes the user's real settings.
    init(preview settings: HarkSettings) {
        persists = false
        self.settings = settings
    }

    private func save() {
        guard persists else { return }
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var entries: [HistoryEntry] = []
    private let ioQueue = DispatchQueue(label: "hark.history.io", qos: .utility)
    /// False for preview stores, which never touch the history file.
    private let persists: Bool

    private init() {
        persists = true
        if let data = try? Data(contentsOf: AppPaths.historyFile),
           let list = try? JSONDecoder.iso.decode([HistoryEntry].self, from: data) {
            entries = list
        }
    }

    func add(_ e: HistoryEntry, limit: Int) {
        entries.insert(e, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        persist()
    }

    func delete(_ ids: Set<UUID>) {
        entries.removeAll { ids.contains($0.id) }
        persist()
    }

    func clear() {
        entries = []
        persist()
    }

    var stats: UsageStats { UsageStats(entries: entries) }

    /// An in-memory store for snapshots and previews: starts with `entries`
    /// (newest first), never reads or writes the user's real history.
    init(preview entries: [HistoryEntry]) {
        persists = false
        self.entries = entries
    }

    private func persist() {
        guard persists else { return }
        let snapshot = entries
        ioQueue.async {
            if let data = try? JSONEncoder.iso.encode(snapshot) {
                try? data.write(to: AppPaths.historyFile, options: .atomic)
            }
        }
    }
}

extension JSONEncoder {
    static var iso: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
}
extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
