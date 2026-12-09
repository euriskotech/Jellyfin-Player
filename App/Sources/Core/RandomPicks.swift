import Foundation
import JellyfinAPI

/// One slide in the Random Picks carousel: a Jellyfin film or show, or a film owned on Apple.
enum RandomPick: Identifiable, Hashable {
    case jellyfin(BaseItemDto)
    case apple(TMDBTitle)

    var id: String {
        switch self {
        case let .jellyfin(item): "jf:\(item.id ?? item.name ?? "")"
        case let .apple(title): "apple:\(title.id)"
        }
    }
}

/// What Random Picks leaves out: music, 3D films and short films.
enum RandomPickRules {
    /// Anything shorter than this is treated as a short film (the Academy's cut-off is 40 minutes).
    static let shortFilmMinutes = 40

    /// Apple's music genres. Musicals stay in: they're films.
    static let appleMusicGenres: Set<String> = ["concert films", "music documentaries", "music feature films", "music", "music videos"]

    /// Libraries named like "3D Movies", "Films 3D" or "Short Films" are left out entirely.
    static func libraryIsExcluded(_ name: String?) -> Bool {
        guard let name = name?.lowercased() else { return false }
        if name.contains("short") || name.contains("music") || name.contains("concert") { return true }
        return name.range(of: #"(^|[^a-z0-9])3-?d([^a-z0-9]|$)"#, options: .regularExpression) != nil
    }

    static func isShortGenre(_ genre: String) -> Bool {
        let lowered = genre.lowercased()
        return lowered == "short" || lowered.contains("short film") || lowered == "shorts"
    }

    static func isMusicGenre(_ genre: String) -> Bool {
        let lowered = genre.lowercased()
        return appleMusicGenres.contains(lowered) || lowered == "concert" || lowered == "music"
    }

    static func allows(_ item: BaseItemDto) -> Bool {
        if item.is3D { return false }
        let genres = item.genres ?? []
        if genres.contains(where: { isShortGenre($0) || isMusicGenre($0) }) { return false }
        if item.type == .movie, let ticks = item.runTimeTicks, ticks > 0,
           ticks / 600_000_000 < shortFilmMinutes { return false }
        return true
    }

    static func allows(_ film: AppleOwnedFilm) -> Bool {
        if let genre = film.genre, isMusicGenre(genre) || isShortGenre(genre) { return false }
        if let minutes = film.runtimeMinutes, minutes < shortFilmMinutes { return false }
        return !BaseItemDto.pathLooks3D(film.title, title: nil)
    }
}

extension LibraryModel {
    /// Film and TV libraries that Random Picks draws from: shown in the app, not excluded from My Media,
    /// and not a 3D, shorts or music library by name. Music, music video and home video libraries never count.
    var randomPickLibraries: [BaseItemDto] {
        let excluded = collectionExcludedLibraryIDs
        return libraries.filter { library in
            guard let id = library.id, !excluded.contains(id) else { return false }
            guard library.collectionType == .movies || library.collectionType == .tvshows else { return false }
            return !RandomPickRules.libraryIsExcluded(library.name)
        }
    }

    /// A shuffled mix of films and shows from Jellyfin and films owned on Apple. The Apple list counts
    /// as one more library, so it doesn't drown out Jellyfin. Apple films need a TMDB match for their
    /// artwork, and ones that are also in Jellyfin only appear once, as the Jellyfin copy.
    func randomPicks(count: Int = 20) async -> [RandomPick] {
        let perSource = max(count / 2, 8)

        var jellyfin: [BaseItemDto] = []
        for library in randomPickLibraries {
            jellyfin += (try? await service.randomItems(in: library, limit: perSource + 8)) ?? []
        }
        let visible = ((try? await removingHidden(jellyfin)) ?? jellyfin)
            .filter { RandomPickRules.allows($0) && client.landscapeURL(for: $0) != nil }
        var picks = Self.removingDuplicates(visible).map(RandomPick.jellyfin)

        let apple = streaming.apple
        if apple.matchedCount > 0 {
            await loadTMDBIndex(.movie)
            let jellyfinTMDB = Set(visible.compactMap(\.tmdbID))
            let owned = apple.films
                .filter(RandomPickRules.allows)
                .compactMap { apple.match(for: $0) }
                .filter { $0.backdropPath != nil && !isInLibrary($0) && !jellyfinTMDB.contains($0.tmdbID) }
            picks += owned.shuffled().prefix(perSource).map(RandomPick.apple)
        }

        return Array(picks.shuffled().prefix(count))
    }
}
