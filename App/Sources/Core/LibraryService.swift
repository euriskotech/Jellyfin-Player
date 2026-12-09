import Foundation
import JellyfinAPI

/// All the library queries the app makes, for one signed-in user.
struct LibraryService {
    let client: JellyfinClient
    let userID: String

    init(session: UserSession) {
        client = session.client
        userID = session.account.userID
    }

    /// Fields the browsing screens need beyond the defaults.
    /// Path is included so 3D files can be spotted by name when Jellyfin hasn't tagged them.
    static let listFields: [ItemFields] = [.primaryImageAspectRatio, .overview, .genres, .childCount, .path]

    // MARK: Home

    func libraries() async throws -> [BaseItemDto] {
        let result = try await client.send(Paths.getUserViews(parameters: .init(userID: userID))).value
        return result.items ?? []
    }

    func continueWatching(limit: Int = 20) async throws -> [BaseItemDto] {
        let parameters = Paths.GetResumeItemsParameters(
            userID: userID,
            limit: limit,
            fields: Self.listFields,
            mediaTypes: [.video],
            enableUserData: true,
            enableImageTypes: [.primary, .backdrop, .thumb]
        )
        return try await client.send(Paths.getResumeItems(parameters: parameters)).value.items ?? []
    }

    func nextUp(limit: Int = 20) async throws -> [BaseItemDto] {
        let parameters = Paths.GetNextUpParameters(
            userID: userID,
            limit: limit,
            fields: Self.listFields,
            enableImageTypes: [.primary, .backdrop, .thumb],
            enableUserData: true,
            enableResumable: false
        )
        return try await client.send(Paths.getNextUp(parameters: parameters)).value.items ?? []
    }

    func recentlyAdded(in library: BaseItemDto, limit: Int = 20) async throws -> [BaseItemDto] {
        let parameters = Paths.GetLatestMediaParameters(
            userID: userID,
            parentID: library.id,
            fields: Self.listFields,
            enableUserData: true,
            limit: limit,
            isGroupItems: true
        )
        return try await client.send(Paths.getLatestMedia(parameters: parameters)).value
    }

    func favourites(limit: Int = 30) async throws -> [BaseItemDto] {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.isRecursive = true
        parameters.isFavorite = true
        parameters.includeItemTypes = [.movie, .series, .episode, .boxSet]
        parameters.sortBy = [.sortName]
        parameters.limit = limit
        parameters.fields = Self.listFields
        parameters.enableUserData = true
        return try await client.send(Paths.getItems(parameters: parameters)).value.items ?? []
    }

    /// A random handful of films and shows from one library, with artwork for the Random Picks carousel.
    /// Versions and provider IDs come too, so 3D copies can be spotted and Apple duplicates left out.
    func randomItems(in library: BaseItemDto, limit: Int = 24) async throws -> [BaseItemDto] {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.parentID = library.id
        parameters.isRecursive = true
        parameters.includeItemTypes = [.movie, .series]
        parameters.sortBy = [.random]
        parameters.limit = limit
        parameters.fields = Self.listFields + [.providerIDs, .mediaSources]
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = [.backdrop, .primary, .thumb, .logo]
        return try await client.send(Paths.getItems(parameters: parameters)).value.items ?? []
    }

    // MARK: Libraries

    enum Sort: String, CaseIterable, Identifiable {
        case name, dateAdded, year, rating

        var id: Self { self }

        var title: String {
            switch self {
            case .name: "Name"
            case .dateAdded: "Date Added"
            case .year: "Year"
            case .rating: "Rating"
            }
        }

        var sortBy: [ItemSortBy] {
            switch self {
            case .name: [.sortName]
            case .dateAdded: [.dateCreated, .sortName]
            case .year: [.productionYear, .sortName]
            case .rating: [.communityRating, .sortName]
            }
        }

        var order: [JellyfinAPI.SortOrder] {
            self == .name ? [.ascending] : [.descending, .ascending]
        }
    }

    /// Item types to list for a library, based on what kind of library it is.
    static func itemTypes(for library: BaseItemDto) -> [BaseItemKind]? {
        switch library.collectionType {
        case .movies: [.movie]
        case .tvshows: [.series]
        case .boxsets: [.boxSet]
        case .homevideos: [.video]
        default: nil
        }
    }

    /// Narrowing a library grid: by genre, release years and watched state.
    struct Filter: Equatable {
        var genre: String?
        var period: ReleasePeriod = .any
        var unwatchedOnly = false

        /// Jellyfin takes a list of years rather than a range.
        var years: [Int]? {
            let range = period.years()
            guard range.from != nil || range.to != nil else { return nil }
            let currentYear = Calendar.current.component(.year, from: Date())
            let from = range.from ?? 1900
            let to = range.to ?? currentYear
            return from <= to ? Array(from...to) : nil
        }
    }

    /// Genres used in a library, for its filter menu.
    func genres(in library: BaseItemDto) async throws -> [String] {
        let parameters = Paths.GetGenresParameters(
            parentID: library.id,
            includeItemTypes: Self.itemTypes(for: library),
            userID: userID,
            sortBy: [.sortName],
            enableImages: false
        )
        let result = try await client.send(Paths.getGenres(parameters: parameters)).value
        return (result.items ?? []).compactMap(\.name)
    }

    func items(
        in library: BaseItemDto,
        sort: Sort,
        filter: Filter = Filter(),
        startIndex: Int,
        limit: Int
    ) async throws -> (items: [BaseItemDto], total: Int) {
        var parameters = Paths.GetItemsParameters(userID: userID)
        if let genre = filter.genre { parameters.genres = [genre] }
        parameters.years = filter.years
        if filter.unwatchedOnly { parameters.filters = [.isUnplayed] }
        parameters.parentID = library.id
        parameters.isRecursive = true
        parameters.includeItemTypes = Self.itemTypes(for: library)
        parameters.sortBy = sort.sortBy
        parameters.sortOrder = sort.order
        parameters.startIndex = startIndex
        parameters.limit = limit
        parameters.fields = Self.listFields
        parameters.enableUserData = true
        parameters.enableTotalRecordCount = true
        let result = try await client.send(Paths.getItems(parameters: parameters)).value
        return (result.items ?? [], result.totalRecordCount ?? 0)
    }

    /// Everything inside a collection (box set), in release order.
    func collectionItems(_ collection: BaseItemDto) async throws -> [BaseItemDto] {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.parentID = collection.id
        parameters.sortBy = [.productionYear, .premiereDate, .sortName]
        parameters.sortOrder = [.ascending]
        // Versions and provider IDs let 3D copies and duplicates be found and left out.
        parameters.fields = Self.listFields + [.providerIDs, .mediaSources]
        parameters.enableUserData = true
        return try await client.send(Paths.getItems(parameters: parameters)).value.items ?? []
    }

    /// IDs of every film, show and episode in the given libraries, so they can be filtered out of collections.
    func itemIDs(inLibraries libraryIDs: Set<String>) async throws -> Set<String> {
        var ids = Set<String>()
        for libraryID in libraryIDs {
            var parameters = Paths.GetItemsParameters(userID: userID)
            parameters.parentID = libraryID
            parameters.isRecursive = true
            parameters.includeItemTypes = [.movie, .series, .video]
            parameters.enableUserData = false
            parameters.enableImages = false
            parameters.fields = []
            let items = try await client.send(Paths.getItems(parameters: parameters)).value.items ?? []
            ids.formUnion(items.compactMap(\.id))
        }
        return ids
    }

    /// Every film or show with just its provider IDs, to match against streaming catalogues.
    func providerIndex(of types: [BaseItemKind]) async throws -> [BaseItemDto] {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.isRecursive = true
        parameters.includeItemTypes = types
        parameters.fields = [.providerIDs, .path]
        parameters.enableUserData = false
        parameters.enableImages = false
        return try await client.send(Paths.getItems(parameters: parameters)).value.items ?? []
    }

    // MARK: Details

    func item(id: String) async throws -> BaseItemDto {
        try await client.send(Paths.getItem(itemID: id, userID: userID)).value
    }

    func seasons(of series: BaseItemDto) async throws -> [BaseItemDto] {
        guard let seriesID = series.id else { return [] }
        let parameters = Paths.GetSeasonsParameters(userID: userID, fields: Self.listFields, enableUserData: true)
        return try await client.send(Paths.getSeasons(seriesID: seriesID, parameters: parameters)).value.items ?? []
    }

    func episodes(of series: BaseItemDto, season: BaseItemDto) async throws -> [BaseItemDto] {
        guard let seriesID = series.id ?? season.seriesID else { return [] }
        let parameters = Paths.GetEpisodesParameters(
            userID: userID,
            // Streams give the show page its picture and sound tags (4K, Dolby Vision…).
            fields: Self.listFields + [.mediaStreams],
            seasonID: season.id,
            enableUserData: true
        )
        return try await client.send(Paths.getEpisodes(seriesID: seriesID, parameters: parameters)).value.items ?? []
    }

    /// Trailers and special features (behind the scenes, deleted scenes and so on) for a film or show.
    func extras(for item: BaseItemDto) async -> [BaseItemDto] {
        guard let id = item.id else { return [] }
        // Tagged as trailers so the Trailer button can find them among the extras.
        let trailers = ((try? await client.send(Paths.getLocalTrailers(itemID: id, userID: userID)).value) ?? []).map { trailer in
            var trailer = trailer
            if trailer.extraType == nil { trailer.extraType = .trailer }
            return trailer
        }
        let specials = (try? await client.send(Paths.getSpecialFeatures(itemID: id, userID: userID)).value) ?? []
        return trailers + specials
    }

    /// Films and shows a person is in. Shows they only guest in come from their episodes.
    func filmography(personID: String) async throws -> (films: [BaseItemDto], shows: [BaseItemDto]) {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.personIDs = [personID]
        parameters.isRecursive = true
        parameters.includeItemTypes = [.movie, .series, .episode]
        parameters.sortBy = [.productionYear, .sortName]
        parameters.sortOrder = [.descending, .ascending]
        parameters.fields = Self.listFields
        parameters.enableUserData = true
        let items = try await client.send(Paths.getItems(parameters: parameters)).value.items ?? []

        let films = items.filter { $0.type == .movie }
        var shows = items.filter { $0.type == .series }
        var seen = Set(shows.compactMap(\.id))
        for episode in items where episode.type == .episode {
            guard let seriesID = episode.seriesID, !seen.contains(seriesID) else { continue }
            seen.insert(seriesID)
            var show = BaseItemDto()
            show.id = seriesID
            show.name = episode.seriesName
            show.type = .series
            show.seriesID = seriesID
            show.seriesPrimaryImageTag = episode.seriesPrimaryImageTag
            shows.append(show)
        }
        return (films, shows)
    }

    // MARK: Search

    /// The Jellyfin person with exactly this name, for cast lists that come from TMDB.
    func person(named name: String) async throws -> BaseItemDto? {
        var parameters = Paths.GetPersonsParameters()
        parameters.searchTerm = name
        parameters.limit = 10
        parameters.userID = userID
        let people = try await client.send(Paths.getPersons(parameters: parameters)).value.items ?? []
        return people.first { $0.name?.caseInsensitiveCompare(name) == .orderedSame }
    }

    func search(_ term: String, limit: Int = 60) async throws -> [BaseItemDto] {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.searchTerm = term
        parameters.isRecursive = true
        parameters.includeItemTypes = [.movie, .series, .episode, .boxSet]
        parameters.limit = limit
        parameters.fields = Self.listFields
        parameters.enableUserData = true
        return try await client.send(Paths.getItems(parameters: parameters)).value.items ?? []
    }
}
