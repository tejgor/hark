import Cocoa
import Combine
import HarkCore

/// Ties it together: hotkey -> mic -> speech model (ANE) -> rules -> LLM (GPU) -> paste.
@MainActor
final class DictationController: ObservableObject {
    enum Phase: Equatable {
        case loading(String)
        case idle
        case listening(command: Bool, handsFree: Bool)
        case processing
        case error(String)
    }

    @Published private(set) var phase: Phase = .loading("Starting…") {
        didSet {
            var wasListening = false
            if case .listening = oldValue { wasListening = true }
            if wasListening != isListening { listeningChanged(isListening) }
        }
    }
    @Published private(set) var livePreview = ""
    @Published private(set) var level: Float = 0
    @Published private(set) var lastResult: HistoryEntry?
    @Published private(set) var cleanupModelName: String?
    /// The speech model in use (it can differ from the setting while a new one loads).
    @Published private(set) var activeSpeechModel: SpeechModelID?

    struct DownloadStatus: Equatable {
        let label: String
        let fraction: Double
        /// Whole percents: downloads report progress hundreds of times a
        /// second, and only a visible change should be published.
        init(label: String, fraction: Double) {
            self.label = label
            self.fraction = fraction >= 1 ? 1 : (fraction * 100).rounded(.down) / 100
        }
    }
    /// Set while a speech or cleanup model downloads or loads.
    @Published private(set) var speechDownload: DownloadStatus?
    @Published private(set) var cleanupDownload: DownloadStatus?
    /// Why the last speech-model switch failed (the previous model stays in use).
    @Published private(set) var speechLoadError: String?
    /// This command edits the text Hark just pasted (nothing was selected).
    @Published private(set) var editingLastPaste = false

    let settingsStore: SettingsStore
    let history: HistoryStore
    let downloader = ModelDownloader()

    private let recorder = AudioRecorder()
    private var speech: SpeechEngine?
    private var speechLoad: Task<Void, Never>?
    private let hotkeys = HotkeyMonitor()
    private var cleanupModel: CleanupModel?
    /// Used by command mode (see `CommandModelChoice`): Apple's model or the
    /// most capable MLX model on disk. The cleanup model when that is the pick.
    private var commandModel: CleanupModel?
    private lazy var hud = HUDController(controller: self)

    private var target = TextInserter.Target(bundleID: nil, appName: nil, pid: nil)
    private var commandSelection: String?
    private var isCommand = false
    /// What Hark pasted last, for a command that follows it with nothing selected.
    private let pastes = PasteTracker()
    /// Selecting (or locating) that paste, started at key-down while the user speaks.
    private var editPrep: Task<LastPasteEditor.Prepared, Never>?
    private var previewTimer: Timer?
    /// How long the audio engine took to start on the last key-down (0 when warm).
    private var micStartSeconds = 0.0
    private var unloadWork: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    private var settings: HarkSettings { settingsStore.settings }

    /// The app uses the shared stores; snapshots pass in-memory ones and never call `start()`.
    init(settingsStore: SettingsStore? = nil, history: HistoryStore? = nil) {
        self.settingsStore = settingsStore ?? .shared
        self.history = history ?? .shared
    }

    // MARK: - Lifecycle

    func start() {
        recorder.onLevel = { [weak self] lvl in
            // Only the HUD shows the level, and only while listening. With a warm
            // mic the tap never stops, and every publish re-evaluates each view
            // that observes the controller (the whole main window).
            DispatchQueue.main.async {
                guard let self, self.isListening else { return }
                self.level = lvl
            }
        }
        hotkeys.onEvent = { [weak self] e in self?.handle(e) }
        // Typing or clicking may move the caret: the last paste is no longer
        // where command mode would look for it.
        hotkeys.onUserInput = { [weak self] in MainActor.assumeIsolated { self?.pastes.invalidate() } }
        // ⌥⌘Z: kept (not passed to the app) only when Hark has a paste to take back.
        hotkeys.onUndoShortcut = { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pastes.mayUndo, self.phase != .processing else { return false }
                Task { await self.undoLastPaste() }
                return true
            }
        }
        hotkeys.triggerKey = settings.triggerKey

        observeSettings()

        Task { await bootstrap() }
    }

    /// Re-wires what depends on a setting when it changes.
    private func observeSettings() {
        // `$settings` emits from willSet, while `settings` still reads the old
        // value. The handlers below read `settings`, so they run one main-queue
        // turn later, once the change has landed; run inline they acted on the
        // previous value (picking a model reloaded the one just replaced).
        let changed = settingsStore.$settings.receive(on: DispatchQueue.main)
        changed
            .map(\.triggerKey).removeDuplicates()
            .sink { [weak self] key in self?.hotkeys.triggerKey = key }
            .store(in: &cancellables)
        changed
            .map { "\($0.cleanupLevel.rawValue)|\($0.llmBackend.rawValue)|\($0.mlxModelID)" }
            .removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.reloadCleanupModel() }
            .store(in: &cancellables)
        changed
            .map(\.commandModel).removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.resetCommandModel() }
            .store(in: &cancellables)
        changed
            .map(\.speechModel).removeDuplicates().dropFirst()
            .sink { [weak self] id in self?.switchSpeechModel(to: id) }
            .store(in: &cancellables)
        downloader.$state
            .sink { [weak self] state in
                guard let self else { return }
                if case .downloading(_, let p) = state {
                    self.setSpeechDownload(DownloadStatus(label: "Downloading Phonon-2", fraction: p))
                } else if self.settings.speechModel == .phonon2 {
                    self.speechDownload = nil
                }
            }
            .store(in: &cancellables)
        changed
            .map { "\($0.keepMicWarm)|\($0.inputDeviceUID ?? "")" }
            .removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.applyMicWarmth() }
            .store(in: &cancellables)
    }

    private func bootstrap() async {
        Permissions.requestMicrophone()
        if !Permissions.accessibilityGranted { Permissions.promptAccessibility() }
        startHotkeysWhenTrusted()

        await loadSpeechModel(settings.speechModel)
        guard speech != nil else { return }
        applyMicWarmth()
        reloadCleanupModel()
    }

    // MARK: - Speech model

    private func switchSpeechModel(to id: SpeechModelID) {
        speechLoad?.cancel()
        speechLoad = Task { await loadSpeechModel(id) }
    }

    /// Downloads (first time) and loads `id`. The current model keeps serving
    /// dictations until the new one is ready, then is swapped out and freed.
    private func loadSpeechModel(_ id: SpeechModelID) async {
        let name = ModelCatalog.speechSpec(for: id).name
        let isFirst = speech == nil
        speechLoadError = nil
        if isFirst { phase = .loading("Loading \(name)…") }
        // A cached load takes about a second; if it is still going, this is the
        // one-time Neural Engine compile (per Mac and macOS version).
        let hint = Task { @MainActor [weak self] in
            try await Task.sleep(nanoseconds: 4_000_000_000)
            try Task.checkCancellation()
            guard let self, self.speechDownload == nil || self.speechDownload?.fraction ?? 0 >= 1 else { return }
            let msg = "Preparing \(name) for the Neural Engine (first use only, can take a few minutes)…"
            if isFirst { self.phase = .loading(msg) } else { self.speechDownload = DownloadStatus(label: msg, fraction: 1) }
        }
        defer { hint.cancel() }
        do {
            let engine: SpeechEngine
            switch id {
            case .phonon2:
                let bundle = try await downloader.ensureModel()
                if isFirst { phase = .loading("Loading Phonon-2 on the Neural Engine…") }
                let e = PhononEngine()
                try await e.load(bundle: bundle)
                engine = e
            default:
                let e = FluidSpeechEngine(model: id)
                try await e.load { [weak self] p in
                    Task { @MainActor in
                        switch p {
                        case .downloading(let f) where f < 1:
                            self?.setSpeechDownload(DownloadStatus(label: "Downloading \(name)", fraction: f))
                        default:
                            // Compiling has no fraction (fraction 1 = indeterminate bar).
                            self?.setSpeechDownload(DownloadStatus(label: "Preparing \(name) for the Neural Engine (the first time can take a few minutes)…", fraction: 1))
                        }
                    }
                }
                engine = e
            }
            // Superseded by another switch while loading: drop this one.
            guard !Task.isCancelled, settings.speechModel == id else { await engine.unload(); return }
            let old = speech
            speech = engine
            activeSpeechModel = id
            speechDownload = nil
            switch phase {
            case .loading, .error: phase = .idle
            default: break
            }
            if let old, old !== engine { await old.unload() }
        } catch {
            speechDownload = nil
            let msg = "\(name) failed to load: \(error.localizedDescription)"
            if speech == nil { phase = .error(msg) } else { speechLoadError = msg }
        }
        ModelLibrary.shared.refresh()
    }

    /// Publishes only a change (see `DownloadStatus`): each publish re-renders
    /// every view observing the controller.
    private func setSpeechDownload(_ status: DownloadStatus?) {
        if speechDownload != status { speechDownload = status }
    }

    /// While the General page records a new dictation key, the hotkey tap lets
    /// every key through, so pressing the current key records it instead of dictating.
    func setRecordingHotkey(_ recording: Bool) {
        hotkeys.isSuspended = recording
    }

    /// Accessibility may be granted after launch; keep trying until the tap installs.
    private func startHotkeysWhenTrusted() {
        if hotkeys.start() { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.startHotkeysWhenTrusted() }
    }

    private func reloadCleanupModel() {
        // The outgoing models are freed before the new one loads, so a switch
        // never holds two sets of weights at once.
        let outgoing = [cleanupModel, commandModel].compactMap { $0 }
        commandModel = nil
        cleanupDownload = nil
        guard settings.cleanupLevel == .full else {
            cleanupModel = nil
            cleanupModelName = nil
            Task.detached(priority: .utility) { for old in outgoing { await old.unload() } }
            return
        }
        let model = makeCleanupModel()
        cleanupModel = model
        cleanupModelName = model?.name
        // Load and warm in the background so the first dictation is fast.
        Task.detached(priority: .utility) {
            for old in outgoing { await old.unload() }
            try? await model?.warmUp()
        }
        scheduleUnload()
    }

    /// Builds the configured cleanup model, reporting its first download.
    private func makeCleanupModel() -> CleanupModel? {
        let model = CleanupModelFactory.make(for: settings)
        if let mlx = model as? MLXCleanupModel {
            let id = mlx.modelID
            let name = mlx.name
            ModelLibrary.shared.rememberCleanupModel(id)
            mlx.onDownloadProgress = { [weak self] p in
                Task { @MainActor in
                    guard let self, self.settings.mlxModelID == id else { return }
                    let status = p < 1 ? DownloadStatus(label: "Downloading \(name)", fraction: p) : nil
                    if self.cleanupDownload != status { self.cleanupDownload = status }
                    if p >= 1 { ModelLibrary.shared.refresh() }
                }
            }
        }
        return model
    }

    // MARK: - LLM memory management

    /// Called on key-down: if the LLM was unloaded, reload it (and build the
    /// cached system prompt for this app's tone) while the user is still talking.
    /// A 0.6B model loads in a fraction of a second from the page cache, well
    /// inside a typical utterance.
    private func preloadCleanupModelIfNeeded() {
        unloadWork?.cancel()
        guard let model = isCommand ? resolveCommandModel() : cleanupModel else { return }
        if isCommand {
            // Even when loaded: this builds the command prompt's cache (cleanup's
            // may be the one held) while the user is still speaking.
            let command = CommandRunner.Prompt.standard(for: model)
            let (system, examples, user) = (command.system, command.shots(), command.user("ok", nil))
            Task.detached(priority: .userInitiated) {
                _ = try? await model.complete(system: system, examples: examples, user: user, options: CompletionOptions(maxTokens: 1))
            }
            return
        }
        guard !model.isLoaded else { return }
        let s = settings
        let tone = s.tone(forBundleID: target.bundleID)
        let system = Prompts.cleanupSystem(tone: tone, appName: target.appName, dictionary: s.dictionary, snippets: s.snippets,
                                           instructions: s.cleanupInstructions)
        // Same examples as the real call, so this builds the prefix cache it will reuse.
        let examples = Prompts.cleanupShots
        let user = Prompts.cleanupUser("ok")
        Task.detached(priority: .userInitiated) { _ = try? await model.complete(system: system, examples: examples, user: user) }
    }

    /// Frees the LLM after the configured idle time. Phonon-2 (~0.3 GB) stays loaded.
    private func scheduleUnload() {
        unloadWork?.cancel()
        let minutes = settings.llmUnloadAfterMinutes
        guard minutes > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isListening, self.phase != .processing else { return }
            let models = [self.cleanupModel, self.commandModel].compactMap { $0 }
            Task { for m in models { await m.unload() } }
        }
        unloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(minutes * 60), execute: work)
    }

    private func applyMicWarmth() {
        if settings.keepMicWarm { recorder.warmUp(deviceUID: settings.inputDeviceUID) }
        else if !isListening { recorder.stopEngine() }
    }

    private var isListening: Bool {
        if case .listening = phase { return true }
        return false
    }

    /// Mutes the Mac's output while listening and restores it on every way out
    /// (finish, cancel, error). Restoring happens as the phase leaves listening,
    /// which is before the stop sound plays.
    private func listeningChanged(_ listening: Bool) {
        guard listening else { OutputMuter.restore(); return }
        guard settings.muteOutputWhileListening else { return }
        // Let the start sound be heard first.
        let delay = settings.playSounds ? 0.25 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isListening else { return }
            OutputMuter.mute()
        }
    }

    // MARK: - Hotkey events

    private func handle(_ event: HotkeyMonitor.Event) {
        switch event {
        case .start(let command): beginListening(command: command)
        case .lockHandsFree:
            if case .listening(let c, _) = phase { phase = .listening(command: c, handsFree: true) }
        case .finish: Task { await finishListening() }
        case .cancel: cancelListening()
        case .upgradeToCommand: upgradeToCommand()
        }
    }

    /// Shift pressed after the key: what is being said is now an instruction.
    private func upgradeToCommand() {
        guard case .listening(command: false, let handsFree) = phase else { return }
        isCommand = true
        phase = .listening(command: true, handsFree: handsFree)
        beginCommand()
        preloadCleanupModelIfNeeded()
    }

    /// Finds what the command will edit, while the user speaks.
    private func beginCommand() {
        if let paste = pastes.fresh(for: target) {
            // Nothing happened since Hark pasted, so nothing is selected and the
            // caret is at the end of the paste: edit that. (Skipping the
            // selection check also avoids editors where ⌘C with no selection
            // copies the whole line.)
            editingLastPaste = true
            commandSelection = paste.text
            editPrep = Task { await LastPasteEditor.prepare(paste) }
        } else {
            Task { self.commandSelection = await TextInserter.selectedText() }
        }
    }

    func beginListening(command: Bool) {
        var canStart = phase == .idle
        if case .error = phase { canStart = speech?.isLoaded ?? false }
        guard canStart else { return }
        target = TextInserter.frontmostTarget()
        isCommand = command
        commandSelection = nil
        editPrep = nil
        editingLastPaste = false
        livePreview = ""
        AX.enableElectronAccessibility(pid: target.pid)
        do {
            let micStart = CFAbsoluteTimeGetCurrent()
            try recorder.start(deviceUID: settings.inputDeviceUID)
            micStartSeconds = CFAbsoluteTimeGetCurrent() - micStart
        } catch {
            phase = .error(error.localizedDescription)
            hotkeys.reset()
            return
        }
        phase = .listening(command: command, handsFree: false)
        if settings.playSounds { Sounds.start() }
        hud.show()

        if command { beginCommand() }
        if settings.cleanupLevel == .full || command { preloadCleanupModelIfNeeded() }
        if settings.showLivePreview { startPreviewTimer() }
    }

    func cancelListening() {
        guard isListening else { return }
        stopPreviewTimer()
        _ = recorder.stop(keepWarm: settings.keepMicWarm)
        abandonEdit()
        phase = .idle
        hud.hide()
    }

    /// ⌥⌘Z: takes back Hark's last paste where it landed. A dictation is
    /// removed (again for the one before it); a command's result is swapped
    /// back for the text it replaced. Only while nothing has been typed or
    /// clicked since, and with the same checks as editing the block.
    private func undoLastPaste() async {
        let here = TextInserter.frontmostTarget()
        guard let step = pastes.undoStep(for: here) else {
            // The tap kept the shortcut on a cheap check; hand it to the app after all.
            TextInserter.sendKey(6, flags: [.maskCommand, .maskAlternate])
            return
        }
        let prepared = await LastPasteEditor.prepare(step.remove, bundleID: here.bundleID)
        Log.timing.notice("undo last paste: \(prepared.tier, privacy: .public)")
        if case .failed(let failure) = prepared {
            NSSound.beep()
            showError(failure.undoMessage)
            return
        }
        await LastPasteEditor.apply(prepared, pieces: step.insert, restoreClipboard: settings.restoreClipboard)
        pastes.didUndo(target: here)
    }

    /// Puts the caret back if the last paste was selected for a command that
    /// won't happen (cancelled, nothing said, or failed).
    private func abandonEdit() {
        guard let prep = editPrep else { return }
        editPrep = nil
        Task { LastPasteEditor.restore(await prep.value) }
    }

    /// The text just before the caret, for spacing a dictation from it. Right
    /// after Hark pasted (nothing typed or clicked since) that is the paste,
    /// with no Accessibility call, which also covers terminals and apps that
    /// don't expose their text. Otherwise it's read through Accessibility off
    /// the main thread while the speech model runs; never in a terminal, where
    /// the text before the caret is the shell's.
    private func textBeforeCaret() -> Task<String?, Never> {
        if let paste = pastes.fresh(for: target) {
            let text = paste.text
            return Task { text }
        }
        if let id = target.bundleID, LastPaste.terminalBundleIDs.contains(id) { return Task { nil } }
        return Task.detached(priority: .userInitiated) { AX.textBeforeCaret() }
    }

    func finishListening() async {
        guard isListening else { return }
        let keyUp = CFAbsoluteTimeGetCurrent()
        stopPreviewTimer()
        let before = isCommand ? nil : textBeforeCaret()
        // Keep capturing ~120 ms after key-up: people release the key a hair
        // before the last syllable ends.
        try? await Task.sleep(nanoseconds: 120_000_000)
        let samples = recorder.finishCapture()
        let captured = CFAbsoluteTimeGetCurrent()
        phase = .processing
        let keepWarm = settings.keepMicWarm

        guard samples.count > 4_800 else { // < 0.3 s: nothing said
            if !keepWarm { recorder.stopEngine() }
            if settings.playSounds { Sounds.stop() }
            abandonEdit()
            phase = .idle; hud.hide(); return
        }

        // Transcription goes first. Stopping the audio engine and playing the
        // stop sound both block this (main) thread, so they run while the
        // speech model is already working on its own queue instead of in front of it.
        guard let engine = self.speech else {
            if !keepWarm { recorder.stopEngine() }
            abandonEdit()
            phase = .idle; hud.hide(); return
        }
        let transcription = Task.detached(priority: .userInitiated) { try await engine.transcribe(samples) }
        if !keepWarm { recorder.stopEngine() }
        let micStopped = CFAbsoluteTimeGetCurrent()
        if settings.playSounds { Sounds.stop() }

        do {
            let asr = try await transcription.value
            let asrDone = CFAbsoluteTimeGetCurrent()
            ModelLibrary.shared.recordSpeech(asr.decodeSeconds, model: engine.model)
            guard !asr.text.isEmpty else { abandonEdit(); phase = .idle; hud.hide(); return }

            // Editing the last paste: it has to have been found before the model runs.
            var prepared: LastPasteEditor.Prepared?
            if let prep = editPrep {
                let p = await prep.value
                Log.timing.notice("command on last paste: \(p.tier, privacy: .public)")
                if case .failed(let failure) = p {
                    editPrep = nil
                    hud.hide()
                    commandFailed(failure.editMessage)
                    return
                }
                prepared = p
            }

            let (result, usedLLM) = isCommand
                ? await runCommand(instruction: asr.text)
                : await clean(asr.text)
            let cleanDone = CFAbsoluteTimeGetCurrent()
            // A command the model couldn't carry out leaves the text alone, and says so.
            guard let text = result else {
                hud.hide()
                abandonEdit()
                commandFailed()
                return
            }

            // A dictation after text (Hark's last one, or the user's) gets a
            // space in front, so it doesn't run into the word before.
            let spacer = await LastPaste.needsLeadingSpace(before: before?.value, text: text) ? " " : ""

            hud.hide()
            if let prepared {
                editPrep = nil
                await LastPasteEditor.apply(prepared, text: text, restoreClipboard: settings.restoreClipboard)
            } else {
                TextInserter.insert(spacer + text, restoreClipboard: settings.restoreClipboard)
            }
            let inserted = CFAbsoluteTimeGetCurrent()
            // A dictation joins the block of dictations before it, so a command
            // can edit all of them. A command's result replaced what it edited
            // and starts a new block, so commands chain ("shorter", then "more
            // formal") and later dictations add to the result.
            if isCommand {
                let selection = commandSelection.flatMap { $0.isEmpty ? nil : $0 }
                pastes.recordCommand(text, replaced: selection, editedBlock: prepared != nil, target: target)
            } else {
                pastes.recordDictation(text, spacer: spacer, target: target)
            }

            // `latency` is the real key-up to text-inserted time, tail capture included.
            let entry = HistoryEntry(raw: asr.text, text: text, appName: target.appName, bundleID: target.bundleID,
                                     audioSeconds: asr.audioSeconds, latency: inserted - keyUp,
                                     asrSeconds: asrDone - captured, cleanupSeconds: cleanDone - asrDone,
                                     usedLLM: usedLLM, isCommand: isCommand)
            // Timings only, never the words (see `Log`).
            func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
            let line = String(format: "%.1f s audio, %d ms key-up to text [tail %d | asr %d (wait %d, mel %d, enc %d, dec %d) | cleanup %d %@ | paste %d] mic start %d, mic stop %d, tap buffers %d ms",
                              asr.audioSeconds, ms(inserted - keyUp), ms(captured - keyUp), ms(asrDone - captured),
                              ms(asr.queueSeconds), ms(asr.melSeconds), ms(asr.encoderSeconds), ms(asr.decoderSeconds),
                              ms(cleanDone - asrDone), usedLLM ? "llm" : "rules", ms(inserted - cleanDone),
                              ms(micStartSeconds), ms(micStopped - captured), ms(recorder.tapBufferSeconds))
            Log.timing.notice("\(line, privacy: .public)")
            lastResult = entry
            if settings.saveHistory { history.add(entry, limit: settings.historyLimit) }
            phase = .idle
            scheduleUnload()
        } catch {
            hud.hide()
            abandonEdit()
            phase = .error(error.localizedDescription)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                if case .error = self?.phase { self?.phase = .idle }
            }
        }
    }

    // MARK: - Cleanup

    private func clean(_ raw: String) async -> (String, Bool) {
        let s = settings
        let tone = s.tone(forBundleID: target.bundleID)
        guard s.cleanupLevel != .off else { return (raw, false) }

        let ruled = RuleCleaner.preprocess(raw, resolvingCorrections: s.cleanupLevel == .full)
        var text = ruled
        var usedLLM = false

        // Smart mode: only send the transcript to the LLM when the rules can't
        // handle it (self-corrections, spoken lists, numbers in words, run-ons, email).
        let wantsLLM = s.smartLLM
            ? CleanupRouter.needsLLM(ruled, tone: tone, minWords: s.llmMinWords)
            : RuleCleaner.wordCount(ruled) >= s.llmMinWords
        if s.cleanupLevel == .full, wantsLLM, let model = cleanupModel {
            let system = Prompts.cleanupSystem(tone: tone, appName: target.appName, dictionary: s.dictionary, snippets: s.snippets,
                                               instructions: s.cleanupInstructions)
            let started = CFAbsoluteTimeGetCurrent()
            let wasLoaded = model.isLoaded
            if let out = try? await withTimeout(seconds: 4, { try await model.complete(system: system, examples: Prompts.cleanupShots, user: Prompts.cleanupUser(ruled)) }) {
                // Only a warm, finished run says anything about the model's speed.
                if wasLoaded { ModelLibrary.shared.recordCleanup(CFAbsoluteTimeGetCurrent() - started, model: model.id) }
                if let accepted = OutputGuard.accept(input: ruled, output: out) {
                    text = accepted
                    usedLLM = true
                }
            }
        }
        return (RuleCleaner.postprocess(text, dictionary: s.dictionary, snippets: s.snippets, tone: tone), usedLLM)
    }

    /// Command mode: the spoken words are an instruction applied to the selection.
    /// Returns nil when there is no usable edit (no model, a timeout, or every
    /// reply rejected by `CommandGuard`): then nothing is pasted.
    private func runCommand(instruction: String) async -> (String?, Bool) {
        // The ⌘C fallback may still be running; give it a moment.
        for _ in 0..<10 where commandSelection == nil { try? await Task.sleep(nanoseconds: 30_000_000) }
        guard let model = resolveCommandModel() else { return (nil, false) }
        let result = await CommandRunner.run(model: model, instruction: instruction, selection: commandSelection)
        if case .failed(let why) = result.outcome {
            // `why` is a fixed reason or, when the model threw, the error's own
            // text, which nothing guarantees is free of what was dictated: only
            // the fixed reasons go to the log.
            let known = why == "timed out" || why == "no reply" || CommandGuard.Rejection(rawValue: why) != nil
            Log.timing.notice("command failed (\(known ? why : "model error", privacy: .public)) after \(result.attempts.count) attempts")
            return (nil, true)
        }
        return (result.text, true)
    }

    /// Drops the command model so the next command picks again. An instance
    /// of its own (not the cleanup model) is unloaded rather than left resident.
    private func resetCommandModel() {
        if let old = commandModel, old !== cleanupModel { Task { await old.unload() } }
        commandModel = nil
    }

    /// The model for command mode, built on first use after each settings change.
    private func resolveCommandModel() -> CleanupModel? {
        if let commandModel { return commandModel }
        switch CleanupModelFactory.commandChoice(for: settings) {
        case .mlx(let id) where id == settings.mlxModelID:
            // The cleanup model: share the loaded instance (or build it as cleanup would).
            commandModel = cleanupModel ?? makeCleanupModel()
        case let choice:
            commandModel = CleanupModelFactory.make(choice)
        }
        if let commandModel { NSLog("Hark: command mode uses \(commandModel.name)") }
        return commandModel
    }

    /// Tells the user the edit didn't happen (an alert sound, and an error the
    /// menu shows for a few seconds) instead of pasting the text back unchanged.
    private func commandFailed(_ message: String = "Couldn't apply that edit. The text is unchanged.") {
        NSSound.beep()
        showError(message)
        scheduleUnload()
    }

    /// An error the menu shows for a few seconds (only from idle or processing:
    /// never over a recording).
    private func showError(_ message: String) {
        guard !isListening else { return }
        phase = .error(message)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if case .error = self?.phase { self?.phase = .idle }
        }
    }

    // MARK: - Live preview

    private func startPreviewTimer() {
        previewTimer?.invalidate()
        // The speech models re-transcribe 10 s of audio in tens of ms on the
        // ANE, so simply re-running the whole utterance every 0.6 s gives a live caption.
        // Scheduled on the main run loop, so the block runs on the main actor.
        previewTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let speech = self.speech else { return }
                let samples = self.recorder.snapshot(last: PhononEngine.previewSamples)
                speech.preview(samples) { [weak self] text in
                    Task { @MainActor in
                        if self?.isListening == true { self?.livePreview = text }
                    }
                }
            }
        }
    }

    private func stopPreviewTimer() {
        previewTimer?.invalidate()
        previewTimer = nil
    }

    // MARK: - File transcription

    func transcribeFile(_ url: URL) async -> String? {
        guard let raw = try? await speech?.transcribeFile(url) else { return nil }
        let ruled = settings.cleanupLevel == .off ? raw
            : RuleCleaner.preprocess(raw, resolvingCorrections: settings.cleanupLevel == .full)
        return RuleCleaner.postprocess(ruled, dictionary: settings.dictionary, snippets: [], tone: .neutral)
    }

    func copyLastResult() {
        guard let text = lastResult?.text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func pasteLastResult() {
        guard let text = lastResult?.text else { return }
        TextInserter.insert(text, restoreClipboard: settings.restoreClipboard)
    }
}

// MARK: - Preview seam

extension DictationController {
    /// Sets the published state directly, for `Hark --snapshot` and previews.
    /// Never call this on the live controller: it bypasses the pipeline.
    ///
    ///     controller.applyPreviewState(phase: .listening(command: false, handsFree: true),
    ///                                  livePreview: "so the plan for thursday is", level: 0.6)
    func applyPreviewState(phase: Phase = .idle,
                           livePreview: String = "",
                           level: Float = 0,
                           lastResult: HistoryEntry? = nil,
                           speechDownload: DownloadStatus? = nil,
                           cleanupDownload: DownloadStatus? = nil,
                           speechLoadError: String? = nil,
                           activeSpeechModel: SpeechModelID? = .parakeetUltra,
                           cleanupModelName: String? = nil,
                           editingLastPaste: Bool = false) {
        self.phase = phase
        self.livePreview = livePreview
        self.level = level
        self.lastResult = lastResult
        self.speechDownload = speechDownload
        self.cleanupDownload = cleanupDownload
        self.speechLoadError = speechLoadError
        self.activeSpeechModel = activeSpeechModel
        self.cleanupModelName = cleanupModelName
        self.editingLastPaste = editingLastPaste
    }
}

struct TimeoutError: Error {}

/// Returns as soon as `op` finishes or the deadline passes, whichever is first.
/// Not a task group: a group waits for every child before returning, so an `op`
/// that ignores cancellation (a model still loading) would blow straight past
/// the deadline. Here a late `op` is cancelled and its result dropped.
func withTimeout<T: Sendable>(seconds: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
    let race = TimeoutRace<T>()
    return try await withCheckedThrowingContinuation { cont in
        race.set(cont)
        let work = Task {
            do { race.finish(.success(try await op())) } catch { race.finish(.failure(error)) }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if race.finish(.failure(TimeoutError())) { work.cancel() }
        }
    }
}

private final class TimeoutRace<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<T, Error>?

    func set(_ c: CheckedContinuation<T, Error>) { lock.withLock { cont = c } }

    /// Resumes the caller once; returns whether this call was the one that did.
    @discardableResult
    func finish(_ result: Result<T, Error>) -> Bool {
        let c: CheckedContinuation<T, Error>? = lock.withLock { defer { cont = nil }; return cont }
        c?.resume(with: result)
        return c != nil
    }
}
