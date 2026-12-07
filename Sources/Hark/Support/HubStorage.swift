import Foundation
import HuggingFace
import HarkCore

/// The Hugging Face hub cache that MLX models download into (the same
/// directory the Python `huggingface_hub` uses: `HF_HUB_CACHE`, `HF_HOME/hub`,
/// or `~/.cache/huggingface/hub`). Each repo is one `models--org--name` folder.
enum HubStorage {
    static var root: URL { HubCache.default.cacheDirectory }

    static func directory(for repoID: String) -> URL {
        root.appendingPathComponent("models--" + repoID.replacingOccurrences(of: "/", with: "--"), isDirectory: true)
    }

    /// Repo ids of every model folder in the cache.
    static func cachedRepoIDs() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.compactMap { name in
            guard name.hasPrefix("models--") else { return nil }
            let rest = name.dropFirst("models--".count)
            guard let sep = rest.range(of: "--") else { return nil }
            return rest[..<sep.lowerBound] + "/" + rest[sep.upperBound...]
        }
    }

    /// True once a snapshot holds a config and at least one weights file, i.e.
    /// the download finished far enough to load. For a suggested model that is
    /// the snapshot of its pinned commit (`ModelCatalog`), the one Hark loads.
    static func isComplete(_ repoID: String) -> Bool {
        let snapshots = directory(for: repoID).appendingPathComponent("snapshots", isDirectory: true)
        let fm = FileManager.default
        let pinned = ModelCatalog.cleanupSpec(for: repoID)?.revision
        for rev in pinned.map({ [$0] }) ?? (try? fm.contentsOfDirectory(atPath: snapshots.path)) ?? [] {
            let files = (try? fm.contentsOfDirectory(atPath: snapshots.appendingPathComponent(rev).path)) ?? []
            if files.contains("config.json") && files.contains(where: { $0.hasSuffix(".safetensors") }) { return true }
        }
        return false
    }
}

enum DiskUsage {
    /// Allocated bytes under `url`, not following symlinks (the hub's
    /// snapshot folders are symlinks into `blobs`, so each file counts once).
    static func bytes(at url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        return total
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
