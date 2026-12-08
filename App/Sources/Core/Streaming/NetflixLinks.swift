import Foundation

/// Opening Netflix at a title. TMDB doesn't know Netflix's own title IDs, so they come from Wikidata,
/// which records them for most films and shows. Without one, we fall back to a Netflix search (iPhone/iPad)
/// or the Netflix home screen (Apple TV).
enum NetflixLinks {
    /// Netflix's title ID for a TMDB film or show, if Wikidata has it.
    static func netflixID(kind: TMDBTitle.Kind, tmdbID: Int) async -> String? {
        // P4947 = TMDB movie ID, P4983 = TMDB TV series ID, P1874 = Netflix ID.
        let property = kind == .movie ? "P4947" : "P4983"
        let query = "SELECT ?netflix WHERE { ?item wdt:\(property) \"\(tmdbID)\" ; wdt:P1874 ?netflix . } LIMIT 1"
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
              let id = decoded.results.bindings.first?["netflix"]?.value,
              !id.isEmpty, id.allSatisfy(\.isNumber)
        else { return nil }
        return id
    }

    /// URLs to try in order. The first one the system accepts wins.
    static func candidates(netflixID: String?, title: String) -> [URL] {
        var urls: [URL] = []
        #if os(tvOS)
        // Apple TV has no universal links; the Netflix app answers its own nflx:// scheme.
        if let netflixID, let url = URL(string: "nflx://www.netflix.com/title/\(netflixID)") { urls.append(url) }
        if let url = URL(string: "nflx://") { urls.append(url) }
        #else
        // On iPhone and iPad netflix.com links open the Netflix app when it's installed, and Safari otherwise.
        if let netflixID, let url = URL(string: "https://www.netflix.com/title/\(netflixID)") {
            urls.append(url)
        } else {
            var search = URLComponents(string: "https://www.netflix.com/search")!
            search.queryItems = [URLQueryItem(name: "q", value: title)]
            if let url = search.url { urls.append(url) }
        }
        #endif
        return urls
    }
}
