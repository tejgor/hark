import AppKit
import Combine
import SwiftUI

/// The menu bar item and its popover, owned by AppKit.
///
/// This replaces `MenuBarExtra(.window)`. On macOS 26 that window's glass
/// backing and its content fell out of step whenever the popover's height
/// changed while it was open (a load finishing, a download tile appearing,
/// the cleanup caption), leaving a rounded ghost behind a square panel.
/// Here the panel's frame is ours: it is re-measured on every content size
/// change and pinned by its top edge just under the menu bar.
@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    private let deps: HarkDependencies
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel = MenuPanel()
    private let effect = NSVisualEffectView()
    private var host: MenuHostingView?
    private var clickMonitor: Any?
    private var iconSink: AnyCancellable?
    /// When the panel last closed because it lost key. A click on the status
    /// item first steals key (closing the panel), then sends its action; this
    /// keeps that click from reopening it.
    private var closedAt = Date.distantPast

    private static let cornerRadius: CGFloat = 12
    /// Gap between the menu bar and the panel's top edge.
    private static let gap: CGFloat = 4
    /// Minimum distance from the screen's sides.
    private static let margin: CGFloat = 8

    init(deps: HarkDependencies) {
        self.deps = deps
        super.init()

        if let button = item.button {
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        // The icon follows the dictation phase, with a dot while an update
        // waits in the menu (automatic install off; see Updater).
        iconSink = deps.controller.$phase
            .removeDuplicates()
            .combineLatest(deps.updater.$availableVersion.map { $0 != nil }.removeDuplicates())
            .sink { [weak self] phase, updatePending in
                self?.item.button?.image = Self.glyph(for: phase, updatePending: updatePending)
                self?.item.button?.toolTip = (AppChannel.isDev ? "Hark Dev" : "Hark")
                    + (updatePending ? ": update available" : "")
            }

        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.roundedMask(radius: Self.cornerRadius)
        panel.contentView = effect
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
    }

    /// The status item's image. Also rendered by the `menubar-icon` snapshot.
    /// An error shows the warning sign alone: it matters more than an update.
    static func glyph(for phase: DictationController.Phase, updatePending: Bool) -> NSImage? {
        switch phase {
        case .listening: return MenuBarGlyph.image(.listening, badged: updatePending)
        case .processing: return MenuBarGlyph.image(.processing, badged: updatePending)
        case .loading: return MenuBarGlyph.image(.loading, badged: updatePending)
        case .idle: return MenuBarGlyph.image(.idle, badged: updatePending)
        case .error:
            let image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Hark: error")
            image?.isTemplate = true
            return image
        }
    }

    // MARK: Show / hide

    @objc private func toggle() {
        if panel.isVisible {
            close()
        } else if Date().timeIntervalSince(closedAt) > 0.25 {
            show()
        }
    }

    func show() {
        // A fresh view per opening, as MenuBarExtra did: nothing observes the
        // controller while the popover is closed, and transient state resets.
        let host = MenuHostingView(rootView: AnyView(
            MenuView()
                .frame(maxHeight: .infinity, alignment: .top)
                .harkEnvironment(deps)
        ))
        host.sizingOptions = [.intrinsicContentSize]
        host.onSizeChange = { [weak self] in self?.layout() }
        self.host?.removeFromSuperview()
        self.host = host
        effect.addSubview(host)

        layout()
        panel.makeKeyAndOrderFront(nil)
        // Becoming key gives the first control (the cleanup picker) a focus
        // ring; a menu opens with nothing focused. Tab still moves focus.
        panel.makeFirstResponder(nil)
        item.button?.highlight(true)

        // Clicks in other apps (a non-activating panel is not always told it
        // lost key when another app takes a click).
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func close() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        didHide()
    }

    /// Teardown for every way the panel goes away. Idempotent.
    private func didHide() {
        guard host != nil else { return }
        closedAt = Date()
        item.button?.highlight(false)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        host?.removeFromSuperview()
        host = nil
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    /// `MenuView` closes its window directly (`NSWindow.close`) after opening
    /// the main window.
    func windowWillClose(_ notification: Notification) { didHide() }

    // MARK: Layout

    /// Sizes the panel to the content and pins its top edge under the status item.
    private func layout() {
        guard let host, let button = item.button, let buttonWindow = button.window else { return }
        let size = NSSize(width: MenuView.width, height: ceil(host.fittingSize.height))
        guard size.height > 0 else { return }

        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? anchor
        // Centred under the status item, then kept on screen.
        var x = (anchor.midX - size.width / 2).rounded()
        x = min(x, bounds.maxX - Self.margin - size.width)
        x = max(x, bounds.minX + Self.margin)
        let top = min(anchor.minY, bounds.maxY) - Self.gap

        let frame = NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
        if frame != panel.frame {
            panel.setFrame(frame, display: false)
            panel.invalidateShadow()
        }
        // Set explicitly: autoresizing from the host's initial zero frame
        // leaves it zero-sized, and SwiftUI then centres the menu on its corner.
        effect.frame = NSRect(origin: .zero, size: size)
        host.frame = effect.bounds
        panel.displayIfNeeded()
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Borderless, non-activating: it takes keys (shortcuts, Escape) without
/// bringing Hark forward, like a menu.
private final class MenuPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: MenuView.width, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Reports SwiftUI content size changes so the panel can follow them.
private final class MenuHostingView: NSHostingView<AnyView> {
    var onSizeChange: (() -> Void)?

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        // After SwiftUI's update pass, so the new size is measurable.
        DispatchQueue.main.async { [weak self] in self?.onSizeChange?() }
    }
}
