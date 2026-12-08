import JellyfinAPI
import SwiftUI

/// An actor's or crew member's page: photo, biography, and the films and shows in your library they're in.
struct PersonDetailView: View {
    @Environment(LibraryModel.self) private var library
    @State private var person: BaseItemDto
    @State private var films: [BaseItemDto] = []
    @State private var shows: [BaseItemDto] = []
    /// Their films and shows on Netflix that aren't in the library.
    @State private var onNetflix: [TMDBTitle] = []
    @State private var isLoading = true
    @State private var showFullBio = false

    init(person: BaseItemDto) {
        _person = State(initialValue: person)
    }

    #if os(tvOS)
    private let photoSize: CGFloat = 300
    #else
    private let photoSize: CGFloat = 150
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DetailMetrics.sectionSpacing) {
                header
                    .padding(.horizontal, DetailMetrics.margin)
                    .padding(.top, 20)

                if isLoading && films.isEmpty && shows.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else if films.isEmpty && shows.isEmpty {
                    Text("Nothing in your library features \(person.name ?? "them").")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, DetailMetrics.margin)
                }
                if !films.isEmpty {
                    ItemRow(title: "Films (\(films.count))", items: films)
                }
                if !shows.isEmpty {
                    ItemRow(title: "TV Shows (\(shows.count))", items: shows)
                }
                if !onNetflix.isEmpty {
                    StreamingTitleRow(title: "Not in Your Library", titles: onNetflix)
                    JustWatchCredit().padding(.horizontal)
                }
            }
            .padding(.bottom, 60)
        }
        .artworkThemed(by: person)
        .foregroundStyle(.white)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .task(id: person.providerID("Tmdb")) { await loadNetflix() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 24) {
            PersonPhoto(url: library.client.posterURL(for: person, maxWidth: 500), size: photoSize)
            VStack(alignment: .leading, spacing: 10) {
                Text(person.name ?? "")
                    .font(.largeTitle.bold())
                if let facts = lifeFacts {
                    Text(facts).font(.subheadline).foregroundStyle(.secondary)
                }
                if let overview = person.overview, !overview.isEmpty {
                    Text(overview)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(showFullBio ? nil : 5)
                    #if os(iOS)
                    Button(showFullBio ? "Less" : "More") { showFullBio.toggle() }
                        .font(.subheadline.weight(.semibold))
                    #endif
                }
            }
            .frame(maxWidth: DetailMetrics.textMaxWidth, alignment: .leading)
        }
    }

    /// "Born 25 September 1968 in Philadelphia · Died …"
    private var lifeFacts: String? {
        var parts: [String] = []
        if let born = person.premiereDate {
            var text = "Born \(born.formatted(date: .long, time: .omitted))"
            if let place = person.productionLocations?.first, !place.isEmpty { text += " in \(place)" }
            parts.append(text)
        }
        if let died = person.endDate {
            parts.append("Died \(died.formatted(date: .long, time: .omitted))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func load() async {
        defer { isLoading = false }
        guard let id = person.id else { return }
        if let full = try? await library.service.item(id: id) {
            person = full
        }
        guard let result = try? await library.service.filmography(personID: id) else { return }
        // Leave out anything from hidden or excluded libraries, like collections do.
        films = (try? await library.removingHidden(result.films)) ?? result.films
        shows = (try? await library.removingHidden(result.shows)) ?? result.shows
    }

    private func loadNetflix() async {
        guard library.streaming.isEnabled, let tmdbID = person.tmdbID else { return }
        async let movies: Void = library.loadTMDBIndex(.movie)
        async let series: Void = library.loadTMDBIndex(.tv)
        let titles = await library.streaming.titles(forPersonTMDBID: tmdbID, on: .netflix)
        _ = await (movies, series)
        onNetflix = titles.filter { !library.isInLibrary($0) }
    }
}
