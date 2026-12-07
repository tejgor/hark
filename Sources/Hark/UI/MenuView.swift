import SwiftUI
import AppKit
import UniformTypeIdentifiers
import HarkCore

/// The menu bar popover: status at a glance plus quick actions.
/// Environment objects only (see `HarkDependencies`).
///
/// It sits on the system popover material, so nothing here paints an opaque
/// background: groups use `MenuTokens.tile`, a translucent fill that reads on
/// the material in light and dark.
struct MenuView: View {
    @EnvironmentObject private var controller: DictationController
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var history: HistoryStore
    @EnvironmentObject private var permissions: PermissionsModel
    @EnvironmentObject private var updater: Updater

    @ObservedObject private var fileJob = MenuFileJob.shared
    @State private var popover = MenuWindowRef()

    static let width: CGFloat = 340
    private let inset: CGFloat = 14

    private var key: TriggerKey { store.settings.triggerKey }
    private var hasHistory: Bool { controller.lastResult != nil || history.stats.sessions > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, inset)
                .padding(.top, 12)
                .padding(.bottom, 11)
            MenuSeparator()

            VStack(alignment: .leading, spacing: 14) {
                attention
                howTo
                if let last = controller.lastResult { MenuLastDictation(entry: last) }
                cleanup
                if history.stats.sessions > 0 { stats }
            }
            .padding(.horizontal, inset)
            .padding(.vertical, 14)

            MenuSeparator()
            actions
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(MenuWindowReader(ref: popover))
        .harkAnimation(value: AttentionKey(controller: controller, permissions: permissions))
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Theme.Space.s) {
            HarkWordmark(state: controller.phase.markState, markSize: 18)
            Spacer(minLength: Theme.Space.m)
            statusPill
                .frame(maxWidth: 190, alignment: .trailing)
        }
    }

    @ViewBuilder private var statusPill: some View {
        let phase = controller.phase
        switch phase {
        case .error:
            StatusPill("Error", kind: .danger, icon: "exclamationmark.triangle.fill")
        case .loading(let message):
            StatusPill(message, kind: .neutral).help(message)
        default:
            StatusPill(phase.statusLabel, kind: phase.pillKind)
        }
    }

    // MARK: Attention

    /// Only what needs the user: errors, missing permissions, downloads and loads.
    @ViewBuilder private var attention: some View {
        if let message = errorMessage {
            MenuTile(padding: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.danger)
                        .accessibilityHidden(true)
                    Text(message)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            .transition(.opacity)
        }

        if !permissions.allGranted {
            MenuTile(padding: 0) {
                if !permissions.accessibility {
                    MenuPermissionRow(icon: "accessibility", title: "Accessibility",
                                      reason: "For the \(key.shortLabel) key and pasting.") {
                        permissions.grantAccessibility()
                    }
                }
                if !permissions.accessibility && !permissions.microphone { RowDivider(inset: 12) }
                if !permissions.microphone {
                    MenuPermissionRow(icon: "mic", title: "Microphone", reason: "So Hark can hear you.") {
                        permissions.grantMicrophone()
                    }
                }
            }
            .transition(.opacity)
        }

        let progress = progressItems
        if !progress.isEmpty {
            MenuTile(padding: 12, spacing: 12) {
                ForEach(progress, id: \.label) { item in
                    MenuProgressRow(label: item.label, fraction: item.fraction)
                }
            }
            .transition(.opacity)
        }
    }

    private var hasAttention: Bool {
        errorMessage != nil || !permissions.allGranted || !progressItems.isEmpty
    }

    private var errorMessage: String? {
        if case .error(let message) = controller.phase { return message }
        return controller.speechLoadError
    }

    private struct ProgressItem { let label: String; let fraction: Double? }

    private var progressItems: [ProgressItem] {
        var items: [ProgressItem] = []
        if let s = controller.speechDownload {
            items.append(ProgressItem(label: s.label, fraction: s.fraction < 1 ? s.fraction : nil))
        } else if case .loading(let message) = controller.phase {
            // First load with nothing to download (or the one-time Neural Engine compile).
            items.append(ProgressItem(label: message, fraction: nil))
        }
        if let c = controller.cleanupDownload {
            items.append(ProgressItem(label: c.label, fraction: c.fraction < 1 ? c.fraction : nil))
        }
        return items
    }

    // MARK: How-to

    @ViewBuilder private var howTo: some View {
        let strip = VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Hold")
                Keycap(key)
                Text("to dictate")
            }
            .font(Theme.Font.ui(13, .medium))
            .foregroundStyle(Theme.ink)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Hold \(key.shortLabel) to dictate")

            HStack(alignment: .firstTextBaseline, spacing: 7) {
                KeyHint(.doubleTap(key, size: .small), "hands-free")
                Text("·").font(Theme.Font.caption).foregroundStyle(Theme.ink3).accessibilityHidden(true)
                KeyHint(.shift(key, size: .small), "command")
            }
        }
        if hasHistory {
            strip
        } else if hasAttention {
            MenuTile(padding: 12) { strip }
        } else {
            // First run: the how-to is the whole story, so give it the stage.
            MenuTile(padding: 14, spacing: 10) {
                strip
                Text("Works in any text field. Release the key and the text appears at the cursor.")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Cleanup + stats

    private var cleanup: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Cleanup").textStyle(.body)
                if store.settings.cleanupLevel == .full {
                    Text(store.settings.cleanupModelSummary)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 0)
            SegmentedChoice(selection: $store.settings.cleanupLevel, options: CleanupLevel.allCases) { $0.shortLabel }
                .controlSize(.small)
                .frame(width: 168)
                .accessibilityLabel("Cleanup")
        }
        .frame(minHeight: 30)
        .harkAnimation(value: store.settings.cleanupLevel)
    }

    private var stats: some View {
        let s = history.stats
        let saved = MenuStatFormat.saved(minutes: s.minutesSaved())
        return MenuTile(padding: 0) {
            HStack(spacing: 0) {
                StatTile(value: Format.compact(s.totalWords), label: "Words", compact: true)
                    .padding(.horizontal, 12)
                statDivider
                StatTile(value: s.totalAudioSeconds > 0 ? "\(Int(s.wordsPerMinute.rounded()))" : "–",
                         unit: "wpm", label: "Pace", compact: true)
                    .padding(.horizontal, 12)
                statDivider
                StatTile(value: saved.value, unit: saved.unit, label: "Saved", compact: true)
                    .padding(.horizontal, 12)
            }
            .padding(.vertical, 10)
        }
    }

    private var statDivider: some View {
        Rectangle().fill(Theme.hairline).frame(width: 1).padding(.vertical, 2).accessibilityHidden(true)
    }

    // MARK: Actions

    private var actions: some View {
        VStack(spacing: 0) {
            MenuRow(icon: "macwindow", title: "Open Hark") { openWindow(nil) }
            MenuRow(icon: "waveform", title: "Transcribe file…", shortcut: "⌘O", detail: fileJob.state.detail,
                    detailKind: fileJob.state.kind) { pickFile() }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(fileJob.state.isRunning)
            MenuRow(icon: "gearshape", title: "Settings…", shortcut: "⌘,") { openWindow(.general) }
                .keyboardShortcut(",", modifiers: .command)
            if updater.isEnabled {
                // A version a scheduled check found waits here rather than
                // opening a window over the app the user is typing in.
                MenuRow(icon: "arrow.down.circle", title: "Check for updates…",
                        detail: updater.availableVersion.map { "Hark \($0) is available" },
                        detailKind: .neutral) { checkForUpdates() }
                    .disabled(!updater.canCheck)
            }
            MenuRow(icon: "power", title: "Quit Hark", shortcut: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
    }

    /// Opens the main window and makes sure the popover goes away.
    ///
    /// `MainWindowController.show` makes the main window key, and the popover
    /// panel (`MenuBarController`) closes itself when it stops being key. If it
    /// is still on screen a moment later, close it ourselves; if it already
    /// closed, `isVisible` is false and this does nothing.
    private func openWindow(_ route: Route?) {
        let window = popover.window
        MainWindowController.shared.show(route)
        DispatchQueue.main.async {
            if let window, window.isVisible { window.close() }
        }
    }

    /// Sparkle's window takes focus, which closes the popover; close it ourselves
    /// if it is still up, as `openWindow` does.
    private func checkForUpdates() {
        let window = popover.window
        updater.checkForUpdates()
        DispatchQueue.main.async {
            if let window, window.isVisible { window.close() }
        }
    }

    /// Same behaviour as before the redesign: pick an audio or video file,
    /// transcribe it, copy the text and save a .txt next to the file.
    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let job = fileJob
        job.start(url.lastPathComponent)
        Task {
            if let text = await controller.transcribeFile(url) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                let out = url.deletingPathExtension().appendingPathExtension("txt")
                try? text.write(to: out, atomically: true, encoding: .utf8)
                job.finish(.done(out.lastPathComponent))
            } else {
                job.finish(.failed)
            }
        }
    }
}

/// What changes the attention area's height, so it animates in and out.
private struct AttentionKey: Equatable {
    let a: Bool, m: Bool, speech: Double?, cleanup: Double?, error: String?, loading: Bool
    @MainActor init(controller: DictationController, permissions: PermissionsModel) {
        a = permissions.accessibility
        m = permissions.microphone
        speech = controller.speechDownload.map { $0.fraction < 1 ? 0 : 1 }
        cleanup = controller.cleanupDownload.map { $0.fraction < 1 ? 0 : 1 }
        error = controller.phase.isError ? "phase" : controller.speechLoadError
        if case .loading = controller.phase { loading = true } else { loading = false }
    }
}

// MARK: - Tokens

/// Fills for the popover, which sits on translucent system material rather
/// than on `Theme.paper`. (Not in `Theme`: only the popover needs them.)
private enum MenuTokens {
    /// Group background: a whisper of white that lifts off the material in
    /// both appearances (an opaque `Theme.surface` would look pasted on).
    static let tile = Color(nsColor: Theme.NS.dynamic(light: Theme.NS.hex(0xFFFFFF, 0.62),
                                                      dark: Theme.NS.hex(0xFFFFFF, 0.055)))
    /// Row hover in the action list: a step stronger than `Theme.hover`,
    /// which nearly vanishes on the material.
    static let rowHover = Color(nsColor: Theme.NS.dynamic(light: Theme.NS.hex(0x17171A, 0.075),
                                                          dark: Theme.NS.hex(0xFFFFFF, 0.09)))
}

// MARK: - Pieces

/// A translucent group: `MenuTokens.tile` + hairline, radius 10.
private struct MenuTile<Content: View>: View {
    var padding: CGFloat
    var spacing: CGFloat
    let content: Content

    init(padding: CGFloat, spacing: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(MenuTokens.tile))
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
            .clipShape(shape)
    }
}

/// Full-bleed hairline between the popover's three zones.
private struct MenuSeparator: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).accessibilityHidden(true)
    }
}

private struct MenuPermissionRow: View {
    let icon: String
    let title: String
    let reason: String
    let grant: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.warning)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.warning.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).textStyle(.title)
                Text(reason).font(Theme.Font.caption).foregroundStyle(Theme.ink2).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title) access needed. \(reason)")
            Spacer(minLength: 8)
            Button("Grant", action: grant)
                .buttonStyle(.harkPrimary)
                .controlSize(.small)
                .accessibilityLabel("Grant \(title) access")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct MenuProgressRow: View {
    let label: String
    /// nil = indeterminate (loading on the Neural Engine).
    let fraction: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let fraction {
                    Text(Format.percent(fraction))
                        .font(Theme.Font.mono)
                        .foregroundStyle(Theme.ink2)
                        .monospacedDigit()
                }
            }
            ProgressBar(value: fraction)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The last dictation in the serif, with copy / paste-again and a meta line.
private struct MenuLastDictation: View {
    let entry: HistoryEntry
    @EnvironmentObject private var controller: DictationController

    var body: some View {
        MenuTile(padding: 12, spacing: 6) {
            HStack(spacing: 2) {
                Text(entry.isCommand ? "Last command" : "Last dictation").textStyle(.eyebrow)
                Spacer(minLength: 0)
                IconButton(systemName: "doc.on.doc", help: "Copy", size: 22) { controller.copyLastResult() }
                IconButton(systemName: "text.insert", help: "Paste again", size: 22) { controller.pasteLastResult() }
            }
            .padding(.top, -3)
            .padding(.trailing, -4)
            Text(entry.text)
                .textStyle(.transcript)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            TimelineView(.everyMinute) { context in
                meta(now: context.date)
            }
        }
        .contextMenu {
            Button("Copy") { controller.copyLastResult() }
            Button("Paste again") { controller.pasteLastResult() }
        }
    }

    private func meta(now: Date) -> some View {
        var tail = ""
        if let app = entry.appName, !app.isEmpty { tail += " · \(app)" }
        tail += " · \(Format.relative(entry.date, now: now))"
        return Text(Format.ms(entry.latency) + tail)
            .font(Theme.Font.caption.monospacedDigit())
            .foregroundStyle(Theme.ink2)
            .lineLimit(1)
    }
}

/// A native-menu-style row: icon, label, optional second line, right-aligned
/// shortcut. A real `Button`, so keyboard and VoiceOver work.
private struct MenuRow: View {
    let icon: String
    let title: String
    var shortcut: String?
    var detail: String?
    var detailKind: MenuFileJob.Kind = .neutral
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.ink2)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Theme.Font.body).foregroundStyle(Theme.ink)
                    if let detail {
                        HStack(spacing: 4) {
                            detailIcon
                            Text(detail).lineLimit(1).truncationMode(.tail)
                        }
                        .font(Theme.Font.caption)
                        .foregroundStyle(detailKind == .failed ? Theme.danger : Theme.ink2)
                        .transition(.opacity)
                    }
                }
                Spacer(minLength: 8)
                if let shortcut {
                    Text(shortcut)
                        .font(Theme.Font.ui(12))
                        .foregroundStyle(Theme.ink3)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.vertical, detail == nil ? 0 : 3)
        }
        .buttonStyle(MenuRowStyle())
        .accessibilityHint(detail ?? "")
    }

    @ViewBuilder private var detailIcon: some View {
        switch detailKind {
        case .running: ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 12, height: 12)
        case .done: Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.positive)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9.5, weight: .semibold))
        case .neutral: EmptyView()
        }
    }
}

private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuRowBody(configuration: configuration)
    }

    private struct MenuRowBody: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .background(shape.fill(configuration.isPressed ? Theme.pressed
                                       : hovering && isEnabled ? MenuTokens.rowHover : .clear))
                .contentShape(shape)
                .hoverState($hovering)
        }
    }
}

/// Splits time saved into a tile value and unit: "45" s, "42" min, "3.2" h.
private enum MenuStatFormat {
    static func saved(minutes: Double) -> (value: String, unit: String) {
        if minutes < 1 { return ("\(Int((minutes * 60).rounded()))", "s") }
        if minutes < 60 { return ("\(Int(minutes.rounded()))", "min") }
        let hours = minutes / 60
        return (hours < 10 ? String(format: "%.1f", hours) : "\(Int(hours.rounded()))", "h")
    }
}

// MARK: - File transcription state

/// The "Transcribe file…" job. Kept outside the view so its progress and
/// result survive the popover closing (the open panel takes focus, which
/// usually dismisses the popover) and show when it is opened again.
@MainActor
private final class MenuFileJob: ObservableObject {
    static let shared = MenuFileJob()

    enum Kind { case neutral, running, done, failed }
    enum State: Equatable {
        case idle
        case running(String)
        /// The .txt file's name.
        case done(String)
        case failed

        var detail: String? {
            switch self {
            case .idle: return nil
            case .running(let name): return "Transcribing \(name)…"
            case .done: return "Copied, and saved next to the file"
            case .failed: return "Could not transcribe that file"
            }
        }
        var kind: Kind {
            switch self {
            case .idle: return .neutral
            case .running: return .running
            case .done: return .done
            case .failed: return .failed
            }
        }
        var isRunning: Bool { kind == .running }
    }

    @Published private(set) var state: State = .idle
    private var clear: DispatchWorkItem?

    func start(_ fileName: String) {
        clear?.cancel()
        state = .running(fileName)
    }

    /// Shows the result, then fades it after a minute.
    func finish(_ result: State) {
        state = result
        clear?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.state = .idle }
        clear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }
}

// MARK: - Popover window

/// A weak handle on the window that hosts the popover.
@MainActor
private final class MenuWindowRef {
    weak var window: NSWindow?
}

private struct MenuWindowReader: NSViewRepresentable {
    let ref: MenuWindowRef

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.ref = ref
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.ref = ref
        if let window = view.window { ref.window = window }
    }

    final class ReaderView: NSView {
        var ref: MenuWindowRef?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { ref?.window = window }
        }
    }
}
