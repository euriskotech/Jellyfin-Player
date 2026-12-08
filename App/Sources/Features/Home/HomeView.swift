import JellyfinAPI
import SwiftUI

struct HomeView: View {
    @Environment(LibraryModel.self) private var library

    @State private var continueWatching: [BaseItemDto] = []
    @State private var nextUp: [BaseItemDto] = []
    @State private var favourites: [BaseItemDto] = []
    @State private var recentlyAdded: [String: [BaseItemDto]] = [:]
    @State private var hasLoaded = false
    @State private var isLoading = false
    @State private var error: String?

    private var sections: [HomeSection] {
        library.appearance.visibleSections(available: library.availableHomeSections)
    }

    var body: some View {
        LoadState(isLoading: isLoading || !hasLoaded, error: error, isEmpty: !hasLoaded, retry: load) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(sections) { section in
                        row(for: section)
                    }
                }
                .padding(.vertical)
            }
            .refreshable { await load() }
        }
        .navigationTitle("Home")
        .task { if !hasLoaded { await load() } }
    }

    @ViewBuilder
    private func row(for section: HomeSection) -> some View {
        switch section {
        case .libraries:
            LibrariesRow(libraries: library.homeLibraries)
        case .continueWatching:
            ItemRow(title: "Continue Watching", items: continueWatching, style: .landscape)
        case .nextUp:
            ItemRow(title: "Next Up", items: nextUp, style: .landscape)
        case .favourites:
            ItemRow(title: "Favourites", items: favourites)
        case let .recentlyAdded(libraryID):
            ItemRow(title: "Recently Added in \(library.libraryName(id: libraryID))", items: recentlyAdded[libraryID] ?? [])
        }
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        do {
            try await library.loadLibraries()
        } catch {
            self.error = "Couldn't load your libraries. \(error.localizedDescription)"
            return
        }

        let service = library.service
        async let resume = try? service.continueWatching()
        async let upNext = try? service.nextUp()
        async let favs = try? service.favourites()
        continueWatching = await resume ?? []
        nextUp = await upNext ?? []
        favourites = await favs ?? []

        var latest: [String: [BaseItemDto]] = [:]
        for lib in library.recentlyAddedLibraries {
            guard let id = lib.id else { continue }
            latest[id] = (try? await service.recentlyAdded(in: lib)) ?? []
        }
        recentlyAdded = latest
        hasLoaded = true
    }
}

/// Tiles for each library on the home screen.
private struct LibrariesRow: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.cardScale) private var scale
    let libraries: [BaseItemDto]

    var body: some View {
        if !libraries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Libraries")
                    .font(.title3.bold())
                    .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: CardMetrics.rowSpacing) {
                        ForEach(libraries) { item in
                            let width = CardMetrics.landscapeWidth * scale
                            NavigationLink(value: item) {
                                RemoteImage(url: library.client.imageURL(
                                    itemID: item.id,
                                    type: .primary,
                                    tag: item.imageTags?[ImageType.primary.rawValue],
                                    maxWidth: 700
                                ))
                                .frame(width: width, height: width * 9 / 16)
                                .overlay {
                                    if item.imageTags?[ImageType.primary.rawValue] == nil {
                                        Text(item.name ?? "Library").font(.headline)
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .accessibilityLabel(item.name ?? "Library")
                            }
                            .cardButtonStyle()
                        }
                    }
                    .padding(.horizontal)
                    #if os(tvOS)
                    .padding(.vertical, 30)
                    #endif
                }
                #if os(tvOS)
                .scrollClipDisabled()
                #endif
            }
        }
    }
}
