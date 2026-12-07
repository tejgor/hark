import Foundation
import HarkCore

/// Synthetic data for `Hark --snapshot` and previews. Never reads the user's
/// real settings, history or model folders.
@MainActor
enum SampleData {
    // MARK: Settings

    static let dictionary: [DictionaryEntry] = [
        DictionaryEntry(written: "Kubernetes", spoken: ["cooper netties", "cube or nettys"]),
        DictionaryEntry(written: "Hark", spoken: ["hard", "heart"]),
        DictionaryEntry(written: "SwiftUI", spoken: ["swift you eye"]),
        DictionaryEntry(written: "Anaïs Okafor", spoken: ["anna ease okafor"]),
        DictionaryEntry(written: "PostgreSQL"),
    ]

    static let snippets: [Snippet] = [
        Snippet(trigger: "my calendar link", expansion: "https://cal.com/sam-rivera/30min"),
        Snippet(trigger: "home address", expansion: "14 Harbour Lane, Flat 3\nBristol BS1 5TY\nUnited Kingdom"),
        Snippet(trigger: "sign off", expansion: "Thanks,\nSam\n\nSam Rivera · Product Engineer"),
    ]

    /// Full cleanup with Qwen3 0.6B, the sample dictionary and snippets, default app styles.
    static func settings() -> HarkSettings {
        var s = HarkSettings()
        s.dictionary = dictionary
        s.snippets = snippets
        return s
    }

    // MARK: History

    private struct Sample {
        let minutesAgo: Double
        let app: String
        let bundleID: String
        let raw: String
        let text: String
        var audio: Double
        var asrMs: Double = 28
        var cleanupMs: Double = 0.4
        var llm = false
        var command = false
    }

    private static let samples: [Sample] = [
        Sample(minutesAgo: 2, app: "Slack", bundleID: "com.tinyspeck.slackmacgap",
               raw: "um can we push the design review to thursday no wait friday morning",
               text: "Can we push the design review to Friday morning?", audio: 4.1, asrMs: 27, cleanupMs: 58, llm: true),
        Sample(minutesAgo: 9, app: "Xcode", bundleID: "com.apple.dt.Xcode",
               raw: "make the sidebar width a constant called sidebar width",
               text: "Make the sidebar width a constant called sidebarWidth", audio: 3.2, asrMs: 25, cleanupMs: 61, llm: true),
        Sample(minutesAgo: 26, app: "Mail", bundleID: "com.apple.mail",
               raw: "hi priya thanks for sending the contract over ive read through it and the only thing id change is the payment terms we usually do thirty days not fourteen let me know if that works and we can sign this week",
               text: "Hi Priya, thanks for sending the contract over. I've read through it, and the only thing I'd change is the payment terms: we usually do 30 days, not 14. Let me know if that works and we can sign this week.",
               audio: 13.8, asrMs: 41, cleanupMs: 212, llm: true),
        Sample(minutesAgo: 47, app: "Messages", bundleID: "com.apple.MobileSMS",
               raw: "running ten minutes late sorry", text: "running 10 minutes late sorry", audio: 1.9, asrMs: 22, cleanupMs: 0.3),
        Sample(minutesAgo: 95, app: "Notes", bundleID: "com.apple.Notes",
               raw: "groceries oat milk eggs uh sourdough coffee beans and limes",
               text: "Groceries: oat milk, eggs, sourdough, coffee beans and limes.", audio: 5.6, asrMs: 30, cleanupMs: 64, llm: true),
        Sample(minutesAgo: 140, app: "Slack", bundleID: "com.tinyspeck.slackmacgap",
               raw: "make this more polite", text: "Would you mind taking another look at this when you get a chance? Thanks.",
               audio: 1.7, asrMs: 21, cleanupMs: 340, llm: true, command: true),
        Sample(minutesAgo: 60 * 20, app: "Xcode", bundleID: "com.apple.dt.Xcode",
               raw: "todo handle the case where the model is still downloading",
               text: "TODO: handle the case where the model is still downloading", audio: 3.4, asrMs: 26, cleanupMs: 0.5),
        Sample(minutesAgo: 60 * 22, app: "Slack", bundleID: "com.tinyspeck.slackmacgap",
               raw: "sounds good", text: "Sounds good", audio: 0.9, asrMs: 18, cleanupMs: 0.2),
        Sample(minutesAgo: 60 * 26, app: "Mail", bundleID: "com.apple.mail",
               raw: "hi team quick update the beta goes out on monday please send me any last fixes by friday at noon",
               text: "Hi team, quick update: the beta goes out on Monday. Please send me any last fixes by Friday at noon.",
               audio: 7.2, asrMs: 33, cleanupMs: 96, llm: true),
        Sample(minutesAgo: 60 * 28, app: "Safari", bundleID: "com.apple.Safari",
               raw: "best ramen near kings cross", text: "best ramen near Kings Cross", audio: 1.6, asrMs: 20, cleanupMs: 0.3),
        Sample(minutesAgo: 60 * 47, app: "Notes", bundleID: "com.apple.Notes",
               raw: "idea for the onboarding flow show the hotkey first then the permissions then let people try it right there in the window",
               text: "Idea for the onboarding flow: show the hotkey first, then the permissions, then let people try it right there in the window.",
               audio: 8.4, asrMs: 35, cleanupMs: 118, llm: true),
        Sample(minutesAgo: 60 * 50, app: "Messages", bundleID: "com.apple.MobileSMS",
               raw: "happy birthday hope you have the best day", text: "happy birthday hope you have the best day",
               audio: 2.3, asrMs: 23, cleanupMs: 0.3),
        Sample(minutesAgo: 60 * 52, app: "Xcode", bundleID: "com.apple.dt.Xcode",
               raw: "rename this to history store", text: "HistoryStore", audio: 1.5, asrMs: 21, cleanupMs: 290, llm: true, command: true),
        Sample(minutesAgo: 60 * 75, app: "Slack", bundleID: "com.tinyspeck.slackmacgap",
               raw: "the cooper netties cluster is back up the fix was the memory limit on the ingest pods",
               text: "The Kubernetes cluster is back up. The fix was the memory limit on the ingest pods.",
               audio: 5.9, asrMs: 31, cleanupMs: 0.6),
        Sample(minutesAgo: 60 * 98, app: "Mail", bundleID: "com.apple.mail",
               raw: "thanks so much for the intro ill reach out to them this week",
               text: "Thanks so much for the intro. I'll reach out to them this week.", audio: 3.6, asrMs: 27, cleanupMs: 0.4),
        Sample(minutesAgo: 60 * 101, app: "Notes", bundleID: "com.apple.Notes",
               raw: "questions for the landlord one when is the boiler service two can we paint the hallway three parking permit",
               text: "Questions for the landlord:\n1. When is the boiler service?\n2. Can we paint the hallway?\n3. Parking permit",
               audio: 7.9, asrMs: 34, cleanupMs: 141, llm: true),
        Sample(minutesAgo: 60 * 122, app: "Slack", bundleID: "com.tinyspeck.slackmacgap",
               raw: "lgtm ship it", text: "LGTM, ship it", audio: 1.1, asrMs: 19, cleanupMs: 0.2),
        Sample(minutesAgo: 60 * 125, app: "Xcode", bundleID: "com.apple.dt.Xcode",
               raw: "the preview seam sets the published state directly so snapshots never run the pipeline",
               text: "The preview seam sets the published state directly, so snapshots never run the pipeline.",
               audio: 5.1, asrMs: 29, cleanupMs: 0.5),
        Sample(minutesAgo: 60 * 147, app: "Messages", bundleID: "com.apple.MobileSMS",
               raw: "on my way", text: "on my way", audio: 0.8, asrMs: 17, cleanupMs: 0.2),
        Sample(minutesAgo: 60 * 150, app: "Mail", bundleID: "com.apple.mail",
               raw: "dear doctor patel id like to book a follow up appointment for next week tuesday or wednesday afternoon works best",
               text: "Dear Dr. Patel, I'd like to book a follow-up appointment for next week. Tuesday or Wednesday afternoon works best.",
               audio: 7.0, asrMs: 32, cleanupMs: 104, llm: true),
        Sample(minutesAgo: 60 * 170, app: "Notes", bundleID: "com.apple.Notes",
               raw: "book flights for march", text: "Book flights for March", audio: 1.4, asrMs: 20, cleanupMs: 0.3),
        Sample(minutesAgo: 60 * 194, app: "Slack", bundleID: "com.tinyspeck.slackmacgap",
               raw: "can someone with access to the billing dashboard check why the invoice for acme went out twice",
               text: "Can someone with access to the billing dashboard check why the invoice for Acme went out twice?",
               audio: 5.4, asrMs: 30, cleanupMs: 71, llm: true),
        Sample(minutesAgo: 60 * 197, app: "Safari", bundleID: "com.apple.Safari",
               raw: "swift charts bar mark corner radius", text: "Swift Charts BarMark corner radius", audio: 2.2, asrMs: 23, cleanupMs: 0.3),
        Sample(minutesAgo: 60 * 220, app: "Xcode", bundleID: "com.apple.dt.Xcode",
               raw: "fix the off by one in the day grouping", text: "Fix the off-by-one in the day grouping", audio: 2.6, asrMs: 24, cleanupMs: 0.4),
        Sample(minutesAgo: 60 * 236, app: "Mail", bundleID: "com.apple.mail",
               raw: "attached is the q3 report let me know if you have questions",
               text: "Attached is the Q3 report. Let me know if you have questions.", audio: 3.5, asrMs: 26, cleanupMs: 0.4),
    ]

    /// About 25 entries over the last 10 days across several apps, newest first.
    static func history(now: Date = Date()) -> [HistoryEntry] {
        samples.map { s in
            let asr = s.asrMs / 1000
            let cleanup = s.cleanupMs / 1000
            // Key-up to text: ~120 ms tail capture + speech + cleanup + ~15 ms paste.
            let latency = 0.12 + asr + cleanup + 0.015 + s.audio * 0.004
            return HistoryEntry(date: now.addingTimeInterval(-s.minutesAgo * 60), raw: s.raw, text: s.text,
                                appName: s.app, bundleID: s.bundleID, audioSeconds: s.audio, latency: latency,
                                asrSeconds: asr, cleanupSeconds: cleanup, usedLLM: s.llm, isCommand: s.command)
        }
    }

    // MARK: Models

    /// Parakeet Ultra, Phonon-2, Qwen3 0.6B and a custom model installed; Qwen3
    /// 1.7B partly downloaded; the rest not downloaded. Some measured speeds.
    static func library() -> ModelLibrary {
        let mb: Int64 = 1_000_000
        let speech: [ModelLibrary.SpeechEntry] = SpeechModelID.allCases.map { id in
            switch id {
            case .phonon2: return .init(id: id, bytes: 338 * mb, installed: true)
            case .parakeetUltra: return .init(id: id, bytes: 632 * mb, installed: true)
            default: return .init(id: id, bytes: 0, installed: false)
            }
        }
        var cleanup: [ModelLibrary.CleanupEntry] = ModelCatalog.cleanup.map { spec in
            switch spec.id {
            case "mlx-community/Qwen3-0.6B-4bit": return .init(id: spec.id, spec: spec, bytes: 351 * mb, complete: true)
            case "mlx-community/Qwen3-1.7B-4bit": return .init(id: spec.id, spec: spec, bytes: 412 * mb, complete: false)
            default: return .init(id: spec.id, spec: spec, bytes: 0, complete: false)
            }
        }
        cleanup.append(.init(id: "mlx-community/Llama-3.2-1B-Instruct-4bit", spec: nil, bytes: 712 * mb, complete: true))
        var speed = ModelSpeedLog()
        for s in [0.031, 0.029, 0.034, 0.027, 0.030] { speed.record(s, for: SpeechModelID.phonon2.speedKey) }
        for s in [0.051, 0.057, 0.054] { speed.record(s, for: SpeechModelID.parakeetUltra.speedKey) }
        for s in [0.066, 0.058, 0.074, 0.061] { speed.record(s, for: "mlx-community/Qwen3-0.6B-4bit") }
        return ModelLibrary(preview: cleanup, speech: speech, speed: speed)
    }

    /// Nothing downloaded yet (first launch).
    static func emptyLibrary() -> ModelLibrary {
        ModelLibrary(preview: ModelCatalog.cleanup.map { .init(id: $0.id, spec: $0, bytes: 0, complete: false) },
                     speech: SpeechModelID.allCases.map { .init(id: $0, bytes: 0, installed: false) })
    }
}
