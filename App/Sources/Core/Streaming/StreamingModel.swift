import Foundation
import JellyfinAPI
import Observation

/// Looks up where films and shows are streaming, and browses a service's catalogue.
@MainActor
@Observable
final class StreamingModel {
    let settings = StreamingSettings()

    /// What's available for a title in the chosen country.
    struct Availability: Equatable {
        let services: [StreamingService]
        /// TMDB's where-to-watch page for the title.
        let link: URL?

        func includes(_ service: StreamingService) -> Bool { services.contains(service) }
    }

    @ObservationIgnored private var availabilityCache: [String: (value: Availability, fetched: Date)] = [:]
    @ObservationIgnored private var netflixIDCache: [String: String?] = [:]
    /// Where-to-watch data changes daily at most, so a few hours is plenty.
    private let cacheLifetime: TimeInterval = 6 * 60 * 60

    var isEnabled: Bool { settings.isEnabled && settings.effectiveKey != nil }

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

    /// Of these titles, the ones on the given service, keeping their order. Checks a few at a time.
    func filter(_ titles: [TMDBTitle], on service: StreamingService) async -> [TMDBTitle] {
        var available = Set<String>()
        for chunk in stride(from: 0, to: titles.count, by: 8).map({ Array(titles[$0..<min($0 + 8, titles.count)]) }) {
            await withTaskGroup(of: (String, Bool).self) { group in
                for title in chunk {
                    group.addTask {
                        let result = await self.availability(kind: title.kind, tmdbID: title.tmdbID)
                        return (title.id, result?.includes(service) == true)
                    }
                }
                for await (id, isAvailable) in group where isAvailable {
                    available.insert(id)
                }
            }
        }
        return titles.filter { available.contains($0.id) }
    }

    // MARK: Browsing

    func discover(_ service: StreamingService, kind: TMDBTitle.Kind, sort: StreamingSort, page: Int) async throws -> TMDBClient.Page {
        guard let client else { throw TMDBError.noKey }
        return try await client.discover(
            kind: kind,
            providerID: service.discoverProviderID,
            region: settings.region,
            sort: sort,
            page: page
        )
    }

    /// Films and shows a person is known for that are on the service.
    func titles(forPersonTMDBID personID: Int, on service: StreamingService, limit: Int = 40) async -> [TMDBTitle] {
        guard isEnabled, let client, let credits = try? await client.credits(personID: personID) else { return [] }
        return await filter(Array(credits.prefix(limit)), on: service)
    }

    // MARK: Netflix

    func netflixID(kind: TMDBTitle.Kind, tmdbID: Int) async -> String? {
        let key = "\(kind.rawValue):\(tmdbID)"
        if let cached = netflixIDCache[key] { return cached }
        let id = await NetflixLinks.netflixID(kind: kind, tmdbID: tmdbID)
        netflixIDCache[key] = id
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
