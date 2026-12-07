import SwiftUI
import HarkCore

/// Cleanup page: the cleanup level (Off / Light / Full), a before/after
/// example for the selected level, and when Full, which model runs and when,
/// plus the model's instructions (editable).
/// The model itself is chosen on the Models page; the default tone on Styles.
struct CleanupPage: View {
    @EnvironmentObject private var controller: DictationController
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var library: ModelLibrary
    @EnvironmentObject private var router: Router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var level: CleanupLevel { store.settings.cleanupLevel }

    var body: some View {
        PageScaffold(title: "Cleanup", subtitle: "How much Hark tidies up what you said.") {
            levelCards
            CleanupExampleCard(level: level)
            if level == .full {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    modelSection
                    instructionsSection
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                commandNote
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.layout(reduceMotion: reduceMotion), value: level)
    }

    // MARK: Level

    private var levelCards: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            ForEach(CleanupLevel.allCases) { option in
                ChoiceCard(isSelected: level == option) {
                    store.settings.cleanupLevel = option
                } content: {
                    Text(option.shortLabel).textStyle(.title)
                    Text(option.summary)
                        .textStyle(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Theme.Space.s)
                    Text(option.latencyHint(cleanupMs: option == .full ? cleanupMs : nil))
                        .textStyle(.mono)
                        .foregroundStyle(Theme.ink3)
                }
                .accessibilityLabel("\(option.shortLabel). \(option.summary)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Typical latency of the selected cleanup model: this Mac's median when
    /// known, otherwise the catalog reference.
    private var cleanupMs: Int? {
        let s = store.settings
        let id = s.llmBackend == .appleFoundation && SetupAppleIntelligence.status.available
            ? ModelCatalog.appleCleanupID : s.mlxModelID
        if let measured = library.speed.median(for: id) { return Int((measured.seconds * 1000).rounded()) }
        return ModelCatalog.cleanupSpec(for: id)?.typicalMs
    }

    // MARK: Full: model and behaviour

    private var modelSection: some View {
        CardSection("Local model") {
            modelLinkRow
            RowDivider()
            SettingToggle("Only use the model when needed",
                          subtitle: "For self-corrections, spoken lists, numbers in words, run-ons and email.",
                          isOn: $store.settings.smartLLM)
            RowDivider()
            SettingRow(title: "Skip short dictations",
                       subtitle: "Below this many words, the rules are enough.") {
                HStack(spacing: Theme.Space.s) {
                    Text("\(store.settings.llmMinWords) \(store.settings.llmMinWords == 1 ? "word" : "words")")
                        .font(Theme.Font.mono)
                        .foregroundStyle(Theme.ink)
                        .monospacedDigit()
                    Stepper("Skip the model below \(store.settings.llmMinWords) words",
                            value: $store.settings.llmMinWords, in: 0...20)
                        .labelsHidden()
                }
            }
            RowDivider()
            SettingRow(title: "Free memory when idle",
                       subtitle: usesAppleModel ? "Apple Intelligence manages its own memory."
                                                : "It reloads the moment you press the key, while you speak.") {
                Picker("Free memory when idle", selection: $store.settings.llmUnloadAfterMinutes) {
                    Text("After 1 minute").tag(1)
                    Text("After 5 minutes").tag(5)
                    Text("After 30 minutes").tag(30)
                    Divider()
                    Text("Never").tag(0)
                }
                .labelsHidden()
                .fixedSize()
                .disabled(usesAppleModel)
            }
        }
    }

    // MARK: Full: instructions

    /// The model's instructions, editable. Stored only when they differ from
    /// the built-in ones, so an untouched prompt keeps getting improvements.
    private var instructionsSection: some View {
        CardSection("Instructions", padding: Theme.Space.l) {
            HarkTextEditor(text: instructionsBinding,
                           placeholder: "Empty uses the built-in instructions.",
                           minHeight: 168)
            Text("Hark adds the style for the app you're in, your dictionary spellings and snippet phrases after these. Small models follow short, plain rules best.")
                .textStyle(.caption)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            if store.settings.cleanupInstructions != nil {
                Button("Reset to default") { store.settings.cleanupInstructions = nil }
                    .buttonStyle(.harkLink)
            }
        }
    }

    private var instructionsBinding: Binding<String> {
        Binding {
            store.settings.cleanupInstructions ?? Prompts.defaultCleanupInstructions
        } set: { text in
            store.settings.cleanupInstructions = text == Prompts.defaultCleanupInstructions ? nil : text
        }
    }

    private var usesAppleModel: Bool {
        store.settings.llmBackend == .appleFoundation && SetupAppleIntelligence.status.available
    }

    /// "Model  Qwen3 0.6B ›", clicking goes to Models. Shows a running download.
    private var modelLinkRow: some View {
        Button { router.route = .models } label: {
            HoverRow(minHeight: 48) { _ in
                VStack(alignment: .leading, spacing: 2) {
                    Text("Model").textStyle(.body)
                    if let download = controller.cleanupDownload {
                        Text(download.label).textStyle(.caption).lineLimit(1)
                    } else if let fallback = appleFallbackNote {
                        Text(fallback).textStyle(.caption).lineLimit(1)
                    } else {
                        Text("Runs on the GPU, alongside speech on the Neural Engine.").textStyle(.caption).lineLimit(1)
                    }
                }
                Spacer(minLength: Theme.Space.m)
                if let download = controller.cleanupDownload {
                    HStack(spacing: Theme.Space.s) {
                        ProgressBar(value: download.fraction).frame(width: 64)
                        Text(Format.percent(download.fraction))
                            .textStyle(.mono)
                            .monospacedDigit()
                            .frame(width: 32, alignment: .trailing)
                    }
                }
                Text(effectiveModelName)
                    .font(Theme.Font.body.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Model: \(effectiveModelName). Change on the Models page.")
    }

    /// The model that actually runs: the MLX model when Apple Intelligence is
    /// chosen but unavailable (`CleanupModelFactory` falls back to it).
    private var effectiveModelName: String {
        let s = store.settings
        if s.llmBackend == .appleFoundation && !SetupAppleIntelligence.status.available {
            return ModelCatalog.cleanupSpec(for: s.mlxModelID)?.name ?? s.mlxModelID
        }
        return s.cleanupModelSummary
    }

    /// When Apple Intelligence is chosen but unavailable, the MLX model runs instead.
    private var appleFallbackNote: String? {
        guard store.settings.llmBackend == .appleFoundation, !SetupAppleIntelligence.status.available else { return nil }
        return "Apple Intelligence is unavailable, so this runs instead."
    }

    // MARK: Not Full

    private var commandNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.ink3)
                .accessibilityHidden(true)
            Text("Commands (⇧ + \(store.settings.triggerKey.shortLabel)) still use \(effectiveModelName) when you ask for one.")
                .textStyle(.caption)
            Button { router.route = .models } label: {
                Text("Models").font(Theme.Font.caption.weight(.medium))
            }
            .buttonStyle(.harkLink)
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - Before / after

/// The same messy sentence and what the selected level writes, cross-fading
/// between levels. The Light output is computed by the real `RuleCleaner`.
private struct CleanupExampleCard: View {
    let level: CleanupLevel

    /// What the speaker says.
    private static let spoken = "um so let's meet tuesday no wait wednesday at uh three pm"
    /// What the speech model writes (punctuated and cased, numbers as words).
    private static let transcript = "Um so let's meet Tuesday, no wait, Wednesday at uh three PM."
    /// What the rules make of it (the same code that runs on every dictation).
    private static let ruled = RuleCleaner.postprocess(RuleCleaner.preprocess(transcript),
                                                       dictionary: [], snippets: [], tone: .neutral)
    /// What the model writes.
    private static let polished = "Let's meet Wednesday at 3 PM."

    private var output: String {
        switch level {
        case .off: return Self.transcript
        case .light: return Self.ruled
        case .full: return Self.polished
        }
    }

    private var note: String {
        switch level {
        case .off: return "Exactly what the speech model heard."
        case .light: return "Fillers gone. The correction stays as you said it."
        case .full: return "The correction is resolved and the model writes the time as digits."
        }
    }

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("You say")
                } icon: {
                    Image(systemName: "waveform")
                }
                .labelStyle(CleanupExampleLabelStyle())
                Text("“\(Self.spoken)”")
                    .textStyle(.caption)
                    .italic()
            }
            .padding(.horizontal, Theme.Space.l)
            .padding(.top, 14)
            .padding(.bottom, Theme.Space.m)

            RowDivider(inset: 0)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: Theme.Space.s) {
                    Label {
                        Text("Hark writes")
                    } icon: {
                        Image(systemName: "text.cursor")
                    }
                    .labelStyle(CleanupExampleLabelStyle())
                    Spacer(minLength: 0)
                    StatusPill(level.shortLabel, kind: level == .off ? .neutral : .ember)
                }
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(output)
                            .textStyle(.transcriptLarge)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(note)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.ink3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(level)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, Theme.Space.l)
            .padding(.top, Theme.Space.m)
            .padding(.bottom, 14)
            .background(Theme.well.opacity(0.5))
        }
        .animation(Theme.Motion.reduced, value: level)
        .accessibilityElement(children: .combine)
    }
}

private struct CleanupExampleLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Theme.ink3)
            configuration.title
                .textStyle(.eyebrow)
        }
    }
}
