import Foundation
import HarkCore

// UI-only labels and formatters. HarkCore's own `label`s stay as they are
// (the probes use them); these are the short forms the new UI shows.

extension CleanupLevel {
    /// "Off" / "Light" / "Full".
    var shortLabel: String {
        switch self {
        case .off: return "Off"
        case .light: return "Light"
        case .full: return "Full"
        }
    }

    /// One line under the level's name.
    var summary: String {
        switch self {
        case .off: return "The transcript exactly as heard."
        case .light: return "Removes fillers, stutters and false starts."
        case .full: return "Also resolves corrections, and fixes lists and numbers with a local model."
        }
    }

    /// Added latency, for a mono hint ("0 ms", "< 1 ms", "~60 ms when needed").
    func latencyHint(cleanupMs: Int? = nil) -> String {
        switch self {
        case .off: return "0 ms"
        case .light: return "< 1 ms"
        case .full: return "~\(cleanupMs ?? 60) ms when needed"
        }
    }
}

extension TriggerKey {
    /// Text printed on the key's keycap: "fn", "right ⌥", "F13", "§".
    var keycapLabel: String {
        KeyNames.keycap(for: keyCode) ?? character ?? "key \(keyCode)"
    }

    /// The bare symbol, for small keycaps in gesture hints where the full label
    /// is already shown nearby and would crowd the row: "fn", "⌥", "⌘", "⌃".
    var compactKeycapLabel: String {
        KeyNames.compactKeycap(for: keyCode) ?? keycapLabel
    }

    /// Name for prose and menus: "fn", "Right Option", "Left Command", "F13".
    var shortLabel: String {
        KeyNames.name(for: keyCode) ?? character ?? "Key \(keyCode)"
    }
}

extension Tone {
    /// What the user said, for the tone example (same sentence for every tone but code).
    var exampleSpoken: String {
        switch self {
        case .code: return "run npm test dash dash watch in the api folder"
        default: return "hey sam thanks for the update ill look at it tomorrow morning"
        }
    }

    /// What Hark writes in this tone.
    var example: String {
        switch self {
        case .formal: return "Hi Sam, thank you for the update. I will look at it tomorrow morning."
        case .neutral: return "Hey Sam, thanks for the update. I'll look at it tomorrow morning."
        case .casual: return "Hey Sam, thanks for the update, I'll look at it tomorrow morning"
        case .veryCasual: return "hey sam thanks for the update, ill look at it tomorrow morning"
        case .code: return "run npm test --watch in the api folder"
        }
    }
}

extension LLMBackend {
    /// "Apple Intelligence" / "MLX".
    var shortLabel: String {
        switch self {
        case .appleFoundation: return "Apple Intelligence"
        case .mlx: return "MLX"
        }
    }
}

extension SpeedTier {
    /// Bars lit in a `SpeedMeter`: 4 instant, 3 fast, 2 moderate, 1 slow.
    var bars: Int { 4 - rawValue }
}

extension HarkSettings {
    /// The selected speech model's display name ("Phonon-2").
    var speechModelName: String { ModelCatalog.speechSpec(for: speechModel).name }

    /// The selected cleanup model's display name: "Qwen3 0.6B", "Apple Intelligence",
    /// or the repo id for a custom model. Independent of the cleanup level.
    var cleanupModelSummary: String {
        if llmBackend == .appleFoundation { return "Apple Intelligence" }
        return ModelCatalog.cleanupSpec(for: mlxModelID)?.name ?? mlxModelID
    }

    /// What cleans up dictations right now: the model name when Full,
    /// otherwise "Light cleanup" / "No cleanup".
    var cleanupSummary: String {
        switch cleanupLevel {
        case .off: return "No cleanup"
        case .light: return "Light cleanup"
        case .full: return cleanupModelSummary
        }
    }
}

// MARK: - Dictation status

extension DictationController.Phase {
    /// Short status for pills and the sidebar footer: "Ready", "Listening",
    /// "Hands-free", "Command", "Polishing…", the loading message, or "Error".
    var statusLabel: String {
        switch self {
        case .idle: return "Ready"
        case .listening(let command, let handsFree):
            if command { return "Command" }
            return handsFree ? "Hands-free" : "Listening"
        case .processing: return "Polishing…"
        case .loading(let message): return message
        case .error: return "Error"
        }
    }

    /// The error or loading message, if any.
    var detail: String? {
        switch self {
        case .loading(let m), .error(let m): return m
        default: return nil
        }
    }

    var markState: HarkMark.State {
        switch self {
        case .idle, .error: return .idle
        case .listening: return .listening
        case .processing: return .processing
        case .loading: return .loading
        }
    }

    var pillKind: StatusPill.Kind {
        switch self {
        case .idle: return .positive
        case .listening, .processing: return .ember
        case .loading: return .neutral
        case .error: return .danger
        }
    }

    var isListening: Bool {
        if case .listening = self { return true }
        return false
    }

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

// MARK: - Formatters

/// Shared formatters so every page writes numbers, sizes and dates the same way.
///
///     Format.ms(entry.latency)          // "310 ms"
///     Format.dayHeader(entry.date)      // "Today", "Yesterday", "Mon 9 Nov"
enum Format {
    /// Seconds to "310 ms" (rounded). Under 1 ms shows "< 1 ms".
    static func ms(_ seconds: Double) -> String {
        let value = seconds * 1000
        if value > 0 && value < 1 { return "< 1 ms" }
        return "\(Int(value.rounded())) ms"
    }

    /// Whole milliseconds to "28 ms".
    static func ms(milliseconds: Int) -> String { "\(milliseconds) ms" }

    /// Audio length: "0.8 s", "4.2 s", "1:05".
    static func duration(_ seconds: Double) -> String {
        if seconds < 60 { return String(format: "%.1f s", seconds) }
        return clock(seconds)
    }

    /// Timer style "0:04", "12:30".
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Time saved and other longer spans: "45 s", "12 min", "3 h 5 min".
    static func minutes(_ minutes: Double) -> String {
        if minutes < 1 { return "\(Int((minutes * 60).rounded())) s" }
        let m = Int(minutes.rounded())
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// Bytes on disk: "330 MB", "2.1 GB".
    static func bytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// A catalog download size in MB: "450 MB", "2.2 GB".
    static func megabytes(_ mb: Int) -> String {
        mb >= 1000 ? String(format: "%.1f GB", Double(mb) / 1000) : "\(mb) MB"
    }

    /// Grouped integer: "6,120".
    static func number(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    /// Compact count for tight tiles: "980", "6.1k", "1.2M".
    static func compact(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }

    /// 0.42 -> "42%".
    static func percent(_ fraction: Double) -> String {
        "\(Int((max(0, min(1, fraction)) * 100).rounded()))%"
    }

    /// "just now", "2 min ago", "3 h ago", "yesterday", "4 days ago".
    static func relative(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 45 { return "just now" }
        return relativeFormatter.localizedString(for: date, relativeTo: now)
    }

    /// Day-group header: "Today", "Yesterday", "Mon 9 Nov" (adds the year if not this year).
    static func dayHeader(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return "Today" }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: y) { return "Yesterday" }
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: now)
        return date.formatted(sameYear ? .dateTime.weekday(.abbreviated).day().month(.abbreviated)
                                       : .dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
    }

    /// Clock time in the user's locale: "14:05" or "2:05 PM".
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()
}
