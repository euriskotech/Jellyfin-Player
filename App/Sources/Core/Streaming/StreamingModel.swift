import Foundation
import JellyfinAPI
import Observation

/// Looks up where films and shows are streaming, and browses a service's catalogue.
@MainActor
@Observable
final class StreamingModel {
    let settings = StreamingSettings()
    /// Films owned on Apple (iTunes / Apple TV app purchases), kept apart from Apple TV+.
    let apple = AppleLibrary()

    /// What's available for a title in the chosen country.
    struct Availability: Equatable {
        let services: [StreamingService]
        /// TMDB's where-to-watch page for the title.
        let link: URL?

        func includes(_ service: StreamingService) -> Bool { services.contains(service) }
    }

    @ObservationIgnored private var availabilityCache: [String: (value: Availability, fetched: Date)] = [:]
    @ObservationIgnored private var serviceIDCache: [String: String?] = [:]
    /// Provider logo paths by TMDB provider ID, for the current country.
    private(set) var logoPaths: [Int: String] = [:]
    @ObservationIgnored private var logosRegion: String?
    /// Where-to-watch data changes daily at most, so a few hours is plenty.
    private let cacheLifetime: TimeInterval = 6 * 60 * 60

    var isEnabled: Bool { settings.isEnabled && settings.effectiveKey != nil && !settings.services.isEmpty }

    /// Services to show, or none when streaming is off.
    var services: [StreamingService] { isEnabled ? settings.services : [] }

    var client: TMDBClient? {
        guard let key = settings.effectiveKey else { return nil }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        return TMDBClient(apiKey: key, language: "\(language)-\(settings.region)")
    }

    // MARK: Availability

    /// Availability for a Jellyfin film or show, using its TMDB ID (or IMDb ID as a fallback).
    func availability(for item: BaseItemDto) async -> (kind: TMDBTitle.Kind, tmdbID: Int, availability: Availability)? {
        guard isEnabled, let client, let kind = item.tmdbKind else { return nil }
        var tmdbID = item.tmdbID
        if tmdbID == nil, let imdb = item.providerID("Imdb"), let found = try? await client.find(imdbID: imdb), found.kind == kind {
            tmdbID = found.id
        }
        guard let tmdbID, let availability = await availability(kind: kind, tmdbID: tmdbID) else { return nil }
        return (kind, tmdbID, availability)
    }

    func availability(kind: TMDBTitle.Kind, tmdbID: Int) async -> Availability? {
        guard isEnabled, let client else { return nil }
        let key = "\(settings.region):\(kind.rawValue):\(tmdbID)"
        if let cached = availabilityCache[key], Date().timeIntervalSince(cached.fetched) < cacheLifetime {
            return cached.value
        }
        guard let regions = try? await client.providers(kind: kind, id: tmdbID) else { return nil }
        let region = regions[settings.region]
        let providerIDs = Set((region?.streaming ?? []).map(\.providerId))
        let availability = Availability(
            services: StreamingService.allCases.filter { !$0.providerIDs.isDisjoint(with: providerIDs) },
            link: region?.link.flatMap(URL.init(string:))
        )
        availabilityCache[key] = (availability, Date())
        return availability
    }

    /// These titles grouped by the shown services they're on, keeping their order. Checks a few at a time.
    func group(_ titles: [TMDBTitle]) async -> [StreamingService: [TMDBTitle]] {
        var servicesByTitle: [String: [StreamingService]] = [:]
        for chunk in stride(from: 0, to: titles.count, by: 8).map({ Array(titles[$0..<min($0 + 8, titles.count)]) }) {
            await withTaskGroup(of: (String, [StreamingService]).self) { group in
                for title in chunk {
                    group.addTask {
                        let result = await self.availability(kind: title.kind, tmdbID: title.tmdbID)
                        return (title.id, result?.services ?? [])
                    }
                }
                for await (id, services) in group {
                    servicesByTitle[id] = services
                }
            }
        }
        var grouped: [StreamingService: [TMDBTitle]] = [:]
        for title in titles {
            for service in servicesByTitle[title.id] ?? [] where settings.isShown(service) {
                grouped[service, default: []].append(title)
            }
        }
        return grouped
    }

    // MARK: Browsing

    func discover(
        _ service: StreamingService,
        kind: TMDBTitle.Kind,
        sort: StreamingSort,
        genreID: Int? = nil,
        period: ReleasePeriod = .any,
        page: Int
    ) async throws -> TMDBClient.Page {
        guard let client else { throw TMDBError.noKey }
        return try await client.discover(
            kind: kind,
            providers: service.discoverProviders,
            region: settings.region,
            sort: sort,
            genreID: genreID,
            period: period,
            page: page
        )
    }

    @ObservationIgnored private var genreCache: [TMDBTitle.Kind: [TMDBGenre]] = [:]

    /// Film or TV genres, fetched once.
    func genres(kind: TMDBTitle.Kind) async -> [TMDBGenre] {
        if let cached = genreCache[kind] { return cached }
        guard let client, let genres = try? await client.genres(kind: kind) else { return [] }
        genreCache[kind] = genres
        return genres
    }

    @ObservationIgnored private var detailsCache: [String: TMDBDetails] = [:]

    /// Running time, genres, logo and cast & crew for a title page. Needs only a TMDB key.
    func details(for title: TMDBTitle) async -> TMDBDetails? {
        let key = "\(settings.region):\(title.id)"
        if let cached = detailsCache[key] { return cached }
        guard let client, let details = try? await client.details(kind: title.kind, id: title.tmdbID, region: settings.region) else { return nil }
        detailsCache[key] = details
        return details
    }

    @ObservationIgnored private var trailerCache: [String: String?] = [:]

    /// The YouTube ID of a title's trailer on TMDB. Needs only a TMDB key.
    func trailerYouTubeID(kind: TMDBTitle.Kind, tmdbID: Int) async -> String? {
        let key = "\(kind.rawValue):\(tmdbID)"
        if let cached = trailerCache[key] { return cached }
        guard let client, let id = try? await client.trailerYouTubeID(kind: kind, id: tmdbID) else { return nil }
        trailerCache[key] = id
        return id
    }

    /// The TMDB ID for a Jellyfin film or show, looked up by IMDb ID when Jellyfin has no TMDB ID.
    func tmdbID(for item: BaseItemDto) async -> Int? {
        if let id = item.tmdbID { return id }
        guard let client, let kind = item.tmdbKind, let imdb = item.providerID("Imdb"),
              let found = try? await client.find(imdbID: imdb), found.kind == kind
        else { return nil }
        return found.id
    }

    /// Films and shows a person is known for, grouped by the services they're on.
    func titles(forPersonTMDBID personID: Int, limit: Int = 40) async -> [StreamingService: [TMDBTitle]] {
        guard isEnabled, let client, let credits = try? await client.credits(personID: personID) else { return [:] }
        return await group(Array(credits.prefix(limit)))
    }

    /// Searches TMDB and groups the top films and shows by the services they're on.
    func search(_ term: String, limit: Int = 20) async -> [StreamingService: [TMDBTitle]] {
        guard isEnabled, let client, let results = try? await client.searchMulti(term) else { return [:] }
        return await group(Array(results.prefix(limit)))
    }

    /// Matches any not-yet-matched owned Apple films on TMDB. Needs a TMDB key.
    func matchAppleLibrary() async {
        guard let client else { return }
        await apple.matchAll(using: client)
    }

    // MARK: Logos and links

    /// The service's logo from TMDB, once loaded.
    func logoURL(for service: StreamingService) -> URL? {
        let path = logoPaths[service.primaryProviderID]
            ?? service.providerIDs.lazy.compactMap { self.logoPaths[$0] }.first
        return path.flatMap { URL(string: "https://image.tmdb.org/t/p/w154\($0)") }
    }

    /// Fetches provider logos once per country.
    func loadLogos() async {
        guard isEnabled, let client, logosRegion != settings.region else { return }
        let region = settings.region
        logosRegion = region
        if let logos = try? await client.providerLogos(region: region) {
            logoPaths = logos
        } else {
            logosRegion = nil
        }
    }

    /// The service's own ID for a title, for opening its app right at it.
    func serviceID(_ service: StreamingService, kind: TMDBTitle.Kind, tmdbID: Int) async -> String? {
        let key = "\(service.rawValue):\(kind.rawValue):\(tmdbID)"
        if let cached = serviceIDCache[key] { return cached }
        let id = await ServiceLinks.serviceID(service, kind: kind, tmdbID: tmdbID)
        serviceIDCache[key] = id
        return id
    }
}

extension BaseItemDto {
    /// Case-insensitive provider ID lookup ("Tmdb", "Imdb", ...).
    func providerID(_ name: String) -> String? {
        guard let ids = providerIDs else { return nil }
        if let value = ids[name], !value.isEmpty { return value }
        return ids.first { $0.key.caseInsensitiveCompare(name) == .orderedSame && !$0.value.isEmpty }?.value
    }

    var tmdbID: Int? { providerID("Tmdb").flatMap(Int.init) }

    var tmdbKind: TMDBTitle.Kind? {
        switch type {
        case .movie: .movie
        case .series: .tv
        default: nil
        }
    }
}
