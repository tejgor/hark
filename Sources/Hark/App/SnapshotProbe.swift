import AppKit
import SwiftUI
import HarkCore

/// `Hark --snapshot <outDir> [filter]`
///
/// Renders every registered UI scene to `<outDir>/<name>-light.png` and
/// `<name>-dark.png` at 2x, then exits. `filter` is a substring of scene
/// names (`window-`, `page-models`, `menu`, `hud`, `components`).
///
/// Each scene is hosted in an `NSHostingView` inside an offscreen window with
/// a forced appearance, so real AppKit controls (fields, pickers, switches,
/// scroll views) render. Nothing here reads the user's settings, history or
/// model folders, starts the hotkey or loads a model: all data is synthetic
/// (`SampleData`), and the controller's state is set with `applyPreviewState`.
@MainActor
enum SnapshotProbe {
    static var isRequested: Bool { CommandLine.arguments.contains("--snapshot") }

    struct Scene {
        enum Chrome {
            /// A real `HarkWindow` (title bar, traffic lights) at the given size.
            case window
            /// A borderless window; size nil = the content's fitting size.
            case plain
        }
        let name: String
        let chrome: Chrome
        let size: CGSize?
        let make: () -> AnyView
    }

    static func run() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else {
            print("usage: Hark --snapshot <outDir> [filter]")
            return
        }
        let outDir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        let filter = i + 2 < args.count ? args[i + 2] : nil
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()

        let chosen = scenes.filter { filter == nil || $0.name.contains(filter!) }
        if chosen.isEmpty { print("no scene matches \"\(filter ?? "")\". Scenes: \(scenes.map(\.name).joined(separator: ", "))") }
        for scene in chosen {
            for (suffix, name) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                let url = outDir.appendingPathComponent("\(scene.name)-\(suffix).png")
                if render(scene, appearance: NSAppearance(named: name)!, to: url) {
                    print("wrote \(url.path)")
                } else {
                    print("FAILED \(scene.name)-\(suffix)")
                }
            }
        }
    }

    // MARK: - Rendering

    private static func render(_ scene: Scene, appearance: NSAppearance, to url: URL) -> Bool {
        let root = scene.make().environment(\.harkSnapshotMode, true)
        let window: NSWindow
        let host: NSView
        switch scene.chrome {
        case .window:
            let w = HarkWindow.make(rootView: AnyView(root), autosaveName: nil)
            w.allowsOffscreen = true
            if let size = scene.size { w.setContentSize(size) }
            window = w
            host = w.contentView!
        case .plain:
            let hosting = NSHostingView(rootView: AnyView(root))
            hosting.sceneBridgingOptions = []
            var size = scene.size ?? .zero
            if scene.size == nil {
                hosting.appearance = appearance
                size = hosting.fittingSize
            }
            let w = OffscreenWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                    backing: .buffered, defer: false)
            w.contentView = hosting
            window = w
            host = hosting
        }
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderFrontRegardless()

        // Let SwiftUI lay out, run onAppear, load images and settle animations.
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        // The window's frame view includes the traffic lights; plain scenes use the content view.
        let target: NSView = scene.chrome == .window ? (host.superview ?? host) : host
        let ok = capture(target, scale: 2, to: url)
        window.orderOut(nil)
        window.close()
        return ok
    }

    private static func capture(_ view: NSView, scale: CGFloat, to url: URL) -> Bool {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(bounds.width * scale), pixelsHigh: Int(bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return false }
        rep.size = bounds.size
        view.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: url)) != nil
    }

    // MARK: - Scenes

    static var scenes: [Scene] {
        var list: [Scene] = []

        // Full window, every page, rich data.
        for route in Route.allCases {
            list.append(Scene(name: "window-\(route.rawValue)", chrome: .window, size: HarkWindow.defaultSize) {
                let deps = HarkDependencies.preview(route: route)
                return AnyView(MainWindowView().harkEnvironment(deps))
            })
        }

        // Empty-data window variants.
        list.append(Scene(name: "window-home-empty", chrome: .window, size: HarkWindow.defaultSize) {
            let deps = HarkDependencies.preview(history: [], library: SampleData.emptyLibrary(),
                                                accessibility: false, microphone: false, route: .home)
            deps.controller.applyPreviewState(phase: .loading("Downloading Parakeet Ultra…"),
                                              speechDownload: .init(label: "Downloading Parakeet Ultra", fraction: 0.42),
                                              activeSpeechModel: nil, cleanupModelName: "Qwen3 0.6B")
            return AnyView(MainWindowView().harkEnvironment(deps))
        })
        list.append(Scene(name: "window-history-empty", chrome: .window, size: HarkWindow.defaultSize) {
            let deps = HarkDependencies.preview(history: [], route: .history)
            return AnyView(MainWindowView().harkEnvironment(deps))
        })
        list.append(Scene(name: "window-dictionary-empty", chrome: .window, size: HarkWindow.defaultSize) {
            var settings = SampleData.settings()
            settings.dictionary = []
            let deps = HarkDependencies.preview(settings: settings, route: .dictionary)
            return AnyView(MainWindowView().harkEnvironment(deps))
        })
        list.append(Scene(name: "window-snippets-empty", chrome: .window, size: HarkWindow.defaultSize) {
            var settings = SampleData.settings()
            settings.snippets = []
            let deps = HarkDependencies.preview(settings: settings, route: .snippets)
            return AnyView(MainWindowView().harkEnvironment(deps))
        })

        // Each page alone, tall, to inspect below-the-fold content.
        for route in Route.allCases {
            list.append(Scene(name: "page-\(route.rawValue)", chrome: .plain, size: CGSize(width: 740, height: 1400)) {
                let deps = HarkDependencies.preview(route: route)
                return AnyView(PageHost(route: route).background(Theme.paper).harkEnvironment(deps))
            })
        }
        // A dev build: the updater is off and General says so.
        list.append(Scene(name: "page-general-dev", chrome: .plain, size: CGSize(width: 740, height: 1400)) {
            let deps = HarkDependencies.preview(route: .general, updater: .preview(enabled: false))
            return AnyView(PageHost(route: .general).background(Theme.paper).harkEnvironment(deps))
        })

        // A recorded key (F13) as the dictation key.
        list.append(Scene(name: "page-general-custom", chrome: .plain, size: CGSize(width: 740, height: 1400)) {
            var settings = SampleData.settings()
            settings.triggerKey = TriggerKey(keyCode: 105)
            let deps = HarkDependencies.preview(settings: settings, route: .general)
            return AnyView(PageHost(route: .general).background(Theme.paper).harkEnvironment(deps))
        })

        // Acknowledgements with a code licence and a font licence open.
        list.append(Scene(name: "page-acknowledgements-open", chrome: .plain, size: CGSize(width: 740, height: 2000)) {
            let deps = HarkDependencies.preview(route: .acknowledgements)
            return AnyView(AcknowledgementsPage(expanded: ["mlx-swift", "fraunces"]).background(Theme.paper).harkEnvironment(deps))
        })

        // Menu bar popover.
        list.append(menuScene("menu-idle") { _ in })
        list.append(menuScene("menu-listening") { deps in
            deps.controller.applyPreviewState(phase: .listening(command: false, handsFree: false), level: 0.55,
                                              lastResult: deps.history.entries.first, cleanupModelName: "Qwen3 0.6B")
        })
        list.append(menuScene("menu-setup", history: [], accessibility: false, microphone: false) { deps in
            deps.controller.applyPreviewState(phase: .loading("Downloading Parakeet Ultra…"),
                                              speechDownload: .init(label: "Downloading Parakeet Ultra", fraction: 0.42),
                                              cleanupDownload: .init(label: "Downloading Qwen3 0.6B", fraction: 0.18),
                                              activeSpeechModel: nil, cleanupModelName: "Qwen3 0.6B")
        })
        list.append(menuScene("menu-update", updater: .preview(availableVersion: "0.2.0")) { _ in })
        list.append(menuScene("menu-error") { deps in
            deps.controller.applyPreviewState(phase: .error("Parakeet Ultra failed to load: the model files are damaged."),
                                              lastResult: deps.history.entries.first, cleanupModelName: "Qwen3 0.6B")
        })

        // The menu-bar icon in every phase, without and with the update dot,
        // through the same function MenuBarController uses.
        list.append(Scene(name: "menubar-icon", chrome: .plain, size: nil) {
            AnyView(MenuBarIconSheet())
        })

        // HUD over a photo-like backdrop.
        let preview = "so the plan for thursday is to ship the onboarding flow and then look at the history page"
        list.append(hudScene("hud-listening", phase: .listening(command: false, handsFree: false), level: 0.55))
        list.append(hudScene("hud-listening-preview", phase: .listening(command: false, handsFree: false), level: 0.6, preview: preview))
        list.append(hudScene("hud-listening-long", phase: .listening(command: false, handsFree: false), level: 0.6,
                             preview: preview + " and after that we should sit down with design to go over the new settings layout before friday"))
        list.append(hudScene("hud-handsfree", phase: .listening(command: false, handsFree: true), level: 0.4))
        list.append(hudScene("hud-handsfree-preview", phase: .listening(command: false, handsFree: true), level: 0.5, preview: preview))
        list.append(hudScene("hud-command", phase: .listening(command: true, handsFree: false), level: 0.5))
        list.append(hudScene("hud-command-preview", phase: .listening(command: true, handsFree: false), level: 0.5, preview: "make this sound friendlier"))
        list.append(hudScene("hud-processing", phase: .processing, level: 0))
        list.append(hudScene("hud-processing-preview", phase: .processing, level: 0, preview: preview))

        // Every shared component in its states.
        list.append(Scene(name: "components", chrome: .plain, size: nil) {
            AnyView(ComponentGallery().harkEnvironment(HarkDependencies.preview()))
        })
        return list
    }

    private static func menuScene(_ name: String, history: [HistoryEntry]? = nil, accessibility: Bool = true,
                                  microphone: Bool = true, updater: @autoclosure @escaping @MainActor () -> Updater = .preview(),
                                  configure: @escaping (HarkDependencies) -> Void) -> Scene {
        Scene(name: name, chrome: .plain, size: nil) {
            let deps = HarkDependencies.preview(history: history ?? SampleData.history(),
                                                accessibility: accessibility, microphone: microphone,
                                                updater: updater())
            configure(deps)
            return AnyView(PopoverBackdrop { MenuView() }.harkEnvironment(deps))
        }
    }

    private static func hudScene(_ name: String, phase: DictationController.Phase, level: Float, preview: String = "",
                                 editingLastPaste: Bool = false) -> Scene {
        Scene(name: name, chrome: .plain, size: HUDController.canvasSize) {
            let deps = HarkDependencies.preview()
            deps.controller.applyPreviewState(phase: phase, livePreview: preview, level: level, editingLastPaste: editingLastPaste)
            // Exactly what HUDController injects: the controller and the settings store.
            return AnyView(ZStack { HUDBackdrop(); HUDView() }
                .environmentObject(deps.controller)
                .environmentObject(deps.store))
        }
    }
}

/// A borderless window that can be placed off screen.
private final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Approximates the menu bar popover's material (which does not capture
/// offscreen): a desktop-ish margin and a rounded, bordered panel.
private struct PopoverBackdrop<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background(shape.fill(scheme == .dark ? Color(hex: 0x2A2A2E) : Color(hex: 0xF2F1EE)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10)))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
            .padding(28)
            .background(LinearGradient(colors: scheme == .dark ? [Color(hex: 0x23262E), Color(hex: 0x14161B)]
                                                              : [Color(hex: 0xC9D3DC), Color(hex: 0xE6E1D8)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

/// A mid-grey, photo-like desktop for HUD scenes.
private struct HUDBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x6F7C86), Color(hex: 0x8D8579), Color(hex: 0x5D5A58)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // Soft light blobs (blur filters do not capture offscreen, gradients do).
            RadialGradient(colors: [Color(hex: 0xD8C4A4).opacity(0.75), .clear], center: UnitPoint(x: 0.22, y: 0.2),
                           startRadius: 0, endRadius: 190)
            RadialGradient(colors: [Color(hex: 0x34495A).opacity(0.7), .clear], center: UnitPoint(x: 0.82, y: 0.75),
                           startRadius: 0, endRadius: 210)
            LinearGradient(colors: [.clear, Color.black.opacity(0.18)], startPoint: .center, endPoint: .bottom)
        }
    }
}

/// Rows of status-item images: no update, then an update waiting in the menu
/// (`Updater.preview(availableVersion:)`), each at menu-bar size and 4x.
private struct MenuBarIconSheet: View {
    private let phases: [(String, DictationController.Phase)] = [
        ("idle", .idle), ("listening", .listening(command: false, handsFree: false)),
        ("processing", .processing), ("loading", .loading("")), ("error", .error("")),
    ]
    private let updaters: [(String, Updater)] = [
        ("no update", .preview()), ("update waiting", .preview(availableVersion: "0.2.0")),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(updaters, id: \.0) { label, updater in
                VStack(alignment: .leading, spacing: 6) {
                    Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
                    HStack(alignment: .bottom, spacing: 18) {
                        ForEach(phases, id: \.0) { name, phase in
                            let image = MenuBarController.glyph(for: phase, updatePending: updater.availableVersion != nil)
                            VStack(spacing: 6) {
                                // As in the menu bar: a 24 pt strip.
                                icon(image, scale: 1)
                                    .frame(width: 30, height: 24)
                                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                                icon(image, scale: 4)
                                Text(name).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder private func icon(_ image: NSImage?, scale: CGFloat) -> some View {
        if let image {
            Image(nsImage: image).renderingMode(.template).resizable().interpolation(.high)
                .frame(width: image.size.width * scale, height: image.size.height * scale)
                .foregroundStyle(.primary)
        }
    }
}
