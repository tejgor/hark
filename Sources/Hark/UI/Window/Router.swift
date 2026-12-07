import SwiftUI

/// A page of the main window.
enum Route: String, CaseIterable, Identifiable, Hashable {
    case home, history, dictionary, snippets, styles, cleanup, models, general
    /// Opened from General; not in the sidebar.
    case acknowledgements

    var id: String { rawValue }

    /// Sidebar group. `.main` has no label.
    enum Group: CaseIterable {
        case main, personalize, setup

        var title: String? {
            switch self {
            case .main: return nil
            case .personalize: return "Personalize"
            case .setup: return "Setup"
            }
        }

        var routes: [Route] { Route.allCases.filter { $0.group == self } }
    }

    var title: String {
        switch self {
        case .home: return "Home"
        case .history: return "History"
        case .dictionary: return "Dictionary"
        case .snippets: return "Snippets"
        case .styles: return "Styles"
        case .cleanup: return "Cleanup"
        case .models: return "Models"
        case .general: return "General"
        case .acknowledgements: return "Acknowledgements"
        }
    }

    /// SF Symbol for the sidebar.
    var symbol: String {
        switch self {
        case .home: return "house"
        case .history: return "clock.arrow.circlepath"
        case .dictionary: return "character.book.closed"
        case .snippets: return "text.badge.plus"
        case .styles: return "quote.bubble"
        case .cleanup: return "wand.and.stars"
        case .models: return "cpu"
        case .general: return "gearshape"
        case .acknowledgements: return "heart"
        }
    }

    /// Sidebar group; nil for a page that isn't in the sidebar.
    var group: Group? {
        switch self {
        case .home, .history: return .main
        case .dictionary, .snippets, .styles: return .personalize
        case .cleanup, .models, .general: return .setup
        case .acknowledgements: return nil
        }
    }

    /// The sidebar row that shows as selected on this page.
    var sidebarRoute: Route {
        switch self {
        case .acknowledgements: return .general
        default: return self
        }
    }
}

/// Which page the main window shows. Pages navigate by setting `route`:
///
///     @EnvironmentObject private var router: Router
///     Button("See all") { router.route = .history }.buttonStyle(.harkLink)
///
/// From outside the window (menu popover, AppDelegate) use
/// `MainWindowController.shared.show(.models)`, which also brings the window up.
@MainActor
final class Router: ObservableObject {
    @Published var route: Route

    init(route: Route = .home) {
        self.route = route
    }
}
