import Foundation

/// A film or show as TMDB describes it, used for titles that may not be in the Jellyfin library.
struct TMDBTitle: Identifiable, Hashable, Codable {
    enum Kind: String, Hashable, Codable {
        case movie, tv
    }

    let kind: Kind
    let tmdbID: Int
    let title: String
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    /// "yyyy-mm-dd" release or first air date.
    let date: String?
    let rating: Double?
    let popularity: Double?

    var id: String { "\(kind.rawValue):\(tmdbID)" }

    var year: String? {
        guard let date, date.count >= 4 else { return nil }
        return String(date.prefix(4))
    }

    func posterURL(width: Int = 342) -> URL? {
        posterPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w\(width)\($0)") }
    }

    var backdropURL: URL? {
        backdropPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280\($0)") }
    }
}

/// Streaming services the app knows how to spot in TMDB's where-to-watch data.
enum StreamingService: String, CaseIterable, Identifiable {
    case netflix, primeVideo, disneyPlus, appleTV, hboMax, paramountPlus

    var id: Self { self }

    var name: String {
        switch self {
        case .netflix: "Netflix"
        case .primeVideo: "Prime Video"
        case .disneyPlus: "Disney+"
        case .appleTV: "Apple TV+"
        case .hboMax: "HBO Max"
        case .paramountPlus: "Paramount+"
        }
    }

    /// TMDB (JustWatch) provider IDs that count as this service: its main plan and any plan with ads.
    /// Older IDs are kept so titles still match while TMDB moves them over.
    var providerIDs: Set<Int> {
        switch self {
        case .netflix: [8, 1796, 175]
        case .primeVideo: [9, 119, 2100]
        case .disneyPlus: [337]
        case .appleTV: [350]
        case .hboMax: [1899, 384]
        case .paramountPlus: [2303, 2616, 531]
        }
    }

    /// The provider whose logo stands for the service.
    var primaryProviderID: Int {
        switch self {
        case .netflix: 8
        case .primeVideo: 9
        case .disneyPlus: 337
        case .appleTV: 350
        case .hboMax: 1899
        case .paramountPlus: 2303
        }
    }

    /// Providers to browse the catalogue with, OR-ed together.
    var discoverProviders: String {
        switch self {
        case .netflix: "8|1796"
        case .primeVideo: "9|119|2100"
        case .disneyPlus: "337"
        case .appleTV: "350"
        case .hboMax: "1899|384"
        case .paramountPlus: "2303|2616|531"
        }
    }
}

enum StreamingSort: String, CaseIterable, Identifiable {
    case popular, newest, topRated

    var id: Self { self }

    var title: String {
        switch self {
        case .popular: "Popular"
        case .newest: "Newest"
        case .topRated: "Top Rated"
        }
    }

    func sortBy(for kind: TMDBTitle.Kind) -> String {
        switch self {
        case .popular: "popularity.desc"
        case .newest: kind == .movie ? "primary_release_date.desc" : "first_air_date.desc"
        case .topRated: "vote_average.desc"
        }
    }
}

/// When a film came out (or a show first aired), for filtering a catalogue.
enum ReleasePeriod: String, CaseIterable, Identifiable {
    case any, thisYear, lastTwoYears, lastFiveYears, twenty10s, twenty00s, nineties, older

    var id: Self { self }

    var title: String {
        switch self {
        case .any: "Any Year"
        case .thisYear: "This Year"
        case .lastTwoYears: "Last 2 Years"
        case .lastFiveYears: "Last 5 Years"
        case .twenty10s: "2010s"
        case .twenty00s: "2000s"
        case .nineties: "1990s"
        case .older: "Before 1990"
        }
    }

    /// First and last year, either open-ended.
    func years(now: Date = Date()) -> (from: Int?, to: Int?) {
        let year = Calendar.current.component(.year, from: now)
        switch self {
        case .any: return (nil, nil)
        case .thisYear: return (year, nil)
        case .lastTwoYears: return (year - 1, nil)
        case .lastFiveYears: return (year - 4, nil)
        case .twenty10s: return (2010, 2019)
        case .twenty00s: return (2000, 2009)
        case .nineties: return (1990, 1999)
        case .older: return (nil, 1989)
        }
    }
}

/// The extra things a title page shows that TMDB's list results don't include.
struct TMDBDetails: Sendable {
    struct Person: Identifiable, Sendable {
        let tmdbID: Int
        let name: String
        /// The character for actors, otherwise the job.
        var role: String?
        let profilePath: String?

        var id: String { "\(tmdbID)|\(role ?? "")" }

        var photoURL: URL? {
            profilePath.flatMap { URL(string: "https://image.tmdb.org/t/p/w185\($0)") }
        }
    }

    let runtimeMinutes: Int?
    let genres: [String]
    let tagline: String?
    let overview: String?
    /// "15", "PG-13" and so on, for the chosen country (or the US when it has none).
    let certificate: String?
    let logoPath: String?
    let backdropPath: String?
    let cast: [Person]
    let crew: [Person]

    var logoURL: URL? {
        logoPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w500\($0)") }
    }

    var backdropURL: URL? {
        backdropPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280\($0)") }
    }
}

struct TMDBGenre: Identifiable, Hashable, Decodable {
    let id: Int
    let name: String
}

enum TMDBError: LocalizedError {
    case noKey
    case badKey
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .noKey: "Add a TMDB API key in Settings > Streaming."
        case .badKey: "TMDB didn't accept the API key. Check it in Settings > Streaming."
        case let .server(code): "TMDB returned an error (\(code))."
        }
    }
}

/// The few TMDB endpoints the app uses. Where-to-watch data comes from JustWatch via TMDB.
struct TMDBClient: Sendable {
    let apiKey: String
    /// e.g. "en-GB", for titles and overviews.
    let language: String

    private static let base = "https://api.themoviedb.org/3"

    // MARK: Where to watch

    struct RegionProviders: Decodable, Sendable {
        let link: String?
        let flatrate: [Provider]?
        let ads: [Provider]?
        let free: [Provider]?

        /// Services included with a subscription (or free with ads), not rent or buy.
        var streaming: [Provider] { (flatrate ?? []) + (ads ?? []) + (free ?? []) }
    }

    struct Provider: Decodable, Sendable {
        let providerId: Int
        let providerName: String
    }

    private struct ProvidersResponse: Decodable {
        let results: [String: RegionProviders]
    }

    func providers(kind: TMDBTitle.Kind, id: Int) async throws -> [String: RegionProviders] {
        let response: ProvidersResponse = try await get("/\(kind.rawValue)/\(id)/watch/providers")
        return response.results
    }

    /// Logo paths for every provider in a country, keyed by provider ID.
    func providerLogos(region: String) async throws -> [Int: String] {
        struct Entry: Decodable {
            let providerId: Int
            let logoPath: String?
        }
        struct Response: Decodable { let results: [Entry] }
        var logos: [Int: String] = [:]
        for kind in [TMDBTitle.Kind.movie, .tv] {
            let response: Response = try await get("/watch/providers/\(kind.rawValue)", query: ["watch_region": region])
            for entry in response.results {
                if let path = entry.logoPath, logos[entry.providerId] == nil { logos[entry.providerId] = path }
            }
        }
        return logos
    }

    // MARK: Browsing a service

    struct Page: Sendable {
        let titles: [TMDBTitle]
        let page: Int
        let totalPages: Int
    }

    func discover(
        kind: TMDBTitle.Kind,
        providers: String,
        region: String,
        sort: StreamingSort,
        genreID: Int? = nil,
        period: ReleasePeriod = .any,
        page: Int
    ) async throws -> Page {
        var query = [
            "with_watch_providers": providers,
            "watch_region": region,
            "with_watch_monetization_types": "flatrate|ads|free",
            "sort_by": sort.sortBy(for: kind),
            "include_adult": "false",
            "page": String(page),
        ]
        let dateField = kind == .movie ? "primary_release_date" : "first_air_date"
        let today = Date().formatted(.iso8601.year().month().day())
        switch sort {
        case .topRated:
            query["vote_count.gte"] = kind == .movie ? "300" : "150"
        case .newest:
            // Leave out titles announced for the future that have no date yet.
            query["\(dateField).lte"] = today
        case .popular:
            break
        }
        if let genreID {
            query["with_genres"] = String(genreID)
        }
        let years = period.years()
        if let from = years.from {
            query["\(dateField).gte"] = "\(from)-01-01"
            // Recent periods stop at today, so unreleased titles don't crowd the top.
            if years.to == nil { query["\(dateField).lte"] = today }
        }
        if let to = years.to {
            query["\(dateField).lte"] = "\(to)-12-31"
        }
        let response: RawPage = try await get("/discover/\(kind.rawValue)", query: query)
        return Page(
            titles: response.results.compactMap { $0.title(kind: kind) },
            page: response.page,
            totalPages: min(response.totalPages, 500)
        )
    }

    /// Genres for films or shows, in the request language.
    func genres(kind: TMDBTitle.Kind) async throws -> [TMDBGenre] {
        struct Response: Decodable { let genres: [TMDBGenre] }
        let response: Response = try await get("/genre/\(kind.rawValue)/list")
        return response.genres.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Lookups

    /// Finds the TMDB film or show for an IMDb ID, for items Jellyfin has no TMDB ID for.
    func find(imdbID: String) async throws -> (kind: TMDBTitle.Kind, id: Int)? {
        struct FindResponse: Decodable {
            let movieResults: [RawTitle]
            let tvResults: [RawTitle]
        }
        let response: FindResponse = try await get("/find/\(imdbID)", query: ["external_source": "imdb_id"])
        if let movie = response.movieResults.first { return (.movie, movie.id) }
        if let show = response.tvResults.first { return (.tv, show.id) }
        return nil
    }

    /// A person's films and shows (acting, plus directing and creating), most popular first.
    /// Talk shows, news and reality appearances are left out.
    func credits(personID: Int) async throws -> [TMDBTitle] {
        struct Credit: Decodable {
            let id: Int
            let mediaType: String?
            let title: String?
            let name: String?
            let overview: String?
            let posterPath: String?
            let backdropPath: String?
            let releaseDate: String?
            let firstAirDate: String?
            let voteAverage: Double?
            let popularity: Double?
            let genreIds: [Int]?
            let character: String?
            let job: String?
        }
        struct CreditsResponse: Decodable {
            let cast: [Credit]
            let crew: [Credit]
        }
        let response: CreditsResponse = try await get("/person/\(personID)/combined_credits")
        let unscripted: Set<Int> = [10763, 10764, 10767] // news, reality, talk
        let crewJobs: Set<String> = ["Director", "Creator", "Executive Producer"]

        let credits = response.cast.filter { credit in
            let character = credit.character?.lowercased() ?? ""
            return !character.contains("self") && !character.contains("himself") && !character.contains("herself")
        } + response.crew.filter { crewJobs.contains($0.job ?? "") }

        var seen = Set<String>()
        var titles: [TMDBTitle] = []
        for credit in credits {
            guard let kind = credit.mediaType.flatMap(TMDBTitle.Kind.init(rawValue:)),
                  Set(credit.genreIds ?? []).isDisjoint(with: unscripted),
                  let name = credit.title ?? credit.name
            else { continue }
            let title = TMDBTitle(
                kind: kind,
                tmdbID: credit.id,
                title: name,
                overview: credit.overview,
                posterPath: credit.posterPath,
                backdropPath: credit.backdropPath,
                date: credit.releaseDate ?? credit.firstAirDate,
                rating: credit.voteAverage,
                popularity: credit.popularity
            )
            if seen.insert(title.id).inserted { titles.append(title) }
        }
        return titles.sorted { ($0.popularity ?? 0) > ($1.popularity ?? 0) }
    }

    /// Films matching a title, best match first.
    func searchMovies(_ query: String, year: Int? = nil) async throws -> [TMDBTitle] {
        var parameters = ["query": query, "include_adult": "false"]
        if let year { parameters["year"] = String(year) }
        let response: RawPage = try await get("/search/movie", query: parameters)
        return response.results.compactMap { $0.title(kind: .movie) }
    }

    /// Films and shows matching a search, best match first (people and others left out).
    func searchMulti(_ query: String) async throws -> [TMDBTitle] {
        struct Result: Decodable {
            let id: Int
            let mediaType: String?
            let title: String?
            let name: String?
            let overview: String?
            let posterPath: String?
            let backdropPath: String?
            let releaseDate: String?
            let firstAirDate: String?
            let voteAverage: Double?
            let popularity: Double?
        }
        struct Response: Decodable { let results: [Result] }
        let response: Response = try await get("/search/multi", query: ["query": query, "include_adult": "false"])
        return response.results.compactMap { result in
            guard let kind = result.mediaType.flatMap(TMDBTitle.Kind.init(rawValue:)),
                  let name = result.title ?? result.name
            else { return nil }
            return TMDBTitle(
                kind: kind,
                tmdbID: result.id,
                title: name,
                overview: result.overview,
                posterPath: result.posterPath,
                backdropPath: result.backdropPath,
                date: (result.releaseDate ?? result.firstAirDate).flatMap { $0.isEmpty ? nil : $0 },
                rating: result.voteAverage,
                popularity: result.popularity
            )
        }
    }

    /// A film's running time in minutes.
    func movieRuntime(id: Int) async throws -> Int? {
        struct Details: Decodable { let runtime: Int? }
        let details: Details = try await get("/movie/\(id)")
        return details.runtime
    }

    /// The rest of a title's page: running time, genres, certificate, logo artwork and cast & crew, in one request.
    func details(kind: TMDBTitle.Kind, id: Int, region: String) async throws -> TMDBDetails {
        struct Raw: Decodable {
            struct Credits: Decodable {
                let cast: [Person]?
                let crew: [Person]?
            }
            struct Person: Decodable {
                let id: Int
                let name: String
                let character: String?
                let job: String?
                let profilePath: String?
            }
            struct Images: Decodable {
                let logos: [Image]?
            }
            struct Image: Decodable {
                let filePath: String
                let iso6391: String?
                let voteAverage: Double?
            }
            struct ReleaseDates: Decodable {
                struct Country: Decodable {
                    let iso31661: String
                    let releaseDates: [Release]
                }
                struct Release: Decodable {
                    let certification: String?
                }
                let results: [Country]
            }
            struct ContentRatings: Decodable {
                struct Country: Decodable {
                    let iso31661: String
                    let rating: String?
                }
                let results: [Country]
            }

            let runtime: Int?
            let episodeRunTime: [Int]?
            let genres: [TMDBGenre]?
            let tagline: String?
            let overview: String?
            let backdropPath: String?
            let credits: Credits?
            let images: Images?
            let releaseDates: ReleaseDates?
            let contentRatings: ContentRatings?
        }

        let languageCode = String(language.prefix(2))
        let raw: Raw = try await get("/\(kind.rawValue)/\(id)", query: [
            "append_to_response": kind == .movie ? "credits,images,release_dates" : "credits,images,content_ratings",
            "include_image_language": "\(languageCode),en,null",
        ])

        let certificate: String? = {
            func pick(_ country: String) -> String? {
                if kind == .movie {
                    return raw.releaseDates?.results.first { $0.iso31661 == country }?
                        .releaseDates.compactMap(\.certification).first { !$0.isEmpty }
                }
                return raw.contentRatings?.results.first { $0.iso31661 == country }?.rating.flatMap { $0.isEmpty ? nil : $0 }
            }
            return pick(region) ?? pick("US")
        }()

        // Prefer a logo in the app's language, then English, then one without words; best rated first.
        let logos = (raw.images?.logos ?? []).sorted { ($0.voteAverage ?? 0) > ($1.voteAverage ?? 0) }
        let logo = logos.first { $0.iso6391 == languageCode } ?? logos.first { $0.iso6391 == "en" } ?? logos.first

        let cast = (raw.credits?.cast ?? []).prefix(30).map {
            TMDBDetails.Person(tmdbID: $0.id, name: $0.name, role: $0.character.flatMap { $0.isEmpty ? nil : $0 }, profilePath: $0.profilePath)
        }

        // Crew: director, writers, producers, composer, each person once with their jobs joined.
        let rank: [String: Int] = ["Director": 0, "Screenplay": 1, "Writer": 1, "Novel": 2, "Story": 2,
                                   "Creator": 0, "Producer": 3, "Executive Producer": 4, "Original Music Composer": 5,
                                   "Director of Photography": 6]
        var crew: [TMDBDetails.Person] = []
        let sortedCrew = (raw.credits?.crew ?? []).enumerated()
            .filter { rank[$0.element.job ?? ""] != nil }
            .sorted { (rank[$0.element.job ?? ""]!, $0.offset) < (rank[$1.element.job ?? ""]!, $1.offset) }
            .map(\.element)
        for member in sortedCrew {
            let job = member.job ?? ""
            if let index = crew.firstIndex(where: { $0.tmdbID == member.id }) {
                if !(crew[index].role ?? "").contains(job) {
                    crew[index].role = [crew[index].role, job].compactMap { $0 }.joined(separator: ", ")
                }
            } else {
                crew.append(TMDBDetails.Person(tmdbID: member.id, name: member.name, role: job, profilePath: member.profilePath))
            }
        }

        let minutes = raw.runtime ?? raw.episodeRunTime?.first
        return TMDBDetails(
            runtimeMinutes: minutes.flatMap { $0 > 0 ? $0 : nil },
            genres: (raw.genres ?? []).map(\.name),
            tagline: raw.tagline.flatMap { $0.isEmpty ? nil : $0 },
            overview: raw.overview.flatMap { $0.isEmpty ? nil : $0 },
            certificate: certificate,
            logoPath: logo?.filePath,
            backdropPath: raw.backdropPath,
            cast: Array(cast),
            crew: Array(crew.prefix(20))
        )
    }

    /// The YouTube ID of a title's best trailer: an official trailer in the app's language, then in English,
    /// then any trailer, then a teaser.
    func trailerYouTubeID(kind: TMDBTitle.Kind, id: Int) async throws -> String? {
        struct Video: Decodable {
            let key: String
            let site: String?
            let type: String?
            let official: Bool?
            let iso6391: String?
            let size: Int?
        }
        struct Response: Decodable { let results: [Video] }
        let languageCode = String(language.prefix(2))
        let response: Response = try await get("/\(kind.rawValue)/\(id)/videos", query: [
            "include_video_language": "\(languageCode),en,null",
        ])
        let typeRank: [String: Int] = ["Trailer": 0, "Teaser": 1]
        func languageRank(_ code: String?) -> Int { code == languageCode ? 0 : code == "en" ? 1 : 2 }
        return response.results
            .filter { $0.site == "YouTube" && typeRank[$0.type ?? ""] != nil }
            .sorted {
                (typeRank[$0.type ?? ""]!, $0.official == true ? 0 : 1, languageRank($0.iso6391), -($0.size ?? 0))
                    < (typeRank[$1.type ?? ""]!, $1.official == true ? 0 : 1, languageRank($1.iso6391), -($1.size ?? 0))
            }
            .first?.key
    }

    /// Checks the key with a cheap request.
    func validate() async throws {
        struct Configuration: Decodable {}
        let _: Configuration = try await get("/configuration")
    }

    // MARK: Plumbing

    private struct RawPage: Decodable {
        let page: Int
        let results: [RawTitle]
        let totalPages: Int
    }

    private struct RawTitle: Decodable {
        let id: Int
        let title: String?
        let name: String?
        let overview: String?
        let posterPath: String?
        let backdropPath: String?
        let releaseDate: String?
        let firstAirDate: String?
        let voteAverage: Double?
        let popularity: Double?

        func title(kind: TMDBTitle.Kind) -> TMDBTitle? {
            guard let name = title ?? name else { return nil }
            return TMDBTitle(
                kind: kind,
                tmdbID: id,
                title: name,
                overview: overview,
                posterPath: posterPath,
                backdropPath: backdropPath,
                date: (releaseDate ?? firstAirDate).flatMap { $0.isEmpty ? nil : $0 },
                rating: voteAverage,
                popularity: popularity
            )
        }
    }

    /// TMDB accepts either a short v3 API key (as a query parameter) or a long v4 read access token (as a bearer token).
    private var usesBearerToken: Bool { apiKey.count > 40 }

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        guard !apiKey.isEmpty else { throw TMDBError.noKey }
        var components = URLComponents(string: Self.base + path)!
        var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "language", value: language))
        if !usesBearerToken { items.append(URLQueryItem(name: "api_key", value: apiKey)) }
        components.queryItems = items

        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if usesBearerToken { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw TMDBError.badKey }
        guard (200..<300).contains(status) else { throw TMDBError.server(status) }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }
}
