import SwiftUI
import HarkCore

@main
enum HarkMain {
    @MainActor static func main() {
        HarkFonts.register() // before any view or probe touches Theme.Font
        // `Hark --clean "..."` is a terminal diagnostic (see CleanupProbe); no UI.
        if CleanupProbe.isRequested {
            Task.detached {
                await CleanupProbe.run()
                exit(0)
            }
            dispatchMain()
        }
        // `Hark --command "..." [--selection "..."]` runs command mode the same way.
        if CommandProbe.isRequested {
            Task.detached {
                await CommandProbe.run()
                exit(0)
            }
            dispatchMain()
        }
        if ModelsProbe.isRequested { ModelsProbe.run(); exit(0) }
        // `Hark --snapshot <dir> [filter]` renders the UI to PNGs (see SnapshotProbe).
        if SnapshotProbe.isRequested { SnapshotProbe.run(); exit(0) }
        // `Hark --asr <model> <files>` times a speech model (see SpeechProbe).
        if SpeechProbe.isRequested {
            Task.detached {
                await SpeechProbe.run()
                exit(0)
            }
            dispatchMain()
        }
        // AppKit lifecycle: the menu bar item (MenuBarController) and the main
        // window (MainWindowController) are both AppKit-managed, so they can be
        // opened from the popover, at launch and from anywhere else in code.
        AppChannel.importReleaseDataIfNeeded() // before the stores load
        let app = NSApplication.shared
        app.delegate = AppDelegate.shared
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// `NSApplication.delegate` is weak.
    static let shared = AppDelegate()

    var controller: DictationController { HarkDependencies.live.controller }
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        // The grants are tied to the signature, so this line shows at a glance
        // whether an update (or a re-signed build) kept them.
        let grants = "accessibility \(Permissions.accessibilityGranted ? "granted" : "missing"), "
            + "microphone \(Permissions.microphoneGranted ? "granted" : "missing")"
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        Log.event("launched \(BuildInfo.summary) on macOS \(system); \(grants)")
        menuBar = MenuBarController(deps: .live)
        controller.start()
        MainMenu.ensureEditMenu() // app menu (Quit) + Edit, for the main window's text fields
        MainWindowController.shared.showAtLaunchIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        OutputMuter.restoreAndWait()
        Log.event("quit")
        EventLog.flush()
    }

    /// Closing the main window never quits; Hark lives in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening Hark again (Finder, Spotlight) while it runs shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindowController.shared.show()
        return false
    }
}
