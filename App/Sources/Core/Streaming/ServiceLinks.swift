import Foundation

/// Opening a service's app at a title. TMDB doesn't know the services' own title IDs, so they come from
/// Wikidata, which records them for Netflix, Disney+ and Apple TV for many films and shows. Without an ID
/// the app opens the service's search for the title, or just the app on Apple TV.
enum ServiceLinks {
    /// Wikidata property holding the service's ID for this kind of title, if Wikidata tracks one.
    private static func wikidataProperty(_ service: StreamingService, kind: TMDBTitle.Kind) -> String? {
        switch (service, kind) {
        case (.netflix, _): "P1874"            // Netflix ID
        case (.disneyPlus, .movie): "P7595"    // Disney+ movie ID
        case (.disneyPlus, .tv): "P7596"       // Disney+ series ID
        case (.appleTV, .movie): "P9586"       // Apple TV movie ID
        case (.appleTV, .tv): "P9751"          // Apple TV show ID
        default: nil
        }
    }

    /// The service's own ID for a TMDB film or show, if Wikidata has it.
    static func serviceID(_ service: StreamingService, kind: TMDBTitle.Kind, tmdbID: Int) async -> String? {
        guard let property = wikidataProperty(service, kind: kind) else { return nil }
        // P4947 = TMDB movie ID, P4983 = TMDB TV series ID.
        let tmdbProperty = kind == .movie ? "P4947" : "P4983"
        let query = "SELECT ?value WHERE { ?item wdt:\(tmdbProperty) \"\(tmdbID)\" ; wdt:\(property) ?value . } LIMIT 1"
        var components = URLComponents(string: "https://query.wikidata.org/sparql")!
        components.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "format", value: "json"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("application/sparql-results+json", forHTTPHeaderField: "Accept")
        // Wikidata asks automated clients to identify themselves.
        request.setValue("JellyfinPlayer/0.1 (personal Jellyfin client for iOS and tvOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8

        struct Response: Decodable {
            struct Results: Decodable { let bindings: [[String: Value]] }
            struct Value: Decodable { let value: String }
            let results: Results
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(Response.self, from: data),
              let id = decoded.results.bindings.first?["value"]?.value,
              !id.isEmpty, !id.contains("/"), !id.contains(" ")
        else { return nil }
        return id
    }

    /// URLs to try in order. The first one the system accepts wins.
    static func candidates(
        _ service: StreamingService,
        kind: TMDBTitle.Kind,
        serviceID: String?,
        title: String,
        region: String
    ) -> [URL] {
        var urls: [URL] = []
        let country = region.lowercased()
        let slug = slug(for: title)

        // The title page on the service's website. These are universal links: they open the app when it's installed.
        if let id = serviceID {
            let page: String? = switch (service, kind) {
            case (.netflix, _): "https://www.netflix.com/title/\(id)"
            case (.disneyPlus, .movie): "https://www.disneyplus.com/movies/\(slug)/\(id)"
            case (.disneyPlus, .tv): "https://www.disneyplus.com/series/\(slug)/\(id)"
            case (.appleTV, .movie): "https://tv.apple.com/\(country)/movie/\(slug)/\(id)"
            case (.appleTV, .tv): "https://tv.apple.com/\(country)/show/\(slug)/\(id)"
            default: nil
            }
            #if os(tvOS)
            // Netflix on Apple TV answers its own scheme rather than netflix.com links.
            if service == .netflix, let url = URL(string: "nflx://www.netflix.com/title/\(id)") { urls.append(url) }
            #endif
            if let page, let url = URL(string: page) { urls.append(url) }
        }

        #if os(tvOS)
        // No web browser on Apple TV, so fall back to just opening the app.
        if let url = URL(string: appScheme(service)) { urls.append(url) }
        #else
        if urls.isEmpty, let url = searchURL(service, title: title, country: country) { urls.append(url) }
        #endif
        return urls
    }

    /// URL schemes the apps register, used to open them on Apple TV. Listed in LSApplicationQueriesSchemes.
    static func appScheme(_ service: StreamingService) -> String {
        switch service {
        case .netflix: "nflx://"
        case .primeVideo: "aiv://"
        case .disneyPlus: "disneyplus://"
        case .appleTV: "com.apple.tv://"
        case .hboMax: "hbomax://"
        case .paramountPlus: "pplus://"
        }
    }

    private static func searchURL(_ service: StreamingService, title: String, country: String) -> URL? {
        let target: (base: String, parameter: String) = switch service {
        case .netflix: ("https://www.netflix.com/search", "q")
        case .primeVideo: ("https://www.primevideo.com/search/", "phrase")
        case .disneyPlus: ("https://www.disneyplus.com/search", "q")
        case .appleTV: ("https://tv.apple.com/\(country)/search", "term")
        case .hboMax: ("https://play.hbomax.com/search", "q")
        case .paramountPlus: ("https://www.paramountplus.com/search/", "q")
        }
        var components = URLComponents(string: target.base)
        components?.queryItems = [URLQueryItem(name: target.parameter, value: title)]
        return components?.url
    }

    /// "The Dark Knight" -> "the-dark-knight", for the readable part of web links.
    private static func slug(for title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let parts = folded.split { !($0.isLetter || $0.isNumber) }
        let slug = parts.joined(separator: "-")
        return slug.isEmpty ? "title" : slug
    }
}
