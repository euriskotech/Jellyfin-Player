import SwiftUI

/// The "Owned on Apple" side of the Movies switch: films bought on Apple, with TMDB posters once matched.
/// Matched films open their page (with a gold Apple button to play in the Apple TV app); the rest open
/// an Apple TV search for the title.
struct AppleOwnedGrid: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.cardScale) private var scale
    @AppStorage("apple-owned-hide-in-jellyfin") private var hideInJellyfin = false
    @AppStorage("apple-owned-sort") private var sort: AppleOwnedSort = .title
    @AppStorage("apple-owned-period") private var period: ReleasePeriod = .any
    @AppStorage("apple-owned-genre") private var genre = ""
    @Environment(PageScroller.self) private var pageScroller: PageScroller?

    private var apple: AppleLibrary { library.streaming.apple }

    /// Genres as Apple lists them in the purchase list.
    private var genres: [String] {
        Set(apple.films.compactMap(\.genre)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var films: [AppleOwnedFilm] {
        let years = period.years()
        let filtered = apple.films.filter { film in
            let match = apple.match(for: film)
            if hideInJellyfin, let match, library.isInLibrary(match) { return false }
            if !genre.isEmpty, film.genre != genre { return false }
            if period != .any {
                // Release years come from TMDB, so unmatched films drop out of a year filter.
                guard let year = match?.year.flatMap(Int.init) else { return false }
                if let from = years.from, year < from { return false }
                if let to = years.to, year > to { return false }
            }
            return true
        }
        switch sort {
        case .title:
            return filtered
        case .newest:
            return filtered.sorted { (apple.match(for: $0)?.date ?? "") > (apple.match(for: $1)?.date ?? "") }
        case .topRated:
            return filtered.sorted { (apple.match(for: $0)?.rating ?? 0) > (apple.match(for: $1)?.rating ?? 0) }
        case .longest:
            return filtered.sorted { ($0.runtimeMinutes ?? 0) > ($1.runtimeMinutes ?? 0) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(films.count == apple.films.count
                     ? "\(apple.films.count) films owned on Apple"
                     : "\(films.count) of \(apple.films.count) films owned on Apple")
                    .font(.subheadline.weight(.semibold))
                if apple.isMatching {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Finding posters: \(apple.matches.count) of \(apple.films.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if library.streaming.client == nil {
                    Text("Add a TMDB key in Settings > Streaming Services to get posters and play buttons.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.top, 8)

            FilterBar {
                Menu {
                    Picker("Sort by", selection: $sort) {
                        ForEach(AppleOwnedSort.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label(sort.title, systemImage: "arrow.up.arrow.down")
                }
                Menu {
                    Picker("Genre", selection: $genre) {
                        Text("All Genres").tag("")
                        ForEach(genres, id: \.self) { Text($0).tag($0) }
                    }
                } label: {
                    Label(genre.isEmpty ? "All Genres" : genre, systemImage: "theatermasks")
                }
                Menu {
                    Picker("Released", selection: $period) {
                        ForEach(ReleasePeriod.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label(period.title, systemImage: "calendar")
                }
                Toggle(isOn: $hideInJellyfin) { Text("Hide ones in Jellyfin") }
                    #if os(iOS)
                    .toggleStyle(.button)
                    #endif
                    .fixedSize()
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: CardMetrics.gridMinimum * scale), spacing: CardMetrics.rowSpacing, alignment: .top)],
                      spacing: CardMetrics.rowSpacing * 1.5) {
                ForEach(films) { film in
                    if let match = apple.match(for: film) {
                        StreamingTitleLink(title: match, width: CardMetrics.gridMinimum)
                    } else {
                        UnmatchedAppleFilmButton(film: film)
                    }
                }
            }
            .padding()
        }
        .pageScrolling(pageScroller)
        .task {
            await library.loadTMDBIndex(.movie)
            await library.streaming.matchAppleLibrary()
        }
    }
}

/// A film TMDB couldn't place: its title on gold, opening an Apple TV search.
struct UnmatchedAppleFilmButton: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.openURL) private var openURL
    @Environment(\.cardScale) private var scale
    let film: AppleOwnedFilm
    var width: CGFloat = CardMetrics.gridMinimum

    private var size: CGFloat { width * scale }

    var body: some View {
        Button {
            if let url = searchURL { openURL(url) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(red: 0.85, green: 0.65, blue: 0.3).opacity(0.35))
                    .frame(width: size, height: size * 1.5)
                    .overlay {
                        VStack(spacing: 10) {
                            Image(systemName: "applelogo").font(.title2)
                            Text(film.title)
                                .font(.caption.weight(.semibold))
                                .multilineTextAlignment(.center)
                        }
                        .padding(10)
                    }
                Text(film.title).font(.caption.weight(.medium)).lineLimit(1)
                Text(film.director ?? " ").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: size, alignment: .leading)
        }
        .cardButtonStyle()
    }

    private var searchURL: URL? {
        #if os(tvOS)
        URL(string: ServiceLinks.appScheme(.appleTV))
        #else
        var components = URLComponents(string: "https://tv.apple.com/\(library.streaming.settings.region.lowercased())/search")
        components?.queryItems = [URLQueryItem(name: "term", value: film.title)]
        return components?.url
        #endif
    }
}

/// Orders for the Owned on Apple grid. Year and rating come from the TMDB match.
enum AppleOwnedSort: String, CaseIterable, Identifiable {
    case title, newest, topRated, longest

    var id: Self { self }

    var title: String {
        switch self {
        case .title: "Title"
        case .newest: "Newest"
        case .topRated: "Top Rated"
        case .longest: "Longest"
        }
    }
}
