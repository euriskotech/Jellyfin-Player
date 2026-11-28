import SwiftUI

/// Signed-in shell: Home, Search and Settings tabs, styled with the user's appearance settings.
struct MainView: View {
    @State private var library: LibraryModel

    init(userSession: UserSession) {
        _library = State(initialValue: LibraryModel(session: userSession))
    }

    var body: some View {
        TabView {
            NavigationStack {
                HomeView().itemNavigation()
            }
            .tabItem { Label("Home", systemImage: "house") }

            NavigationStack {
                SearchView().itemNavigation()
            }
            .tabItem { Label("Search", systemImage: "magnifyingglass") }

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .environment(library)
        .environment(\.cardScale, library.appearance.cardSize.scale)
        .tint(library.appearance.accent.color)
        .preferredColorScheme(library.appearance.theme.colorScheme)
    }
}
