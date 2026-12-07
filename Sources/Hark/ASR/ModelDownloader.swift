import Foundation
import CryptoKit
import HarkCore

/// Downloads Phonon-2 from Hugging Face into
/// ~/Library/Application Support/Hark/Models/Phonon-2-CoreML. About 350 MB, once.
///
/// The repo, commit and each file's SHA-256 come from `ModelCatalog.phonon2`,
/// which ships in the app: files are fetched from that one commit and checked
/// against those checksums, so nothing a server sends is trusted by itself.
/// A finished folder holds the commit in `.hark-revision`. A folder without it
/// (installed by an earlier Hark) or with another commit (the pin moved in a
/// release) is kept only if its files match the checksums; otherwise the model
/// is downloaded again, and the old copy keeps working if that fails.
@MainActor
final class ModelDownloader: ObservableObject {
    nonisolated static let pin = ModelCatalog.phonon2

    /// Only what the Swift runner needs (the Python runner, CI clips and the
    /// prebuilt dylib in the repo are skipped).
    nonisolated static var files: [String] { pin.files.map(\.path) }

    enum State: Equatable {
        case idle, downloading(file: String, progress: Double), verifying, ready, failed(String)
    }

    @Published var state: State = .idle

    /// The model's files are all there (whichever commit they came from).
    nonisolated static func isInstalled(at dir: URL = AppPaths.phononBundle) -> Bool {
        files.allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    private nonisolated static func marker(in dir: URL) -> URL { dir.appendingPathComponent(".hark-revision") }

    /// The commit a finished folder was checked against, if it says.
    nonisolated static func installedRevision(at dir: URL = AppPaths.phononBundle) -> String? {
        (try? String(contentsOf: marker(in: dir), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every file is present and has the pinned checksum. Hashes ~350 MB.
    private nonisolated static func matchesPin(_ dir: URL) -> Bool {
        pin.files.allSatisfy { (try? sha256(of: dir.appendingPathComponent($0.path))) == $0.sha256 }
    }

    func ensureModel() async throws -> URL {
        let dir = AppPaths.phononBundle
        let installed = Self.isInstalled(at: dir)
        if installed {
            if Self.installedRevision(at: dir) == Self.pin.revision { state = .ready; return dir }
            state = .verifying
            if await Task.detached(operation: { Self.matchesPin(dir) }).value {
                try? Data((Self.pin.revision + "\n").utf8).write(to: Self.marker(in: dir), options: .atomic)
                state = .ready
                return dir
            }
        }
        do {
            try await download(to: dir)
        } catch {
            // An older copy stays usable (offline, say); the next launch tries again.
            guard installed, Self.isInstalled(at: dir) else { throw error }
            state = .ready
        }
        return dir
    }

    private func download(to dir: URL) async throws {
        let fm = FileManager.default
        let staging = dir.deletingLastPathComponent().appendingPathComponent("Phonon-2-CoreML.partial", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            let files = Self.pin.files
            for (i, file) in files.enumerated() {
                let dest = staging.appendingPathComponent(file.path)
                // A file already fetched by an interrupted download is kept if it checks out.
                if fm.fileExists(atPath: dest.path),
                   await Task.detached(operation: { (try? sha256(of: dest)) == file.sha256 }).value { continue }
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                let url = URL(string: "https://huggingface.co/\(Self.pin.repo)/resolve/\(Self.pin.revision)/\(file.path)")!
                try await fetch(url, to: dest) { p in
                    Task { @MainActor in
                        self.state = .downloading(file: file.path, progress: (Double(i) + p) / Double(files.count))
                    }
                }
            }
            state = .verifying
            for file in files {
                let actual = try await Task.detached { try sha256(of: staging.appendingPathComponent(file.path)) }.value
                if actual != file.sha256 {
                    // Not kept: the next attempt fetches this file again.
                    try? fm.removeItem(at: staging.appendingPathComponent(file.path))
                    throw NSError(domain: "Hark", code: 2, userInfo: [NSLocalizedDescriptionKey: "Checksum mismatch for \(file.path). Try the download again."])
                }
            }
            try Data((Self.pin.revision + "\n").utf8).write(to: Self.marker(in: staging), options: .atomic)
            if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
            try fm.moveItem(at: staging, to: dir)
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    /// Completion-handler download (the temp file is moved inside the handler,
    /// before URLSession deletes it) with KVO on the task's progress.
    private func fetch(_ url: URL, to dest: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var observation: NSKeyValueObservation?
            let task = URLSession.shared.downloadTask(with: url) { tmp, response, error in
                observation?.invalidate()
                if let error { return cont.resume(throwing: error) }
                guard let tmp, let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    return cont.resume(throwing: NSError(domain: "Hark", code: 3, userInfo: [NSLocalizedDescriptionKey: "Download failed for \(url.lastPathComponent)."]))
                }
                do {
                    if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                    try FileManager.default.moveItem(at: tmp, to: dest)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
            observation = task.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
            task.resume()
        }
    }
}

/// Streams the file through SHA-256 so the 330 MB weight blob is never fully in memory.
func sha256(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}
