import Cocoa
import AVFoundation

/// Live Accessibility and Microphone permission state for the UI.
///
///     @EnvironmentObject private var permissions: PermissionsModel
///     if !permissions.accessibility { Button("Grant") { permissions.grantAccessibility() } }
///
/// The live model re-checks about once a second while Hark is active or its
/// main window is on screen, and whenever Hark becomes active, so granting
/// access in System Settings shows up without a relaunch. Snapshot models are
/// built with fixed values (`PermissionsModel(accessibility:microphone:)`) and never change.
@MainActor
final class PermissionsModel: ObservableObject {
    /// Hark is trusted for Accessibility (global hotkey + pasting).
    @Published private(set) var accessibility: Bool
    /// Microphone access is authorized.
    @Published private(set) var microphone: Bool
    /// True until the user has answered the microphone prompt once.
    @Published private(set) var microphoneUndetermined: Bool

    var allGranted: Bool { accessibility && microphone }

    private let isLive: Bool
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    /// The live model (use `HarkDependencies.live.permissions`, not a new one).
    init() {
        isLive = true
        accessibility = Permissions.accessibilityGranted
        microphone = Permissions.microphoneGranted
        microphoneUndetermined = AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Self.someoneIsLooking else { return }
                self.refresh()
            }
        }
    }

    /// A fixed model for snapshots and previews.
    init(accessibility: Bool, microphone: Bool, microphoneUndetermined: Bool = false) {
        isLive = false
        self.accessibility = accessibility
        self.microphone = microphone
        self.microphoneUndetermined = microphoneUndetermined && !microphone
    }

    /// Re-reads both permissions; publishes only on change.
    func refresh() {
        guard isLive else { return }
        let ax = Permissions.accessibilityGranted
        let mic = Permissions.microphoneGranted
        let undetermined = AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        if ax != accessibility {
            accessibility = ax
            Log.event("accessibility \(ax ? "granted" : "missing")")
        }
        if mic != microphone {
            microphone = mic
            Log.event("microphone \(mic ? "granted" : "missing")")
        }
        if undetermined != microphoneUndetermined { microphoneUndetermined = undetermined }
    }

    /// Opens System Settings › Privacy › Accessibility (Hark is already listed:
    /// it asks at launch).
    func grantAccessibility() {
        guard isLive else { return }
        Permissions.openAccessibilitySettings()
    }

    /// Shows the system prompt the first time, System Settings after that.
    func grantMicrophone() {
        guard isLive else { return }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async { self?.refresh() }
            }
        } else {
            Permissions.openMicrophoneSettings()
        }
    }

    func openAccessibilitySettings() { if isLive { Permissions.openAccessibilitySettings() } }
    func openMicrophoneSettings() { if isLive { Permissions.openMicrophoneSettings() } }
    /// Keyboard settings, for "Press 🌐 key to: Do Nothing".
    func openKeyboardSettings() { if isLive { Permissions.openKeyboardSettings() } }

    /// Poll only while a person could be looking at a permission row.
    private static var someoneIsLooking: Bool {
        NSApp.isActive || NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
    }
}
