import SwiftUI
import HarkCore

/// The main window's root: the inset sidebar and the current page, which
/// cross-fades when the route changes. Needs `.harkEnvironment(deps)`.
struct MainWindowView: View {
    @EnvironmentObject private var router: Router

    static let sidebarWidth: CGFloat = 208
    static let sidebarInset: CGFloat = 8

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: Self.sidebarWidth)
                .padding(Self.sidebarInset)
            PageHost(route: router.route)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.paper)
        .ignoresSafeArea()
        .frame(minWidth: HarkWindow.minimumSize.width, minHeight: HarkWindow.minimumSize.height)
    }
}

/// Shows one page; a quick cross-fade between pages.
struct PageHost: View {
    let route: Route

    var body: some View {
        ZStack {
            page.id(route).transition(.opacity)
        }
        .animation(Theme.Motion.page, value: route)
    }

    @ViewBuilder private var page: some View {
        switch route {
        case .home: HomePage()
        case .history: HistoryPage()
        case .dictionary: DictionaryPage()
        case .snippets: SnippetsPage()
        case .styles: StylesPage()
        case .cleanup: CleanupPage()
        case .models: ModelsPage()
        case .general: GeneralPage()
        case .acknowledgements: AcknowledgementsPage()
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject private var router: Router

    /// Space for the traffic lights above the wordmark.
    static let titlebarClearance: CGFloat = 44

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.sidebar, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: Self.titlebarClearance)
            HarkWordmark()
                .padding(.leading, 10)
                .padding(.bottom, 14)
            ForEach(Route.Group.allCases, id: \.self) { group in
                if let title = group.title {
                    Text(title)
                        .textStyle(.eyebrow)
                        .padding(.leading, 10)
                        .padding(.top, 16)
                        .padding(.bottom, 5)
                        .accessibilityAddTraits(.isHeader)
                }
                VStack(spacing: 1) {
                    ForEach(group.routes) { route in
                        NavRow(route: route, isSelected: router.route.sidebarRoute == route) { router.route = route }
                    }
                }
            }
            Spacer(minLength: Theme.Space.l)
            SidebarStatus()
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(shape.fill(Theme.sidebar))
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
    }
}

private struct NavRow: View {
    let route: Route
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.navRow, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: route.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.ember : Theme.ink2)
                    .frame(width: 18)
                Text(route.title)
                    .font(Theme.Font.ui(13, isSelected ? .medium : .regular))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                if isSelected {
                    shape.fill(Theme.surface)
                        .shadow(color: .black.opacity(scheme == .light ? 0.05 : 0), radius: 0.5, y: 0.5)
                        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
                } else if hovering {
                    shape.fill(Theme.hover)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .hoverState($hovering)
        .keyboardShortcut(KeyEquivalent(Character("\(Route.allCases.firstIndex(of: route)! + 1)")), modifiers: .command)
        .accessibilityLabel(route.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// Live status at the bottom of the sidebar: mark, state, active models, and
/// a progress bar while anything downloads. Clicking it opens Models.
private struct SidebarStatus: View {
    @EnvironmentObject private var controller: DictationController
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var router: Router
    @State private var hovering = false

    private var download: DictationController.DownloadStatus? {
        controller.speechDownload ?? controller.cleanupDownload
    }

    private var title: String {
        switch controller.phase {
        case .loading: return "Loading"
        default: return controller.phase.statusLabel
        }
    }

    private var subtitle: String {
        if let detail = controller.phase.detail { return detail }
        if let download { return download.label }
        let speech = ModelCatalog.speechSpec(for: controller.activeSpeechModel ?? store.settings.speechModel).name
        return "\(speech) · \(store.settings.cleanupSummary)"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button { router.route = .models } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    HarkMark(size: 18, state: controller.phase.markState)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            if case .error = controller.phase {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Theme.danger)
                            }
                            Text(title)
                                .font(Theme.Font.ui(12.5, .medium))
                                .foregroundStyle(controller.phase.isError ? Theme.danger : Theme.ink)
                        }
                        Text(subtitle)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.ink2)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
                if let download {
                    HStack(spacing: 8) {
                        ProgressBar(value: download.fraction < 1 ? download.fraction : nil)
                        if download.fraction < 1 {
                            Text(Format.percent(download.fraction))
                                .font(Theme.Font.mono)
                                .foregroundStyle(Theme.ink2)
                                .monospacedDigit()
                        }
                    }
                    .padding(.leading, 27)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(shape.fill(hovering ? Theme.hover : .clear))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .hoverState($hovering)
        .help("Models")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens Models")
    }
}
