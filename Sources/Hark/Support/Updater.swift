import AppKit
import Combine
import Sparkle

/// In-app updates through Sparkle. Views read it as
/// `@EnvironmentObject private var updater: Updater`.
///
/// The feed (`SUFeedURL`) and the EdDSA public key (`SUPublicEDKey`) come from
/// Info.plist; `scripts/build-app.sh` sets the feed on release builds only, so
/// dev builds (`ai.hark.Hark.dev`) and builds without a key never start the
/// updater (`isEnabled` is false and the controls say why).
///
/// Scheduled checks never pop a window over the app the user is dictating
/// into: a found update shows its window by itself only when Sparkle reports
/// immediate focus (just after launch); otherwise it waits as `availableVersion`,
/// shown as a dot on the menu-bar icon and a row in the menu popover, until the
/// user asks for it.
@MainActor
final class Updater: ObservableObject {
    /// False for dev builds, builds without a feed or key, and previews that say so.
    let isEnabled: Bool
    /// Why updates are off, for the General page (nil when enabled).
    let offReason: String?
    /// Sparkle is idle and a check can start (false while one is running).
    @Published private(set) var canCheck: Bool
    /// A version a scheduled check found and is holding back, e.g. "0.2.0".
    /// The menu-bar icon shows a dot while it is set.
    @Published private(set) var availableVersion: String?

    @Published var automaticallyChecks: Bool {
        didSet { controller?.updater.automaticallyChecksForUpdates = automaticallyChecks }
    }
    @Published var automaticallyDownloads: Bool {
        didSet { controller?.updater.automaticallyDownloadsUpdates = automaticallyDownloads }
    }

    private let controller: SPUStandardUpdaterController?
    // SPUStandardUpdaterController holds its delegates weakly.
    private let driverDelegate: UserDriverDelegate?
    private let updaterDelegate: UpdaterLogDelegate?

    /// The running app's updater. Starts Sparkle (and its scheduled checks) when enabled.
    static func live() -> Updater {
        let info = Bundle.main.infoDictionary ?? [:]
        let feed = (info["SUFeedURL"] as? String) ?? ""
        let key = (info["SUPublicEDKey"] as? String) ?? ""
        if AppChannel.isDev { return Updater(offReason: devReason) }
        if feed.isEmpty || key.isEmpty {
            return Updater(offReason: "This build doesn't check for updates. Download Hark again for a newer version.")
        }
        return Updater(offReason: nil)
    }

    /// A stand-in for snapshots and previews; never talks to Sparkle.
    static func preview(enabled: Bool = true, automaticallyChecks: Bool = true,
                        availableVersion: String? = nil) -> Updater {
        Updater(previewEnabled: enabled, automaticallyChecks: automaticallyChecks,
                availableVersion: availableVersion)
    }

    private static let devReason = "Development builds update with scripts/install.sh."

    private init(offReason: String?) {
        isEnabled = offReason == nil
        self.offReason = offReason
        guard isEnabled else {
            controller = nil
            driverDelegate = nil
            updaterDelegate = nil
            canCheck = false
            automaticallyChecks = false
            automaticallyDownloads = false
            return
        }
        let delegate = UserDriverDelegate()
        let logDelegate = UpdaterLogDelegate()
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: logDelegate,
                                                      userDriverDelegate: delegate)
        self.controller = controller
        driverDelegate = delegate
        updaterDelegate = logDelegate
        let updater = controller.updater
        canCheck = updater.canCheckForUpdates
        automaticallyChecks = updater.automaticallyChecksForUpdates
        automaticallyDownloads = updater.automaticallyDownloadsUpdates
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheck)
        delegate.onHeldBack = { [weak self] version in self?.availableVersion = version }
    }

    private init(previewEnabled: Bool, automaticallyChecks: Bool, availableVersion: String?) {
        isEnabled = previewEnabled
        offReason = previewEnabled ? nil : Self.devReason
        controller = nil
        driverDelegate = nil
        updaterDelegate = nil
        canCheck = previewEnabled
        self.automaticallyChecks = previewEnabled && automaticallyChecks
        automaticallyDownloads = false
        self.availableVersion = availableVersion
    }

    /// Checks now and shows the result (or the update a scheduled check held
    /// back). Activates Hark first: as an accessory app it is usually not
    /// active, and Sparkle's window would open behind the front app.
    func checkForUpdates() {
        guard let controller else { return }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }
}

/// Gentle reminders for a menu-bar app (see Sparkle's "Gentle Update Reminders").
private final class UserDriverDelegate: NSObject, SPUStandardUserDriverDelegate {
    /// Called with the version of a scheduled update that was not shown, and
    /// with nil once the update session ends (installed, skipped or dismissed).
    var onHeldBack: ((String?) -> Void)?

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                               andInImmediateFocus immediateFocus: Bool) -> Bool {
        // Immediate focus is right after launch; any other time the user may be
        // mid-dictation in another app, and a window taking focus would break the paste.
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if handleShowingUpdate {
            // Bring Sparkle's window to the front; an accessory app is rarely active.
            NSApp.activate()
        } else {
            let version = update.displayVersionString
            Log.event("update \(version) waiting in the menu")
            Task { @MainActor in self.onHeldBack?(version) }
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        Task { @MainActor in self.onHeldBack?(nil) }
    }

    func standardUserDriverWillFinishUpdateSession() {
        Task { @MainActor in self.onHeldBack?(nil) }
    }
}

/// Writes the update steps that matter for support to the event log
/// (`Log.event`): a version found, an install starting, a check failing.
/// A check that finds nothing logs nothing.
private final class UpdaterLogDelegate: NSObject, SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        Log.event("update available: \(item.displayVersionString) (\(item.versionString))")
    }

    /// Automatic install: downloaded and ready, installed when Hark quits.
    /// (`willInstallUpdate` isn't called on that path.)
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        Log.event("update \(item.displayVersionString) (\(item.versionString)) ready; installs when Hark quits")
        return false   // Sparkle's default: install at quit
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        Log.event("installing update \(item.displayVersionString) (\(item.versionString))")
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        guard let error = error as NSError? else { return }
        if error.domain == SUSparkleErrorDomain,
           [SUError.noUpdateError, .installationCanceledError].map({ Int($0.rawValue) }).contains(error.code) { return }
        Log.event("update failed (\(error.domain) \(error.code)): \(error.localizedDescription)")
    }
}
