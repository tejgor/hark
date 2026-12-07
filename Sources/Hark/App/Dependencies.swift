import SwiftUI
import HarkCore

/// Everything a Hark view may depend on. Views never reach for `.shared`
/// singletons; they read these as environment objects:
///
///     @EnvironmentObject private var controller: DictationController
///     @EnvironmentObject private var store: SettingsStore       // bind with $store.settings.x
///     @EnvironmentObject private var history: HistoryStore
///     @EnvironmentObject private var library: ModelLibrary
///     @EnvironmentObject private var permissions: PermissionsModel
///     @EnvironmentObject private var router: Router
///     @EnvironmentObject private var updater: Updater
///
/// A root view gets all of them (plus the ember tint) with `.harkEnvironment(deps)`.
@MainActor
struct HarkDependencies {
    let controller: DictationController
    let store: SettingsStore
    let history: HistoryStore
    let library: ModelLibrary
    let permissions: PermissionsModel
    let router: Router
    let updater: Updater

    /// The running app's dependencies: the real stores and the app's one
    /// `DictationController`. Created on first use.
    static let live: HarkDependencies = {
        let store = SettingsStore.shared
        let history = HistoryStore.shared
        return HarkDependencies(controller: DictationController(settingsStore: store, history: history),
                                store: store, history: history, library: .shared,
                                permissions: PermissionsModel(), router: Router(), updater: .live())
    }()

    /// In-memory dependencies for snapshots and previews; nothing touches the
    /// user's settings, history or model folders. Shape the controller's state
    /// afterwards with `deps.controller.applyPreviewState(...)`.
    ///
    ///     let deps = HarkDependencies.preview(history: [], accessibility: false)
    /// `settings` and `history` default to `SampleData`; `library` to `SampleData.library()`.
    static func preview(settings: HarkSettings? = nil,
                        history: [HistoryEntry]? = nil,
                        library: ModelLibrary? = nil,
                        accessibility: Bool = true,
                        microphone: Bool = true,
                        route: Route = .home,
                        updater: Updater? = nil) -> HarkDependencies {
        let settings = settings ?? SampleData.settings()
        let history = history ?? SampleData.history()
        let store = SettingsStore(preview: settings)
        let historyStore = HistoryStore(preview: history)
        let controller = DictationController(settingsStore: store, history: historyStore)
        controller.applyPreviewState(lastResult: history.first,
                                     cleanupModelName: settings.cleanupLevel == .full ? settings.cleanupModelSummary : nil)
        return HarkDependencies(controller: controller, store: store, history: historyStore,
                                library: library ?? SampleData.library(),
                                permissions: PermissionsModel(accessibility: accessibility, microphone: microphone),
                                router: Router(route: route), updater: updater ?? .preview())
    }
}

extension View {
    /// Injects every dependency as an environment object and tints native
    /// controls ember. Apply once at each root (window, popover, HUD, snapshot).
    ///
    ///     MainWindowView().harkEnvironment(.live)
    func harkEnvironment(_ deps: HarkDependencies) -> some View {
        self
            .environmentObject(deps.controller)
            .environmentObject(deps.store)
            .environmentObject(deps.history)
            .environmentObject(deps.library)
            .environmentObject(deps.permissions)
            .environmentObject(deps.router)
            .environmentObject(deps.updater)
            .tint(Theme.ember)
            // Default for text and native controls that don't set their own.
            .font(Theme.Font.body)
    }
}
