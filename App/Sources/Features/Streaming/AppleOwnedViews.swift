import SwiftUI

/// The "Owned on Apple" side of the Movies switch: films bought on Apple, with TMDB posters once matched.
/// Matched films open their page (with a gold Apple button to play in the Apple TV app); the rest open
/// an Apple TV search for the title.
struct AppleOwnedGrid: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.cardScale) private var scale
    @AppStorage("apple-owned-hide-in-jellyfin") private var hideInJellyfin = false
    @Environment(PageScroller.self) private var pageScroller: PageScroller?

    private var apple: AppleLibrary { library.streaming.apple }

    private var films: [AppleOwnedFilm] {
        guard hideInJellyfin else { return apple.films }
        return apple.films.filter { film in
            guard let match = apple.match(for: film) else { return true }
            return !library.isInLibrary(match)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 20) {
                    Text("\(apple.films.count) films owned on Apple")
                        .font(.subheadline.weight(.semibold))
                    Toggle(isOn: $hideInJellyfin) { Text("Hide ones in Jellyfin") }
                        #if os(iOS)
                        .toggleStyle(.button)
                        #endif
                        .fixedSize()
                    Spacer()
                }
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
            .padding(.horizontal)
            .padding(.top, 8)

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
