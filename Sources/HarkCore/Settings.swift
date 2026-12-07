import Foundation

/// How the text should sound, chosen per app.
public enum Tone: String, Codable, CaseIterable, Identifiable, Sendable {
    case formal, neutral, casual, veryCasual, code

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .formal: return "Formal"
        case .neutral: return "Neutral"
        case .casual: return "Casual"
        case .veryCasual: return "Very casual"
        case .code: return "Code / terminal"
        }
    }

    /// One line handed to the cleanup model.
    public var promptHint: String {
        switch self {
        case .formal:
            return "Formal and polished: full sentences, correct capitalization and punctuation. Suitable for email."
        case .neutral:
            return "Neutral: proper capitalization and punctuation, keep the speaker's phrasing."
        case .casual:
            return "Casual chat: keep it conversational, light punctuation, contractions are fine."
        case .veryCasual:
            return "Very casual texting: mostly lowercase, no trailing period, keep it short and natural."
        case .code:
            return "Technical context (code editor or terminal): keep identifiers, file names, flags and commands exactly; use backticks only if the speaker says 'backtick'; no trailing period on a single short phrase."
        }
    }
}

public enum CleanupLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Raw Phonon-2 output (it already has punctuation and casing).
    case off
    /// Deterministic rules only: fillers, stutters, "scratch that", voice commands, dictionary, snippets. ~0 ms.
    case light
    /// Rules plus a local LLM pass for self-corrections, grammar, lists, numbers and tone.
    case full

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .off: return "Off (raw transcript)"
        case .light: return "Light (rules, instant)"
        case .full: return "Full (rules + local LLM)"
        }
    }
}

public enum LLMBackend: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Apple's on-device Foundation Model (macOS 26+, Apple Intelligence on). No download.
    case appleFoundation
    /// Any MLX model from Hugging Face (default Qwen3 1.7B 4-bit), on the GPU.
    case mlx

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .appleFoundation: return "Apple Intelligence (on-device, no download)"
        case .mlx: return "MLX model (downloaded, on-device GPU)"
        }
    }
}

/// A word or name the transcriber tends to get wrong.
/// `written` is the correct form. `spoken` lists the ways Phonon-2 has been
/// heard writing it ("cooper netties" -> "Kubernetes"). With no `spoken`
/// variants the entry just fixes capitalization and is passed to the LLM as a
/// spelling hint.
public struct DictionaryEntry: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var written: String
    public var spoken: [String]

    public init(written: String, spoken: [String] = []) {
        self.written = written
        self.spoken = spoken
    }
}

/// Say the trigger phrase, get the expansion ("my calendar link" -> URL).
public struct Snippet: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var trigger: String
    public var expansion: String

    public init(trigger: String, expansion: String) {
        self.trigger = trigger
        self.expansion = expansion
    }
}

public struct AppStyle: Codable, Hashable, Identifiable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String
    public var tone: Tone

    public init(bundleID: String, name: String, tone: Tone) {
        self.bundleID = bundleID
        self.name = name
        self.tone = tone
    }

    public static let defaults: [AppStyle] = [
        AppStyle(bundleID: "com.apple.mail", name: "Mail", tone: .formal),
        AppStyle(bundleID: "com.microsoft.Outlook", name: "Outlook", tone: .formal),
        AppStyle(bundleID: "com.superhuman.electron", name: "Superhuman", tone: .formal),
        AppStyle(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", tone: .casual),
        AppStyle(bundleID: "com.microsoft.teams2", name: "Teams", tone: .casual),
        AppStyle(bundleID: "com.apple.MobileSMS", name: "Messages", tone: .veryCasual),
        AppStyle(bundleID: "net.whatsapp.WhatsApp", name: "WhatsApp", tone: .veryCasual),
        AppStyle(bundleID: "com.hnc.Discord", name: "Discord", tone: .veryCasual),
        AppStyle(bundleID: "ru.keepcoder.Telegram", name: "Telegram", tone: .veryCasual),
        AppStyle(bundleID: "com.apple.dt.Xcode", name: "Xcode", tone: .code),
        AppStyle(bundleID: "com.microsoft.VSCode", name: "VS Code", tone: .code),
        AppStyle(bundleID: "com.todesktop.230313mzl4w4u92", name: "Cursor", tone: .code),
        AppStyle(bundleID: "dev.zed.Zed", name: "Zed", tone: .code),
        AppStyle(bundleID: "com.apple.Terminal", name: "Terminal", tone: .code),
        AppStyle(bundleID: "com.googlecode.iterm2", name: "iTerm", tone: .code),
        AppStyle(bundleID: "dev.warp.Warp-Stable", name: "Warp", tone: .code),
        AppStyle(bundleID: "com.mitchellh.ghostty", name: "Ghostty", tone: .code),
    ]
}

public struct HarkSettings: Codable, Equatable, Sendable {
    public var triggerKey: TriggerKey = .fn
    public var cleanupLevel: CleanupLevel = .full
    public var llmBackend: LLMBackend = .mlx
    /// Any MLX-format chat model on Hugging Face. 0.6B 4-bit is ~350 MB resident;
    /// 1.7B is ~1 GB, no better at cleanup on the test set but much better at commands.
    public var mlxModelID: String = "mlx-community/Qwen3-0.6B-4bit"
    /// Speech-to-text model. Parakeet Ultra unless the user picks another
    /// (saved settings keep the model they have).
    public var speechModel: SpeechModelID = .parakeetUltra
    public var defaultTone: Tone = .neutral
    public var appStyles: [AppStyle] = AppStyle.defaults
    public var dictionary: [DictionaryEntry] = []
    public var snippets: [Snippet] = []
    public var playSounds: Bool = true
    /// Mute the Mac's audio output while listening (music, video), and restore it after.
    public var muteOutputWhileListening: Bool = true
    public var showLivePreview: Bool = true
    /// Keep the audio engine running so recording starts with zero latency.
    /// macOS shows the orange mic indicator the whole time when this is on.
    public var keepMicWarm: Bool = false
    /// CoreAudio device UID, nil = system default input.
    public var inputDeviceUID: String? = nil
    public var restoreClipboard: Bool = true
    public var saveHistory: Bool = true
    public var historyLimit: Int = 1000
    /// Skip the LLM for very short utterances ("yes", "sounds good") where rules are enough.
    public var llmMinWords: Int = 4
    /// Only call the LLM when the rules cannot handle the transcript (see CleanupRouter).
    public var smartLLM: Bool = true
    /// Free the LLM's memory after this many idle minutes (0 = keep loaded).
    /// It is reloaded as soon as you press the dictation key, while you speak.
    public var llmUnloadAfterMinutes: Int = 5
    /// The user's own cleanup instructions, replacing `Prompts.defaultCleanupInstructions`.
    /// nil = the built-in prompt (so improvements to it still arrive).
    public var cleanupInstructions: String? = nil
    /// The model command mode uses (see `CommandModelChoice.pick`).
    public var commandModel: CommandModelPreference = .automatic

    public init() {}

    public func tone(forBundleID bundleID: String?) -> Tone {
        guard let bundleID else { return defaultTone }
        return appStyles.first(where: { $0.bundleID == bundleID })?.tone ?? defaultTone
    }

    // Tolerant decoding: new fields fall back to defaults instead of wiping settings.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HarkSettings()
        triggerKey = (try? c.decodeIfPresent(TriggerKey.self, forKey: .triggerKey)) ?? d.triggerKey
        cleanupLevel = (try? c.decodeIfPresent(CleanupLevel.self, forKey: .cleanupLevel)) ?? d.cleanupLevel
        llmBackend = (try? c.decodeIfPresent(LLMBackend.self, forKey: .llmBackend)) ?? d.llmBackend
        mlxModelID = (try? c.decodeIfPresent(String.self, forKey: .mlxModelID)) ?? d.mlxModelID
        speechModel = (try? c.decodeIfPresent(SpeechModelID.self, forKey: .speechModel)) ?? d.speechModel
        defaultTone = (try? c.decodeIfPresent(Tone.self, forKey: .defaultTone)) ?? d.defaultTone
        appStyles = (try? c.decodeIfPresent([AppStyle].self, forKey: .appStyles)) ?? d.appStyles
        dictionary = (try? c.decodeIfPresent([DictionaryEntry].self, forKey: .dictionary)) ?? d.dictionary
        snippets = (try? c.decodeIfPresent([Snippet].self, forKey: .snippets)) ?? d.snippets
        playSounds = (try? c.decodeIfPresent(Bool.self, forKey: .playSounds)) ?? d.playSounds
        muteOutputWhileListening = (try? c.decodeIfPresent(Bool.self, forKey: .muteOutputWhileListening)) ?? d.muteOutputWhileListening
        showLivePreview = (try? c.decodeIfPresent(Bool.self, forKey: .showLivePreview)) ?? d.showLivePreview
        keepMicWarm = (try? c.decodeIfPresent(Bool.self, forKey: .keepMicWarm)) ?? d.keepMicWarm
        inputDeviceUID = (try? c.decodeIfPresent(String.self, forKey: .inputDeviceUID)) ?? d.inputDeviceUID
        restoreClipboard = (try? c.decodeIfPresent(Bool.self, forKey: .restoreClipboard)) ?? d.restoreClipboard
        saveHistory = (try? c.decodeIfPresent(Bool.self, forKey: .saveHistory)) ?? d.saveHistory
        historyLimit = (try? c.decodeIfPresent(Int.self, forKey: .historyLimit)) ?? d.historyLimit
        llmMinWords = (try? c.decodeIfPresent(Int.self, forKey: .llmMinWords)) ?? d.llmMinWords
        smartLLM = (try? c.decodeIfPresent(Bool.self, forKey: .smartLLM)) ?? d.smartLLM
        llmUnloadAfterMinutes = (try? c.decodeIfPresent(Int.self, forKey: .llmUnloadAfterMinutes)) ?? d.llmUnloadAfterMinutes
        cleanupInstructions = (try? c.decodeIfPresent(String.self, forKey: .cleanupInstructions)) ?? d.cleanupInstructions
        commandModel = (try? c.decodeIfPresent(CommandModelPreference.self, forKey: .commandModel)) ?? d.commandModel
    }
}
