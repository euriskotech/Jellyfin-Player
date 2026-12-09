import Foundation
import JellyfinAPI

/// Where a title's trailer comes from.
enum Trailer {
    /// A trailer file in the Jellyfin library, played in the app's own player.
    case local(BaseItemDto)
    /// A YouTube video, from Jellyfin's trailer links or from TMDB.
    case youTube(id: String)
    /// Any other trailer link, opened as it is.
    case web(URL)

    var youTubeWatchURL: URL? {
        guard case let .youTube(id) = self else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=\(id)")
    }
}

@MainActor
enum TrailerFinder {
    /// The best trailer for a Jellyfin film or show: a trailer file on the server first, then a YouTube
    /// link Jellyfin already has, then TMDB's trailer, then any other link Jellyfin has.
    static func trailer(for item: BaseItemDto, extras: [BaseItemDto], library: LibraryModel) async -> Trailer? {
        if let local = extras.first(where: { $0.extraType == .trailer }) {
            return .local(local)
        }
        let links = (item.remoteTrailers ?? []).compactMap { $0.url.flatMap(URL.init(string:)) }
        if let id = links.lazy.compactMap(youTubeID(from:)).first {
            return .youTube(id: id)
        }
        if let kind = item.tmdbKind, let tmdbID = await library.streaming.tmdbID(for: item),
           let id = await library.streaming.trailerYouTubeID(kind: kind, tmdbID: tmdbID) {
            return .youTube(id: id)
        }
        return links.first.map(Trailer.web)
    }

    /// TMDB's trailer for a title that isn't in the Jellyfin library, such as a film owned on Apple.
    static func trailer(kind: TMDBTitle.Kind, tmdbID: Int, library: LibraryModel) async -> Trailer? {
        await library.streaming.trailerYouTubeID(kind: kind, tmdbID: tmdbID).map { .youTube(id: $0) }
    }

    /// The video ID in youtube.com/watch?v=…, youtu.be/…, /embed/…, /shorts/… and /v/… links.
    nonisolated static func youTubeID(from url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        var id: String?
        if host == "youtu.be" {
            id = parts.first
        } else if host.hasSuffix("youtube.com") || host.hasSuffix("youtube-nocookie.com") {
            if parts.first == "watch" {
                id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
            } else if parts.count >= 2, ["embed", "shorts", "v", "live"].contains(parts[0]) {
                id = parts[1]
            }
        }
        guard let id, !id.isEmpty,
              id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else { return nil }
        return id
    }
}
