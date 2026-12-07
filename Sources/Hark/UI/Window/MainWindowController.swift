import Cocoa
import SwiftUI
import HarkCore

/// Owns the main "Hark" window. Open it from anywhere:
///
///     MainWindowController.shared.show()            // keeps the current page
///     MainWindowController.shared.show(.general)    // switches page first
///
/// `show` activates Hark and makes the window key, which also dismisses the
/// menu bar popover. Closing the window only hides it (the app keeps running
/// in the menu bar); the next `show` brings back the same window and page.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    static let shared = MainWindowController()

    private var window: HarkWindow?
    private var deps: HarkDependencies { .live }

    var isVisible: Bool { window?.isVisible ?? false }

    func show(_ route: Route? = nil) {
        if let route { deps.router.route = route }
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // If activation was refused (another app is busy), still put it on screen.
        if !window.isVisible || !NSApp.isActive { window.orderFrontRegardless() }
    }

    func close() { window?.performClose(nil) }

    private func makeWindow() -> HarkWindow {
        let router = deps.router
        let window = HarkWindow.make(rootView: AnyView(MainWindowView().harkEnvironment(deps)),
                                     autosaveName: "HarkMainWindow")
        window.onOpenSettings = { router.route = .general }
        window.delegate = self
        return window
    }

    // MARK: - Launch

    private static let launchedKey = "HarkHasLaunchedBefore"

    /// Opens the window on first launch, or when a permission is missing.
    /// Otherwise Hark stays quietly in the menu bar.
    func showAtLaunchIfNeeded() {
        let firstLaunch = !UserDefaults.standard.bool(forKey: Self.launchedKey)
        UserDefaults.standard.set(true, forKey: Self.launchedKey)
        if firstLaunch || !Permissions.accessibilityGranted || !Permissions.microphoneGranted {
            show(.home)
        }
    }
}

/// The main window: hidden title bar over a paper background, traffic lights
/// sitting inside the inset sidebar. Also used by the snapshot probe.
final class HarkWindow: NSWindow {
    static let defaultSize = NSSize(width: 920, height: 640)
    static let minimumSize = NSSize(width: 780, height: 540)

    /// ⌘, inside the window.
    var onOpenSettings: (() -> Void)?
    /// The snapshot probe renders the window off screen.
    var allowsOffscreen = false

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        allowsOffscreen ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    static func make(rootView: AnyView, autosaveName: String?) -> HarkWindow {
        let window = HarkWindow(contentRect: NSRect(origin: .zero, size: defaultSize),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: false)
        window.title = "Hark"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        // An empty unified toolbar gives the taller title bar, which moves the
        // traffic lights in from the edge so they sit inside the inset sidebar.
        let toolbar = NSToolbar(identifier: "HarkMainToolbar")
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.backgroundColor = Theme.NS.paper
        window.isReleasedWhenClosed = false
        window.minSize = minimumSize
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed

        let host = NSHostingView(rootView: rootView)
        host.sceneBridgingOptions = []
        window.contentView = host
        window.setContentSize(defaultSize)
        if let autosaveName {
            window.center()
            window.setFrameAutosaveName(autosaveName)
        }
        return window
    }

    /// Standard shortcuts work even though Hark (an accessory app) has no
    /// visible menu bar: ⌘W ⌘Q ⌘M ⌘, and the edit commands for text fields.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option),
              let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let shift = flags.contains(.shift)
        var action: Selector?
        switch (key, shift) {
        case ("w", false): performClose(nil); return true
        case ("q", false): NSApp.terminate(nil); return true
        case ("m", false): miniaturize(nil); return true
        case (",", false): onOpenSettings?(); return true
        case ("x", false): action = #selector(NSText.cut(_:))
        case ("c", false): action = #selector(NSText.copy(_:))
        case ("v", false): action = #selector(NSText.paste(_:))
        case ("a", false): action = #selector(NSResponder.selectAll(_:))
        case ("z", false): action = Selector(("undo:"))
        case ("z", true): action = Selector(("redo:"))
        default: break
        }
        guard let action else { return false }
        return NSApp.sendAction(action, to: nil, from: self)
    }
}

/// Makes sure the app has an Edit menu, so text editing shortcuts reach text
/// fields everywhere (popover included). SwiftUI normally provides one; this
/// only fills the gap if it did not.
@MainActor
enum MainMenu {
    static func ensureEditMenu() {
        let main = NSApp.mainMenu ?? NSMenu(title: "Main")
        let hasEdit = main.items.contains { item in
            item.submenu?.items.contains { $0.action == #selector(NSText.paste(_:)) } ?? false
        }
        guard !hasEdit else { return }
        if main.items.isEmpty {
            let appItem = NSMenuItem()
            let appMenu = NSMenu(title: "Hark")
            appMenu.addItem(withTitle: "Quit Hark", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            appItem.submenu = appMenu
            main.addItem(appItem)
        }
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }
}
