import Foundation
import JellyfinAPI
import Observation

/// Shared library state for the signed-in user: their libraries, what's hidden, and the collection filter.
@MainActor
@Observable
final class LibraryModel {
    let session: UserSession
    let service: LibraryService
    let settings: LibrarySettings
    let playback: PlaybackPreferences
    let appearance: AppearanceSettings
    let streaming = StreamingModel()

    private(set) var libraries: [BaseItemDto] = []
    private var excludedItemIDsCache: (libraries: Set<String>, ids: Set<String>)?
    /// Films and shows in the library by TMDB ID, so streaming titles can say "In your library".
    private var tmdbIndex: [TMDBTitle.Kind: [Int: BaseItemDto]] = [:]

    init(session: UserSession) {
        self.session = session
        service = LibraryService(session: session)
        settings = LibrarySettings(accountID: session.account.id)
        appearance = AppearanceSettings(accountID: session.account.id)
        playback = PlaybackPreferences(accountID: session.account.id, configuration: session.user.configuration)
    }

    var client: JellyfinClient { session.client }

    func loadLibraries() async throws {
        libraries = try await service.libraries()
    }

    /// Libraries shown in the app (not hidden on this device).
    var visibleLibraries: [BaseItemDto] {
        libraries.filter { library in
            guard let id = library.id else { return false }
            return !settings.hiddenLibraryIDs.contains(id)
        }
    }

    /// Libraries for the home screen: visible, and not excluded from "My Media" in Jellyfin.
    var homeLibraries: [BaseItemDto] {
        let excluded = Set(session.user.configuration?.myMediaExcludes ?? [])
        return visibleLibraries.filter { !excluded.contains($0.id ?? "") }
    }

    /// Libraries that get a Recently Added row, respecting Jellyfin's "Latest" exclusions.
    var recentlyAddedLibraries: [BaseItemDto] {
        let excluded = Set(session.user.configuration?.latestItemsExcludes ?? [])
        return homeLibraries.filter { library in
            !excluded.contains(library.id ?? "") && library.collectionType != .boxsets && library.collectionType != .playlists
        }
    }

    /// Every row the home screen could show, before the user's order and visibility are applied.
    var availableHomeSections: [HomeSection] {
        HomeSection.fixed
            + recentlyAddedLibraries.compactMap { library in library.id.map { HomeSection.recentlyAdded(libraryID: $0) } }
            // Streaming rows only exist once a TMDB key is set up, one per service shown.
            + streaming.services.map { HomeSection.notInLibrary($0) }
    }

    func libraryName(id: String) -> String {
        libraries.first { $0.id == id }?.name ?? "Library"
    }

    /// Libraries whose items must never appear inside a collection:
    /// hidden on this device, or excluded from My Media in Jellyfin.
    var collectionExcludedLibraryIDs: Set<String> {
        settings.hiddenLibraryIDs.union(session.user.configuration?.myMediaExcludes ?? [])
    }

    /// A collection's items with excluded libraries (and, if set, 3D versions) taken out.
    /// This is the fix for 3D films showing up in collections.
    func filteredCollectionItems(_ collection: BaseItemDto) async throws -> [BaseItemDto] {
        let items = try await service.collectionItems(collection)
        return Self.removingDuplicates(try await removingHidden(items))
    }

    /// The same film twice (say a 2D and a 3D copy in different libraries) keeps only the first.
    static func removingDuplicates(_ items: [BaseItemDto]) -> [BaseItemDto] {
        var seen = Set<String>()
        return items.filter { item in
            let key: String
            if let tmdb = item.providerID("Tmdb") ?? item.providerID("Imdb") {
                key = "\(item.type?.rawValue ?? "")|\(tmdb)"
            } else if let name = item.name, let year = item.productionYear {
                key = "\(item.type?.rawValue ?? "")|\(name.lowercased())|\(year)"
            } else {
                return true
            }
            return seen.insert(key).inserted
        }
    }

    /// Drops items from excluded libraries, and 3D versions when that setting is on.
    func removingHidden(_ items: [BaseItemDto]) async throws -> [BaseItemDto] {
        let excludedIDs = try await excludedItemIDs()
        return items.filter { item in
            if let id = item.id, excludedIDs.contains(id) { return false }
            if let seriesID = item.seriesID, excludedIDs.contains(seriesID) { return false }
            if settings.hide3DInCollections, item.is3D { return false }
            return true
        }
    }

    private func excludedItemIDs() async throws -> Set<String> {
        let libraries = collectionExcludedLibraryIDs
        if libraries.isEmpty { return [] }
        if let cache = excludedItemIDsCache, cache.libraries == libraries { return cache.ids }
        let ids = try await service.itemIDs(inLibraries: libraries)
        excludedItemIDsCache = (libraries, ids)
        return ids
    }

    // MARK: Matching streaming titles

    /// The Jellyfin film or show for a TMDB title, once that kind has been indexed.
    func libraryItem(matching title: TMDBTitle) -> BaseItemDto? {
        tmdbIndex[title.kind]?[title.tmdbID]
    }

    func isInLibrary(_ title: TMDBTitle) -> Bool { libraryItem(matching: title) != nil }

    /// In Jellyfin, or bought on Apple. "Not in your library" rows leave out both.
    func isOwned(_ title: TMDBTitle) -> Bool { isInLibrary(title) || streaming.apple.isOwned(title) }

    /// Builds the TMDB index for films or shows, once per session. Hidden libraries are left out.
    func loadTMDBIndex(_ kind: TMDBTitle.Kind) async {
        guard tmdbIndex[kind] == nil else { return }
        let types: [BaseItemKind] = kind == .movie ? [.movie] : [.series]
        guard let items = try? await service.providerIndex(of: types) else { return }
        let visible = (try? await removingHidden(items)) ?? items
        var index: [Int: BaseItemDto] = [:]
        for item in visible {
            if let id = item.tmdbID, index[id] == nil { index[id] = item }
        }
        tmdbIndex[kind] = index
    }
}
