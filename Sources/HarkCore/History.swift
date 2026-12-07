import Foundation

public struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var date: Date
    public var raw: String
    public var text: String
    public var appName: String?
    public var bundleID: String?
    public var audioSeconds: Double
    /// Key-up to text-inserted, in seconds.
    public var latency: Double
    public var asrSeconds: Double
    public var cleanupSeconds: Double
    public var usedLLM: Bool
    public var isCommand: Bool

    public init(date: Date = Date(), raw: String, text: String, appName: String?, bundleID: String?, audioSeconds: Double, latency: Double, asrSeconds: Double, cleanupSeconds: Double, usedLLM: Bool, isCommand: Bool = false) {
        self.date = date
        self.raw = raw
        self.text = text
        self.appName = appName
        self.bundleID = bundleID
        self.audioSeconds = audioSeconds
        self.latency = latency
        self.asrSeconds = asrSeconds
        self.cleanupSeconds = cleanupSeconds
        self.usedLLM = usedLLM
        self.isCommand = isCommand
    }

    public var wordCount: Int { RuleCleaner.wordCount(text) }
}

public struct UsageStats: Sendable {
    public var totalWords: Int
    public var totalAudioSeconds: Double
    public var sessions: Int
    public var medianLatency: Double

    /// Speaking speed in words per minute.
    public var wordsPerMinute: Double {
        totalAudioSeconds > 0 ? Double(totalWords) / (totalAudioSeconds / 60) : 0
    }

    /// Minutes saved vs typing at `typingWPM`.
    public func minutesSaved(typingWPM: Double = 40) -> Double {
        max(0, Double(totalWords) / typingWPM - totalAudioSeconds / 60)
    }

    public init(entries: [HistoryEntry]) {
        totalWords = entries.reduce(0) { $0 + $1.wordCount }
        totalAudioSeconds = entries.reduce(0) { $0 + $1.audioSeconds }
        sessions = entries.count
        let lat = entries.map(\.latency).sorted()
        medianLatency = lat.isEmpty ? 0 : lat[lat.count / 2]
    }
}
