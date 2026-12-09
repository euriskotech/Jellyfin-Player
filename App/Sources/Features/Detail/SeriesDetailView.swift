import JellyfinAPI
import SwiftUI

/// Show page coloured from its artwork: big backdrop, season buttons, episodes side by side,
/// then extras and cast & crew.
struct SeriesDetailView: View {
    @Environment(LibraryModel.self) private var library
    @State private var series: BaseItemDto
    /// Season to open on, when arriving from a season rather than the show.
    private let initialSeasonID: String?

    @State private var seasons: [BaseItemDto] = []
    @State private var selectedSeasonID: String?
    @State private var episodes: [BaseItemDto] = []
    @State private var isLoadingEpisodes = false
    @State private var extras: [BaseItemDto] = []
    @State private var trailer: Trailer?

    init(item: BaseItemDto) {
        if item.type == .season {
            var series = BaseItemDto()
            series.id = item.seriesID
            series.name = item.seriesName
            series.type = .series
            _series = State(initialValue: series)
            initialSeasonID = item.id
        } else {
            _series = State(initialValue: item)
            initialSeasonID = nil
        }
    }

    private var seasonOptions: [ChipOption] {
        seasons.compactMap { season in
            season.id.map { ChipOption(id: $0, title: season.name ?? "Season") }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DetailMetrics.sectionSpacing) {
                DetailHero(item: series) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let trailer {
                            TrailerButton(trailer: trailer).padding(.bottom, 16)
                        }
                        StreamingAvailabilityRow(item: series)
                        Color.clear.frame(height: 0)
                    }
                    .alignmentGuide(.mediaBadges) { $0[.top] }
                    .preference(key: MediaBadgesKey.self, value: MediaBadges.common(to: episodes))
                }

                VStack(alignment: .leading, spacing: 16) {
                    if !seasonOptions.isEmpty {
                        ChipPicker(options: seasonOptions, selection: $selectedSeasonID)
                    }
                    if isLoadingEpisodes && episodes.isEmpty {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    EpisodeStrip(episodes: episodes)
                }

                if !extras.isEmpty {
                    DetailSection(title: "Extras") { ExtrasRow(extras: extras) }
                }
                PeopleSections(people: series.people ?? [])
            }
            .padding(.bottom, 60)
        }
        .ignoresSafeArea(edges: .top)
        .artworkThemed(by: series)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .onChange(of: selectedSeasonID) { Task { await loadEpisodes() } }
    }

    private func load() async {
        if let id = series.id, let full = try? await library.service.item(id: id) {
            series = full
        }
        guard seasons.isEmpty else { return }
        seasons = (try? await library.service.seasons(of: series)) ?? []
        // Open on the requested season, else the first one with something unwatched.
        selectedSeasonID = initialSeasonID
            ?? seasons.first(where: { ($0.userData?.unplayedItemCount ?? 0) > 0 })?.id
            ?? seasons.first?.id
        extras = await library.service.extras(for: series)
        trailer = await TrailerFinder.trailer(for: series, extras: extras, library: library)
    }

    private func loadEpisodes() async {
        guard let season = seasons.first(where: { $0.id == selectedSeasonID }) else { return }
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        episodes = (try? await library.service.episodes(of: series, season: season)) ?? []
    }
}
