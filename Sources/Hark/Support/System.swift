import Cocoa
import AVFoundation
import ApplicationServices
import ServiceManagement
import os

/// Timings and app lifecycle only, never transcript text. Both channels log
/// under the subsystem ai.hark.Hark (the line names the app). Read with:
///   /usr/bin/log show --last 10m --predicate 'subsystem == "ai.hark.Hark"'
/// (`/usr/bin/log`: in a zsh script `log` is a shell builtin.) The system keeps
/// these only as long as its log store has room, often less than a day, so
/// `Log.event` also keeps lifecycle lines in a file (see `EventLog`).
enum Log {
    static let timing = Logger(subsystem: "ai.hark.Hark", category: "timing")
    /// Launches (build and permission state), e.g. to check an update kept the grants.
    static let app = Logger(subsystem: "ai.hark.Hark", category: "app")

    /// A lifecycle line (launch, a permission changing, an update): to the
    /// unified log (category "app") and to `EventLog.file`, which lasts.
    /// Never pass transcript text or anything personal.
    static func event(_ line: String) {
        app.notice("\(line, privacy: .public)")
        EventLog.append(line)
    }
}

/// `~/Library/Logs/Hark/Hark.log` (`Hark Dev/Hark Dev.log` for the dev
/// channel): one timestamped line per launch, permission change and update
/// step, so someone can send it in when Hark misbehaves. Console.app lists it
/// under Log Reports. Capped at `limit` bytes, keeping the newest half.
enum EventLog {
    static let limit = 256 * 1024

    static var file: URL {
        let name = AppChannel.isDev ? "Hark Dev" : "Hark"
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/\(name)/\(name).log")
    }

    private static let queue = DispatchQueue(label: "ai.hark.Hark.eventlog", qos: .utility)

    /// Waits for pending lines to be written (before quitting).
    static func flush() { queue.sync {} }

    static func append(_ line: String) {
        // Not while rendering snapshots or running probes from a debug build
        // outside an app bundle; those aren't the app's life.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)
            .dateSeparator(.dash).timeSeparator(.colon).timeZone(separator: .omitted))
        let data = Data("\(stamp) \(line)\n".utf8)
        queue.async {
            let fm = FileManager.default
            let url = file
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                let size = (try? handle.seekToEnd()) ?? 0
                if size + UInt64(data.count) > UInt64(limit), let old = try? Data(contentsOf: url) {
                    // Keep the newest half, starting at a line boundary.
                    var tail = old.suffix(limit / 2)
                    if let newline = tail.firstIndex(of: UInt8(ascii: "\n")) { tail = tail[(newline + 1)...] }
                    try? (tail + data).write(to: url, options: .atomic)
                } else {
                    try? handle.write(contentsOf: data)
                }
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}

enum Permissions {
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    static func promptAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static var microphoneGranted: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    static func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }

    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    static func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    static func openKeyboardSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }
}

/// Which build is running, stamped into Info.plist by `scripts/build-app.sh`.
/// The Hark target's SwiftPM resources (fonts, licence texts), in
/// Hark_Hark.bundle: next to the executable for `swift build`, in
/// Contents/Resources for Hark.app.
enum HarkResources {
    static let bundle: Bundle? = {
        let roots = [Bundle.main.resourceURL, Bundle.main.bundleURL,
                     Bundle.main.executableURL?.deletingLastPathComponent()].compactMap { $0 }
        return roots.lazy.compactMap { Bundle(url: $0.appendingPathComponent("Hark_Hark.bundle")) }.first
    }()

    /// A bundled text file, e.g. `text("Sparkle", in: "Licenses")`.
    static func text(_ name: String, in folder: String) -> String? {
        guard let url = bundle?.url(forResource: name, withExtension: "txt", subdirectory: folder) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

enum BuildInfo {
    /// e.g. "Hark 0.1.0 (12) · 30020a6 · built 14 Nov 2026 at 13:51", or
    /// "Hark · development build" when run outside an app bundle.
    static var summary: String {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let version = info["CFBundleShortVersionString"] as? String else { return "Hark · development build" }
        let name = info["CFBundleName"] as? String ?? "Hark"
        var parts = ["\(name) \(version)" + ((info["CFBundleVersion"] as? String).map { " (\($0))" } ?? "")]
        if let commit = info["HarkBuildCommit"] as? String { parts.append(commit) }
        if let stamp = info["HarkBuildDate"] as? String, let date = ISO8601DateFormatter().date(from: stamp) {
            parts.append("built " + date.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Hark: launch at login failed: \(error)")
        }
    }
}

enum Sounds {
    static func start() { play("Tink", volume: 0.25) }
    static func stop() { play("Pop", volume: 0.25) }
    private static func play(_ name: String, volume: Float) {
        guard let s = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return }
        s.volume = volume
        s.play()
    }
}
