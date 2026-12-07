import SwiftUI
import AppKit
import HarkCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Models page: the one place to choose the speech model, the cleanup
/// model/backend and the command model, see their speed and size, and manage
/// downloads.
struct ModelsPage: View {
    @EnvironmentObject private var controller: DictationController
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var library: ModelLibrary
    @EnvironmentObject private var router: Router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var pendingDelete: PendingDelete?
    @State private var deleteError: String?
    @State private var customOpen = false
    @State private var customID = ""

    var body: some View {
        PageScaffold(title: "Models", subtitle: "Speech, cleanup and command models, all running on this Mac.") {
            speechSection
            cleanupSection
            commandsSection
            storageSection
        }
        .onAppear { library.refresh() }
        .confirmationDialog(pendingDelete?.title ?? "", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { item in
            Button("Delete", role: .destructive) { perform(item) }
        } message: { _ in
            Text("It will download again if you select it later.")
        }
        .alert("Could not delete", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("OK") {}
        } message: { Text(deleteError ?? "") }
    }

    // MARK: - Speech

    private var speechSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel("Speech") {
                Text("Neural Engine").foregroundStyle(Theme.ink3)
            }
            Card(padding: 0) {
                if let error = controller.speechLoadError {
                    ModelsErrorRow(message: error)
                    RowDivider(inset: 0)
                }
                ForEach(Array(ModelCatalog.speech.enumerated()), id: \.element.id) { index, spec in
                    if index > 0 { RowDivider(leading: ModelsRow.textInset) }
                    speechRow(spec)
                }
            }
            ModelsFootnote("Times are typical on an \(ModelCatalog.referenceChip). Hover a meter for this Mac.")
        }
    }

    private func speechRow(_ spec: SpeechModelSpec) -> some View {
        let entry = library.speech.first { $0.id == spec.id }
        let installed = entry?.installed == true
        let bytes = entry?.bytes ?? 0
        let selected = store.settings.speechModel == spec.id
        let active = controller.activeSpeechModel == spec.id
        // The active model keeps serving dictations until a newly selected one is ready.
        let pending = selected && !active

        let state: ModelsRow.State
        if active {
            state = .active
        } else if pending, controller.speechLoadError != nil {
            state = .failed
        } else if pending {
            state = .busy(controller.speechDownload)
        } else if installed {
            state = .installed
        } else if bytes > 0 {
            state = .incomplete
        } else {
            state = .download(spec.downloadMB)
        }

        // Size on disk when there is something on disk; otherwise the
        // "Download 450 MB" hint carries the size.
        let meta = installed || bytes > 0 ? "\(spec.languages) · \(Format.bytes(bytes))" : spec.languages
        return ModelsRow(
            name: spec.name, meta: meta, note: spec.note,
            speed: SpeedMeter(spec: spec, measured: library.speed.median(for: spec.id.speedKey)),
            isSelected: selected, state: state,
            delete: installed || bytes > 0
                ? .init(blockedReason: selected || active ? "In use. Switch to another model first." : nil) {
                    pendingDelete = .speech(spec.id, name: spec.name, bytes: bytes)
                }
                : nil
        ) {
            store.settings.speechModel = spec.id
        }
    }

    // MARK: - Cleanup

    private var cleanupSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel("Cleanup") {
                Text("GPU").foregroundStyle(Theme.ink3)
            }
            Card(padding: 0) {
                if store.settings.cleanupLevel != .full {
                    levelNote
                    RowDivider(inset: 0)
                }
                appleRow
                ForEach(cleanupEntries) { entry in
                    RowDivider(leading: ModelsRow.textInset)
                    cleanupRow(entry)
                }
                RowDivider(leading: ModelsRow.textInset)
                customRow
            }
            ModelsFootnote("Times are one cleanup pass. Most dictations skip the model entirely.")
        }
    }

    /// The library's entries, plus the selected model if it is not on disk yet
    /// (a custom repo chosen before its first download).
    private var cleanupEntries: [ModelLibrary.CleanupEntry] {
        var list = library.cleanup
        let id = store.settings.mlxModelID
        if !list.contains(where: { $0.id == id }) {
            list.append(.init(id: id, spec: ModelCatalog.cleanupSpec(for: id), bytes: 0, complete: false))
        }
        return list
    }

    private var levelNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.ink3)
                .accessibilityHidden(true)
            Text("Cleanup is \(store.settings.cleanupLevel.shortLabel), so dictations don't use these models.")
                .textStyle(.caption)
            Spacer(minLength: Theme.Space.s)
            Button { router.route = .cleanup } label: {
                Text("Cleanup settings").font(Theme.Font.caption.weight(.medium))
            }
            .buttonStyle(.harkLink)
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, 10)
        .background(Theme.well.opacity(0.6))
    }

    private var appleRow: some View {
        let status = SetupAppleIntelligence.status
        let selected = store.settings.llmBackend == .appleFoundation
        let measured = library.speed.median(for: ModelCatalog.appleCleanupID)
        let speed = measured.map {
            SpeedMeter(tier: SpeedTier(milliseconds: $0.seconds * 1000), ms: nil,
                       measuredMs: Int(($0.seconds * 1000).rounded()), runs: $0.runs)
        }
        return ModelsRow(
            name: "Apple Intelligence", meta: "Built into macOS · no download",
            note: status.reason ?? "Apple's on-device model. Memory is managed by macOS.",
            speed: speed,
            isSelected: selected,
            state: usageState(cleans: selected && status.available, commands: commandChoice == .apple) ?? .none,
            delete: nil
        ) {
            store.settings.llmBackend = .appleFoundation
        }
        .disabled(!status.available)
    }

    /// "Active" for the model that cleans dictations (only at Full), "Commands
    /// only" for one that just runs commands, nil for neither.
    private func usageState(cleans: Bool, commands: Bool) -> ModelsRow.State? {
        if cleans && store.settings.cleanupLevel == .full { return .active }
        return commands ? .commandsOnly : nil
    }

    private func cleanupRow(_ entry: ModelLibrary.CleanupEntry) -> some View {
        let s = store.settings
        let selected = s.llmBackend == .mlx && s.mlxModelID == entry.id
        // Apple Intelligence chosen but unavailable: this MLX model runs instead.
        let fallback = s.llmBackend == .appleFoundation && !SetupAppleIntelligence.status.available && s.mlxModelID == entry.id
        let inUse = selected || fallback
        let download = inUse ? controller.cleanupDownload : nil
        let measured = library.speed.median(for: entry.id)

        let state: ModelsRow.State
        if let download {
            state = .busy(download)
        } else if let usage = usageState(cleans: inUse, commands: commandChoice == .mlx(entry.id)) {
            state = usage
        } else if entry.bytes > 0 && !entry.complete {
            state = .incomplete
        } else if entry.complete {
            state = .installed
        } else if let spec = entry.spec {
            state = .download(spec.downloadMB)
        } else {
            state = .none
        }

        let meta: String
        if entry.bytes > 0 {
            meta = Format.bytes(entry.bytes)
        } else if entry.spec == nil {
            meta = "Not downloaded"
        } else {
            meta = ""
        }

        let speed: SpeedMeter?
        if let spec = entry.spec {
            speed = SpeedMeter(spec: spec, measured: measured)
        } else if let measured {
            speed = SpeedMeter(tier: SpeedTier(milliseconds: measured.seconds * 1000), ms: nil,
                               measuredMs: Int((measured.seconds * 1000).rounded()), runs: measured.runs)
        } else {
            speed = nil
        }

        return ModelsRow(
            name: entry.name, meta: meta,
            note: entry.spec?.note ?? (fallback ? "Runs while Apple Intelligence is unavailable." : "Custom model from Hugging Face."),
            speed: speed, isSelected: selected, state: state,
            delete: entry.bytes > 0
                ? .init(blockedReason: inUse ? "In use. Switch to another model first." : nil) {
                    pendingDelete = .cleanup(entry.id, name: entry.name, bytes: entry.bytes)
                }
                : nil
        ) {
            store.settings.llmBackend = .mlx
            store.settings.mlxModelID = entry.id
        }
    }

    // MARK: - Commands

    /// What command mode runs right now, with the same rule the controller uses.
    private var commandChoice: CommandModelChoice {
        CommandModelChoice.pick(settings: store.settings, appleAvailable: SetupAppleIntelligence.status.available,
                                downloaded: Set(library.cleanup.filter(\.complete).map(\.id)))
    }

    private func commandName(_ choice: CommandModelChoice) -> String {
        switch choice {
        case .apple: return "Apple Intelligence"
        case .mlx(let id): return cleanupName(id)
        }
    }

    /// Catalog name, or the repo name without its org for a custom model (the
    /// picker is as wide as its longest item).
    private func cleanupName(_ id: String) -> String {
        ModelCatalog.cleanupSpec(for: id)?.name ?? String(id.split(separator: "/").last ?? Substring(id))
    }

    /// Downloaded MLX models, plus a pinned one that has since been deleted (so
    /// the picker still shows the selection).
    private var commandMLXOptions: [String] {
        var ids = library.cleanup.filter(\.complete).map(\.id)
        if case .mlx(let pinned) = store.settings.commandModel, !ids.contains(pinned) { ids.append(pinned) }
        return ids
    }

    private var commandSubtitle: String {
        let using = commandName(commandChoice)
        let pinned: String?
        switch store.settings.commandModel {
        case .apple: pinned = "Apple Intelligence"
        case .mlx(let id): pinned = cleanupName(id)
        case .automatic, .cleanup: pinned = nil
        }
        if let pinned, pinned != using { return "\(pinned) isn't available, so commands use \(using)." }
        return "Commands use \(using)."
    }

    private var commandsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel("Commands")
            Card(padding: 0) {
                SettingRow(title: "Model for commands", subtitle: commandSubtitle) {
                    Picker("Model for commands", selection: $store.settings.commandModel) {
                        Text("Automatic").tag(CommandModelPreference.automatic)
                        Text("Same as cleanup").tag(CommandModelPreference.cleanup)
                        Divider()
                        if SetupAppleIntelligence.status.available || store.settings.commandModel == .apple {
                            Text("Apple Intelligence").tag(CommandModelPreference.apple)
                        }
                        ForEach(commandMLXOptions, id: \.self) { id in
                            Text(cleanupName(id)).tag(CommandModelPreference.mlx(id))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            ModelsFootnote("Automatic picks Apple Intelligence when it's on, otherwise the most capable model on disk.")
        }
    }

    // MARK: Custom model

    private var customRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                customOpen.toggle()
            } label: {
                HoverRow(minHeight: 44) { _ in
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Theme.ink2)
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                    Text("Custom Hugging Face model…").textStyle(.body)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.ink3)
                        .rotationEffect(.degrees(customOpen ? 180 : 0))
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Custom Hugging Face model")
            .accessibilityValue(customOpen ? "Expanded" : "Collapsed")

            if customOpen {
                customField
                    .padding(.leading, ModelsRow.textInset)
                    .padding(.trailing, Theme.Space.l)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.layout(reduceMotion: reduceMotion), value: customOpen)
    }

    private var trimmedCustomID: String { customID.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var customIDIsValid: Bool {
        trimmedCustomID.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*$"#,
                              options: .regularExpression) != nil
    }

    private var customField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Theme.Space.s) {
                TextField("org/name, e.g. mlx-community/Qwen3-1.7B-4bit", text: $customID)
                    .textFieldStyle(.harkField)
                    .font(Theme.Font.mono)
                    .onSubmit(useCustom)
                Button("Use", action: useCustom)
                    .buttonStyle(.harkPrimary)
                    .disabled(!customIDIsValid)
            }
            if !trimmedCustomID.isEmpty && !customIDIsValid {
                Label("Use the repo id: org/name.", systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.danger)
            } else {
                Text("Any MLX chat model. It downloads the first time it runs.")
                    .textStyle(.caption)
            }
        }
    }

    private func useCustom() {
        guard customIDIsValid else { return }
        store.settings.llmBackend = .mlx
        store.settings.mlxModelID = trimmedCustomID
        customID = ""
        customOpen = false
    }

    // MARK: - Storage

    private var storageSection: some View {
        CardSection("Storage") {
            SettingRow(title: "On disk",
                       subtitle: "Speech models in Hark's folder, cleanup models in the Hugging Face cache.") {
                HStack(spacing: Theme.Space.s) {
                    if library.isScanning {
                        ProgressView().controlSize(.small).accessibilityLabel("Scanning")
                    }
                    Text(Format.bytes(library.totalBytes))
                        .font(Theme.Font.mono)
                        .foregroundStyle(Theme.ink)
                        .monospacedDigit()
                    IconButton(systemName: "arrow.clockwise", help: "Refresh") { library.refresh() }
                        .disabled(library.isScanning)
                    Menu {
                        Button("Speech models") { NSWorkspace.shared.activateFileViewerSelecting([AppPaths.models]) }
                        Button("Cleanup models") { NSWorkspace.shared.activateFileViewerSelecting([HubStorage.root]) }
                    } label: {
                        Text("Show in Finder")
                    }
                    .menuStyle(.button)
                    .controlSize(.small)
                    .fixedSize()
                }
            }
        }
    }

    // MARK: - Delete

    private enum PendingDelete: Identifiable {
        case speech(SpeechModelID, name: String, bytes: Int64)
        case cleanup(String, name: String, bytes: Int64)

        var id: String {
            switch self {
            case .speech(let m, _, _): return "s." + m.rawValue
            case .cleanup(let m, _, _): return "c." + m
            }
        }

        var title: String {
            switch self {
            case .speech(_, let name, let bytes), .cleanup(_, let name, let bytes):
                return "Delete \(name) (\(Format.bytes(bytes)))?"
            }
        }
    }

    private func perform(_ item: PendingDelete) {
        do {
            switch item {
            case .speech(let id, _, _): try library.deleteSpeech(id)
            case .cleanup(let id, _, _): try library.deleteCleanup(id)
            }
        } catch {
            deleteError = error.localizedDescription
        }
    }
}

// MARK: - Apple Intelligence availability

/// Whether the Apple Intelligence cleanup backend can run, and why not.
/// Shared by the Models and Cleanup pages.
enum SetupAppleIntelligence {
    static var status: (available: Bool, reason: String?) {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if AppleCleanupModel.isAvailable { return (true, nil) }
            switch SystemLanguageModel.default.availability {
            case .unavailable(.deviceNotEligible):
                return (false, "This Mac doesn't support Apple Intelligence.")
            case .unavailable(.appleIntelligenceNotEnabled):
                return (false, "Turn on Apple Intelligence in System Settings to use it.")
            case .unavailable(.modelNotReady):
                return (false, "Apple Intelligence is still downloading its model.")
            default:
                return (false, AppleCleanupModel.unavailableReason ?? "Apple Intelligence is unavailable.")
            }
        }
        #endif
        return (false, "Needs macOS 26 or later.")
    }
}

// MARK: - Row

/// One model in a list: radio · name + meta · note · speed · state · delete.
/// Fixed speed, state and delete columns so rows line up as a table across
/// both sections. The whole row selects the model.
private struct ModelsRow: View {
    enum State: Equatable {
        /// Nothing on the right.
        case none
        /// On disk, not in use.
        case installed
        /// Not downloaded: a quiet "Download 450 MB" hint.
        case download(Int)
        /// Partly downloaded.
        case incomplete
        /// Downloading or loading (nil = loading, no progress yet).
        case busy(DictationController.DownloadStatus?)
        case active
        /// Selected cleanup model while cleanup is below Full.
        case commandsOnly
        /// The selected model failed to load.
        case failed
    }

    struct Delete {
        /// Why the model cannot be deleted right now (it is in use).
        let blockedReason: String?
        let action: () -> Void
    }

    let name: String
    let meta: String
    let note: String
    let speed: SpeedMeter?
    let isSelected: Bool
    let state: State
    let delete: Delete?
    let select: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    static let speedWidth: CGFloat = 66
    static let stateWidth: CGFloat = 120
    /// Leading inset of the name column (row padding + radio + spacing).
    static let textInset: CGFloat = Theme.Space.l + 16 + Theme.Space.m

    var body: some View {
        Button(action: select) {
            HoverRow(minHeight: 58) { hovering in
                RadioMark(isSelected: isSelected)
                    .opacity(isEnabled ? 1 : 0.45)
                VStack(alignment: .leading, spacing: 3) {
                    header
                        .opacity(isEnabled ? 1 : 0.5)
                    noteView
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if let speed { speed } else { Color.clear.frame(height: 1) }
                }
                .frame(width: Self.speedWidth, alignment: .leading)
                stateView
                    .frame(width: Self.stateWidth, alignment: .trailing)
                deleteButton
                    .opacity(hovering && delete != nil ? 1 : 0)
                    .allowsHitTesting(hovering && delete != nil)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityAction(named: "Delete") { if let delete, delete.blockedReason == nil { delete.action() } }
        .contextMenu {
            Button("Use \(name)", action: select).disabled(isSelected)
            if let delete {
                Divider()
                Button(delete.blockedReason ?? "Delete…", role: .destructive, action: delete.action)
                    .disabled(delete.blockedReason != nil)
            }
        }
    }

    /// Name and meta on one line, or meta under the name when they don't fit.
    @ViewBuilder private var header: some View {
        let title = Text(name).textStyle(.title).lineLimit(1)
        if meta.isEmpty {
            title
        } else {
            let metaText = Text(meta).font(Theme.Font.caption).foregroundStyle(Theme.ink3).lineLimit(1)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    title.fixedSize()
                    metaText.fixedSize()
                }
                VStack(alignment: .leading, spacing: 1) {
                    title
                    metaText
                }
            }
        }
    }

    @ViewBuilder private var noteView: some View {
        if case .busy(let status) = state {
            Text(status?.label ?? "Loading…")
                .textStyle(.caption)
                .lineLimit(1)
                .truncationMode(.tail)
        } else {
            Text(note)
                .textStyle(.caption)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .help(note)
        }
    }

    @ViewBuilder private var stateView: some View {
        switch state {
        case .none, .installed:
            Color.clear.frame(width: 1, height: 1)
        case .download(let mb):
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 11, weight: .medium))
                Text("Download \(Format.megabytes(mb))")
                    .font(Theme.Font.caption)
            }
            .foregroundStyle(Theme.ink3)
            .lineLimit(1)
        case .incomplete:
            StatusPill("Incomplete", kind: .warning)
                .help("The download did not finish. Select the model to resume it.")
        case .busy(let status):
            let fraction = status.flatMap { $0.fraction < 1 ? $0.fraction : nil }
            HStack(spacing: Theme.Space.s) {
                ProgressBar(value: fraction)
                if let fraction {
                    Text(Format.percent(fraction))
                        .textStyle(.mono)
                        .monospacedDigit()
                        .frame(width: 32, alignment: .trailing)
                }
            }
        case .active:
            StatusPill("Active", kind: .ember, icon: "checkmark")
        case .commandsOnly:
            StatusPill("Commands only", kind: .neutral)
        case .failed:
            StatusPill("Failed", kind: .danger, icon: "exclamationmark.triangle.fill")
        }
    }

    @ViewBuilder private var deleteButton: some View {
        if let delete {
            IconButton(systemName: "trash", help: delete.blockedReason ?? "Delete from disk",
                       role: .destructive, action: delete.action)
                .disabled(delete.blockedReason != nil)
        } else {
            Color.clear.frame(width: 26, height: 26)
        }
    }
}

/// The last speech-model load error, shown at the top of the Speech card.
private struct ModelsErrorRow: View {
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.Font.caption)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .foregroundStyle(Theme.danger)
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.danger.opacity(0.08))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(message)")
    }
}

/// A one-line footnote under a model card.
private struct ModelsFootnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.Font.caption)
            .foregroundStyle(Theme.ink3)
            .padding(.horizontal, 2)
    }
}
