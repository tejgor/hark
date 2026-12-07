import SwiftUI
import AppKit
import HarkCore

/// Styles page: the default tone (with a live before/after example) and the
/// per-app tones. Environment objects only (see `HarkDependencies`); no init
/// parameters.
struct StylesPage: View {
    @EnvironmentObject private var store: SettingsStore
    @Environment(\.harkSnapshotMode) private var snapshotMode

    @State private var confirmingReset = false
    /// Bumped when apps launch or quit, so the "Add app" menu is current.
    @State private var runningAppsTick = 0

    private var styles: [AppStyle] { store.settings.appStyles }

    /// Installed apps first, then the ones not on this Mac, each group in the
    /// stored order. Display only: the stored array is never reordered.
    private var groups: (installed: [AppStyle], missing: [AppStyle]) {
        var installed: [AppStyle] = []
        var missing: [AppStyle] = []
        for style in styles {
            if AppIcon.isInstalled(style.bundleID) { installed.append(style) } else { missing.append(style) }
        }
        return (installed, missing)
    }

    var body: some View {
        PageScaffold(title: "Styles", subtitle: "Match the tone to the app you are writing in.") {
            defaultTone
            apps
        }
        .harkAnimation(value: styles.map(\.bundleID))
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            runningAppsTick += 1
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            runningAppsTick += 1
        }
        .confirmationDialog("Reset app styles to the defaults?", isPresented: $confirmingReset) {
            Button("Reset", role: .destructive) { store.settings.appStyles = AppStyle.defaults }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your list of apps and their tones is replaced with Hark\u{2019}s defaults.")
        }
    }

    // MARK: Default tone

    private var defaultTone: some View {
        CardSection("Default tone") {
            SettingRow(title: "Apps not listed below") {
                StylesTonePicker(title: "Default tone", tone: $store.settings.defaultTone)
            }
            RowDivider()
            StylesToneExample(tone: store.settings.defaultTone)
        }
    }

    // MARK: Apps

    private var apps: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel("Apps") {
                HStack(spacing: Theme.Space.xs) {
                    addAppMenu
                    moreMenu
                }
            }
            Card(padding: 0) {
                let (installed, missing) = groups
                if styles.isEmpty {
                    EmptyState(icon: Route.styles.symbol, title: "No apps listed",
                               message: "Every app uses the default tone. Add an app to give it its own.")
                }
                ForEach(Array(installed.enumerated()), id: \.element.bundleID) { index, style in
                    if index > 0 { RowDivider(leading: StylesRow.textInset) }
                    row(style, installed: true)
                }
                if !missing.isEmpty {
                    if !installed.isEmpty { RowDivider(inset: 0) }
                    Text("Not installed on this Mac")
                        .textStyle(.eyebrow)
                        .padding(.horizontal, Theme.Space.l)
                        .padding(.top, 14)
                        .padding(.bottom, Theme.Space.xs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(missing.enumerated()), id: \.element.bundleID) { index, style in
                        if index > 0 { RowDivider(leading: StylesRow.textInset) }
                        row(style, installed: false)
                    }
                }
            }
        }
    }

    private func row(_ style: AppStyle, installed: Bool) -> some View {
        StylesRow(style: style, isInstalled: installed, tone: toneBinding(for: style.bundleID)) {
            store.settings.appStyles.removeAll { $0.bundleID == style.bundleID }
        }
        .transition(.opacity)
    }

    private func toneBinding(for bundleID: String) -> Binding<Tone> {
        Binding(
            get: { store.settings.appStyles.first { $0.bundleID == bundleID }?.tone ?? store.settings.defaultTone },
            set: { tone in
                if let i = store.settings.appStyles.firstIndex(where: { $0.bundleID == bundleID }) {
                    store.settings.appStyles[i].tone = tone
                }
            }
        )
    }

    private var addAppMenu: some View {
        let candidates = addableApps
        return Menu {
            if candidates.isEmpty {
                Text(snapshotMode ? "Open apps appear here" : "Every open app is already listed")
            } else {
                Section("Open apps") {
                    ForEach(candidates) { app in
                        Button {
                            add(app)
                        } label: {
                            Label { Text(app.name) } icon: { Image(nsImage: app.icon) }
                        }
                    }
                }
            }
        } label: {
            Label("Add app", systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(.harkSecondary)
        .controlSize(.small)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Give an open app its own tone")
    }

    private var moreMenu: some View {
        Menu {
            Button("Reset to defaults\u{2026}") { confirmingReset = true }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.harkGhost)
        .controlSize(.small)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }

    private func add(_ app: StylesRunningApp) {
        guard !store.settings.appStyles.contains(where: { $0.bundleID == app.bundleID }) else { return }
        store.settings.appStyles.append(AppStyle(bundleID: app.bundleID, name: app.name, tone: store.settings.defaultTone))
    }

    /// Regular apps running now that are not in the list, Hark excluded,
    /// sorted by name. Empty in snapshots so renders are deterministic.
    private var addableApps: [StylesRunningApp] {
        _ = runningAppsTick
        guard !snapshotMode else { return [] }
        let listed = Set(styles.map(\.bundleID))
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownID = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .compactMap { app -> StylesRunningApp? in
                guard app.activationPolicy == .regular, app.processIdentifier != ownPID,
                      let id = app.bundleIdentifier, id != ownID, !listed.contains(id),
                      seen.insert(id).inserted else { return nil }
                return StylesRunningApp(bundleID: id, name: app.localizedName ?? id, icon: StylesRunningApp.menuIcon(app.icon))
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Pieces

private struct StylesRunningApp: Identifiable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let icon: NSImage

    /// A 16pt copy of the app icon for a menu item.
    static func menuIcon(_ icon: NSImage?) -> NSImage {
        let source = icon ?? NSWorkspace.shared.icon(for: .applicationBundle)
        let size = NSSize(width: 16, height: 16)
        return NSImage(size: size, flipped: false) { rect in
            source.draw(in: rect)
            return true
        }
    }
}

/// Native tone menu with a fixed width, so a column of them lines up.
private struct StylesTonePicker: View {
    let title: String
    @Binding var tone: Tone

    var body: some View {
        Picker(title, selection: $tone) {
            ForEach(Tone.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: 150)
        .accessibilityLabel(title)
    }
}

/// What the tone does to one spoken sentence: raw speech above, Hark's
/// writing (serif) below. Cross-fades when the tone changes.
private struct StylesToneExample: View {
    let tone: Tone

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Theme.Space.m, verticalSpacing: 10) {
            GridRow {
                Text("You say").textStyle(.eyebrow)
                Text(tone.exampleSpoken)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .id("spoken-\(tone.rawValue)")
                    .transition(.opacity)
            }
            GridRow {
                Text("Hark writes").textStyle(.eyebrow)
                Text(tone.example)
                    .textStyle(.transcriptLarge)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .id("written-\(tone.rawValue)")
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.l)
        .padding(.top, 14)
        .padding(.bottom, Theme.Space.l)
        .animation(Theme.Motion.page, value: tone)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Example. You say: \(tone.exampleSpoken). Hark writes: \(tone.example)")
    }
}

private struct StylesRow: View {
    let style: AppStyle
    let isInstalled: Bool
    @Binding var tone: Tone
    let onDelete: () -> Void

    static let iconSize: CGFloat = 22
    /// Where the app name starts, for dividers that line up with it.
    static let textInset: CGFloat = Theme.Space.l + iconSize + Theme.Space.m

    var body: some View {
        HoverRow { hovering in
            if isInstalled {
                AppIcon(bundleID: style.bundleID, size: Self.iconSize)
            } else {
                // The generic app icon reads as a blank tile; a dashed app glyph says "missing".
                Image(systemName: "app.dashed")
                    .font(.system(size: 19, weight: .light))
                    .foregroundStyle(Theme.ink3)
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .accessibilityHidden(true)
            }
            Text(style.name)
                .font(Theme.Font.body)
                .foregroundStyle(isInstalled ? Theme.ink : Theme.ink2)
                .lineLimit(1)
                .help(style.bundleID)
            Spacer(minLength: Theme.Space.s)
            IconButton(systemName: "trash", help: "Remove \(style.name)", role: .destructive, action: onDelete)
                .opacity(hovering ? 1 : 0)
            StylesTonePicker(title: "Tone for \(style.name)", tone: $tone)
                .opacity(isInstalled ? 1 : 0.7)
        }
        .contextMenu {
            Picker("Tone", selection: $tone) {
                ForEach(Tone.allCases) { Text($0.label).tag($0) }
            }
            Divider()
            Button("Remove", role: .destructive, action: onDelete)
        }
        .accessibilityAction(named: "Remove", onDelete)
    }
}
