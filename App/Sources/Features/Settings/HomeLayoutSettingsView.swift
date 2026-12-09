import SwiftUI

/// Choose which rows appear on the home screen and in what order.
struct HomeLayoutSettingsView: View {
    @Environment(LibraryModel.self) private var library

    private var available: [HomeSection] { library.availableHomeSections }
    private var ordered: [HomeSection] { library.appearance.orderedSections(available: available) }

    var body: some View {
        List {
            Section {
                ForEach(ordered) { section in
                    rowView(section)
                }
                #if os(iOS)
                .onMove { source, destination in
                    library.appearance.move(in: available, fromOffsets: source, toOffset: destination)
                }
                #endif
            } footer: {
                #if os(tvOS)
                Text("Press and hold a row to move it up or down.")
                #else
                Text("Tap Edit, then drag rows to reorder them.")
                #endif
            }

            Section {
                Button("Reset to Default", role: .destructive) {
                    library.appearance.resetHome()
                }
            }
        }
        .navigationTitle("Home Screen")
        #if os(iOS)
        .toolbar { EditButton() }
        #endif
        .task { if library.libraries.isEmpty { try? await library.loadLibraries() } }
    }

    @ViewBuilder
    private func rowView(_ section: HomeSection) -> some View {
        let toggle = Toggle(title(for: section), isOn: Binding(
            get: { library.appearance.isVisible(section) },
            set: { library.appearance.setVisible($0, for: section) }
        ))
        #if os(tvOS)
        toggle.contextMenu {
            Button("Move Up", systemImage: "arrow.up") {
                library.appearance.move(section, by: -1, in: available)
            }
            Button("Move Down", systemImage: "arrow.down") {
                library.appearance.move(section, by: 1, in: available)
            }
        }
        #else
        toggle
        #endif
    }

    private func title(for section: HomeSection) -> String {
        switch section {
        case .randomPicks: "Random Picks"
        case .libraries: "Libraries"
        case .continueWatching: "Continue Watching"
        case .nextUp: "Next Up"
        case .favourites: "Favourites"
        case let .recentlyAdded(libraryID): "Recently Added in \(library.libraryName(id: libraryID))"
        case let .notInLibrary(service): "On \(service.name), Not in Your Library"
        }
    }
}
