import SwiftUI
import HarkCore

/// General page: the dictation key and its gestures, microphone, system
/// behaviour and permissions. Models are chosen on the Models page.
struct GeneralPage: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var permissions: PermissionsModel
    @EnvironmentObject private var updater: Updater
    @EnvironmentObject private var router: Router
    @Environment(\.harkSnapshotMode) private var snapshot

    @State private var devices: [AudioDevices.Device] = []
    @State private var launchAtLogin = false
    @State private var recording = KeyRecording.idle

    private var key: TriggerKey { store.settings.triggerKey }

    var body: some View {
        PageScaffold(title: "General", subtitle: "Hotkey, microphone, system and updates.") {
            hotkeySection
            microphoneSection
            systemSection
            permissionsSection
            updatesSection
            buildLine
        }
        .onAppear(perform: load)
    }

    private func load() {
        if snapshot {
            // Fixed stand-ins: no real device names or login-item state in snapshots.
            devices = [.init(id: "snapshot.builtin", name: "MacBook Pro Microphone"),
                       .init(id: "snapshot.usb", name: "USB Audio Interface")]
            launchAtLogin = true
        } else {
            devices = AudioDevices.inputDevices()
            launchAtLogin = LaunchAtLogin.isEnabled
        }
    }

    // MARK: - Hotkey

    private var hotkeySection: some View {
        CardSection("Dictation key", padding: Theme.Space.l) {
            HStack(spacing: Theme.Space.m) {
                ForEach(TriggerKey.presets) { option in
                    KeyTile(keycap: Keycap(option, size: .large),
                            name: option == .fn ? "fn / Globe" : option.shortLabel,
                            isSelected: key == option && recording != .listening) {
                        recording = .idle
                        store.settings.triggerKey = option
                    }
                    .accessibilityLabel(option.shortLabel)
                }
                CustomKeyTile(key: key.isCustom ? key : nil, recording: $recording) {
                    store.settings.triggerKey = $0
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            if let note = customKeyNote {
                Text(note)
                    .font(Theme.Font.caption)
                    .foregroundStyle(recording.refusal != nil ? Theme.danger : Theme.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Space.xs)
                    .transition(.opacity)
            }

            RowDivider(inset: 0)
                .padding(.vertical, Theme.Space.xs)
            gestureLegend

            if key == .fn {
                fnNotice
                    .transition(.opacity)
            }
        }
        .harkAnimation(value: key)
        .harkAnimation(value: customKeyNote)
    }

    /// The line under the tiles: recording instructions, why a key was
    /// refused, or what a custom key means for the apps that use it.
    private var customKeyNote: String? {
        if recording == .listening { return "Press the key you want to hold for dictation. Esc to cancel." }
        if let refusal = recording.refusal { return refusal }
        guard key.isCustom else { return nil }
        if key.isModifier { return "Click Custom again to pick another key." }
        return "While \(key.shortLabel) is the dictation key, apps don't see it unless ⌘, ⌃ or ⌥ is held. Click Custom again to pick another key."
    }

    private var gestureLegend: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Theme.Space.l, verticalSpacing: 10) {
            legendRow(KeyCombo.hold(key), "Hold", "Dictate. Release to paste.")
            legendRow(KeyCombo.doubleTap(key), "Double-tap", "Hands-free. Tap again to finish.")
            legendRow(KeyCombo.shift(key), "Shift + key", "Command on the selection, or on what you just dictated.")
            legendRow(KeyCombo(["esc"]), "Escape", "Cancel while listening.")
            legendRow(KeyCombo(["⌥", "⌘", "Z"]), "Undo paste", "Take back what Hark just pasted, one step at a time.")
        }
        .padding(.horizontal, Theme.Space.xs)
    }

    private func legendRow(_ combo: KeyCombo, _ gesture: String, _ text: String) -> some View {
        GridRow {
            combo
            Text(gesture).textStyle(.body)
            Text(text).textStyle(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var fnNotice: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "globe")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Set “Press \(Image(systemName: "globe")) key to” to “Do Nothing”")
                    .textStyle(.body)
                Text("Otherwise macOS opens the emoji picker when you press fn.")
                    .textStyle(.caption)
            }
            Spacer(minLength: Theme.Space.s)
            Button("Open Keyboard Settings") { permissions.openKeyboardSettings() }
                .buttonStyle(.harkSecondary)
                .controlSize(.small)
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(Theme.warning.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(Theme.warning.opacity(0.22))
        )
    }

    // MARK: - Microphone

    /// The saved input, if it is not connected right now.
    private var missingDeviceUID: String? {
        guard let uid = store.settings.inputDeviceUID, !devices.isEmpty || snapshot,
              !devices.contains(where: { $0.id == uid }) else { return nil }
        return uid
    }

    private var microphoneSection: some View {
        CardSection("Microphone") {
            SettingRow(title: "Input",
                       subtitle: missingDeviceUID != nil ? "Not connected. Using the system default for now." : nil) {
                Picker("Input", selection: $store.settings.inputDeviceUID) {
                    Text("System default").tag(String?.none)
                    if !devices.isEmpty { Divider() }
                    ForEach(devices) { Text($0.name).tag(String?.some($0.id)) }
                    if let missing = missingDeviceUID {
                        Divider()
                        Text("Unavailable microphone").tag(String?.some(missing))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            RowDivider()
            SettingToggle("Keep microphone warm",
                          subtitle: "Instant start. The orange mic indicator stays on.",
                          isOn: $store.settings.keepMicWarm)
            RowDivider()
            SettingToggle("Start and stop sounds", isOn: $store.settings.playSounds)
            RowDivider()
            SettingToggle("Mute other audio while dictating",
                          subtitle: "Silences music and video while you speak, then turns the sound back on.",
                          isOn: $store.settings.muteOutputWhileListening)
            RowDivider()
            SettingToggle("Live transcript while speaking",
                          subtitle: "Shows the words in the HUD as you talk.",
                          isOn: $store.settings.showLivePreview)
        }
    }

    // MARK: - System

    private var systemSection: some View {
        CardSection("System") {
            SettingToggle("Restore clipboard after pasting",
                          subtitle: "Hark pastes through the clipboard, then puts back what was there.",
                          isOn: $store.settings.restoreClipboard)
            RowDivider()
            SettingToggle("Launch at login", isOn: Binding(
                get: { launchAtLogin },
                set: { on in
                    guard !snapshot else { launchAtLogin = on; return }
                    LaunchAtLogin.set(on)
                    // Reflect what actually happened (registering can fail).
                    launchAtLogin = LaunchAtLogin.isEnabled
                }
            ))
        }
    }

    // MARK: - Updates

    @ViewBuilder private var updatesSection: some View {
        CardSection("Updates") {
            if updater.isEnabled {
                SettingToggle("Check for updates automatically",
                              subtitle: "Once a day. New versions wait in the menu until you open them.",
                              isOn: $updater.automaticallyChecks)
                RowDivider()
                SettingToggle("Install updates automatically",
                              subtitle: "Downloads in the background and installs the next time Hark quits.",
                              isOn: $updater.automaticallyDownloads)
                    .disabled(!updater.automaticallyChecks)
            } else {
                SettingRow(title: "Updates are off in this build", subtitle: updater.offReason) { EmptyView() }
            }
        }
    }

    /// Which build this is (a "+" after the commit means it had uncommitted
    /// changes), with the manual update check and Acknowledgements below it.
    private var buildLine: some View {
        VStack(spacing: Theme.Space.s) {
            Text(BuildInfo.summary)
                .textStyle(.mono)
                .textSelection(.enabled)
            HStack(spacing: Theme.Space.l) {
                if updater.isEnabled {
                    Button("Check for updates…", action: updater.checkForUpdates)
                        .buttonStyle(.harkLink)
                        .disabled(!updater.canCheck)
                }
                Button("Acknowledgements") { router.route = .acknowledgements }
                    .buttonStyle(.harkLink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - Permissions

    private var permissionsSection: some View {
        CardSection("Permissions") {
            permissionRow(title: "Accessibility", icon: "accessibility",
                          reason: "To notice the dictation key and paste the text.",
                          granted: permissions.accessibility,
                          grant: permissions.grantAccessibility,
                          open: permissions.openAccessibilitySettings)
            RowDivider()
            permissionRow(title: "Microphone", icon: "mic",
                          reason: "To hear you. Only while you hold the key, unless kept warm.",
                          granted: permissions.microphone,
                          grant: permissions.grantMicrophone,
                          open: permissions.openMicrophoneSettings)
        }
    }

    private func permissionRow(title: String, icon: String, reason: String, granted: Bool,
                               grant: @escaping () -> Void, open: @escaping () -> Void) -> some View {
        SettingRow(title: title, subtitle: reason, icon: icon) {
            HStack(spacing: Theme.Space.m) {
                StatusPill(granted ? "Granted" : "Not granted", kind: granted ? .positive : .warning)
                Group {
                    if granted {
                        Button("Open settings", action: open).buttonStyle(.harkSecondary)
                    } else {
                        Button("Grant…", action: grant).buttonStyle(.harkPrimary)
                    }
                }
                .controlSize(.small)
                .frame(minWidth: 100, alignment: .trailing)
            }
        }
    }
}

// MARK: - Key tiles

/// A selectable tile with a large keycap and the key's name beneath.
private struct KeyTile: View {
    let keycap: Keycap
    let name: String
    let isSelected: Bool
    /// Instead of ink (selected) or ink2.
    var nameColor: Color?
    let action: () -> Void

    var body: some View {
        ChoiceCard(isSelected: isSelected, showsRadio: false, action: action) {
            VStack(spacing: 10) {
                keycap
                Text(name)
                    .font(Theme.Font.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(nameColor ?? (isSelected ? Theme.ink : Theme.ink2))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85) // five tiles: "Right Command" at the default window width
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }
}

/// Where recording a custom dictation key stands.
private enum KeyRecording: Equatable {
    case idle, listening
    /// The key pressed can't be the dictation key, and why.
    case refused(String)

    var refusal: String? {
        if case .refused(let reason) = self { return reason }
        return nil
    }
}

/// The fifth tile: a key the user records. Shows the recorded key when it is
/// the dictation key, a plus otherwise, and "Press a key" while recording.
///
/// Recording follows `recording`: `.listening` runs the `KeyRecorder` and
/// pauses the hotkey, anything else ends both. It lives in this leaf view so
/// the page doesn't observe the controller (which publishes while listening).
private struct CustomKeyTile: View {
    /// The current dictation key, if it is a custom one.
    let key: TriggerKey?
    @Binding var recording: KeyRecording
    let onRecorded: (TriggerKey) -> Void

    @EnvironmentObject private var controller: DictationController
    @State private var recorder = KeyRecorder()

    private var isListening: Bool { recording == .listening }

    var body: some View {
        KeyTile(keycap: keycap, name: isListening ? "Press a key" : "Custom",
                isSelected: key != nil || isListening,
                nameColor: isListening ? Theme.emberText : nil) {
            recording = isListening ? .idle : .listening
        }
        .help(key == nil ? "Record any key as the dictation key" : "Record a different key")
        .accessibilityLabel(isListening ? "Recording. Press a key."
                            : key.map { "Custom: \($0.shortLabel)" } ?? "Custom key")
        .onChange(of: isListening) { _, listening in
            listening ? start() : stop()
        }
        .onDisappear {
            if isListening { recording = .idle }
            stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if isListening { recording = .idle }
        }
    }

    private var keycap: Keycap {
        if isListening { return Keycap(symbol: "ellipsis", size: .large) }
        return key.map { Keycap($0, size: .large) } ?? Keycap(symbol: "plus", size: .large)
    }

    private func start() {
        controller.setRecordingHotkey(true)
        recorder.start { result in
            switch result {
            case .key(let newKey):
                recording = .idle
                onRecorded(newKey)
            case .rejected(let reason): recording = .refused(reason)
            case .cancelled: recording = .idle
            }
        }
    }

    private func stop() {
        recorder.stop()
        controller.setRecordingHotkey(false)
    }
}
