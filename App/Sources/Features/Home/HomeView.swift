import JellyfinAPI
import SwiftUI

struct HomeView: View {
    @Environment(LibraryModel.self) private var library

    @State private var continueWatching: [BaseItemDto] = []
    @State private var nextUp: [BaseItemDto] = []
    @State private var favourites: [BaseItemDto] = []
    @State private var recentlyAdded: [String: [BaseItemDto]] = [:]
    @State private var streamingPicks: [StreamingService: [TMDBTitle]] = [:]
    @State private var randomPicks: [RandomPick] = []
    @State private var isLoadingRandomPicks = false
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
        case .randomPicks:
            RandomPicksCarousel(picks: randomPicks, isLoading: isLoadingRandomPicks) {
                Task { await loadRandomPicks() }
            }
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
        case let .notInLibrary(service):
            // Filtered as drawn, so titles drop out as Apple purchases finish matching.
            StreamingTitleRow(service: service, title: "Not in Your Library",
                              titles: Array((streamingPicks[service] ?? []).filter { !library.isOwned($0) }.prefix(24)))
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

        if sections.contains(.randomPicks) {
            await loadRandomPicks()
        }

        let streamingServices = sections.compactMap { section -> StreamingService? in
            if case let .notInLibrary(service) = section { return service }
            return nil
        }
        if !streamingServices.isEmpty {
            await library.streaming.loadLogos()
            Task { await library.streaming.matchAppleLibrary() }
            await library.loadTMDBIndex(.movie)
            await library.loadTMDBIndex(.tv)
            var picks: [StreamingService: [TMDBTitle]] = [:]
            for service in streamingServices {
                picks[service] = await loadPicks(for: service)
            }
            streamingPicks = picks
        }
    }

    /// A fresh shuffle for the Random Picks carousel. Pull to refresh or the shuffle button deals again.
    private func loadRandomPicks() async {
        guard !isLoadingRandomPicks else { return }
        isLoadingRandomPicks = true
        defer { isLoadingRandomPicks = false }
        randomPicks = await library.randomPicks()
    }

    /// Popular films and shows on a service that aren't in the library, alternating.
    private func loadPicks(for service: StreamingService) async -> [TMDBTitle] {
        let streaming = library.streaming
        let movies = (try? await streaming.discover(service, kind: .movie, sort: .popular, page: 1).titles) ?? []
        let shows = (try? await streaming.discover(service, kind: .tv, sort: .popular, page: 1).titles) ?? []
        var mixed: [TMDBTitle] = []
        for index in 0..<max(movies.count, shows.count) {
            if index < movies.count { mixed.append(movies[index]) }
            if index < shows.count { mixed.append(shows[index]) }
        }
        return mixed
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
