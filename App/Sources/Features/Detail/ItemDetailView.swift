import JellyfinAPI
import SwiftUI

/// Film or episode page, coloured from its artwork: big backdrop, versions and play buttons,
/// then extras and cast & crew in rows underneath.
struct ItemDetailView: View {
    @Environment(LibraryModel.self) private var library
    @State private var item: BaseItemDto
    @State private var selectedSourceID: String?
    @State private var extras: [BaseItemDto] = []
    @State private var trailer: Trailer?

    init(item: BaseItemDto) {
        _item = State(initialValue: item)
    }

    /// The film's versions (for example 4K and 1080p), when it has more than one.
    private var versions: [ChipOption] {
        let sources = item.mediaSources ?? []
        guard sources.count > 1 else { return [] }
        return sources.enumerated().compactMap { index, source in
            guard let id = source.id else { return nil }
            return ChipOption(id: id, title: Self.versionTitle(source.name, itemName: item.name, index: index))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DetailMetrics.sectionSpacing) {
                DetailHero(item: item) {
                    VStack(alignment: .leading, spacing: 16) {
                        if !versions.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Versions").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                ChipPicker(options: versions, selection: $selectedSourceID)
                                    .padding(.horizontal, -DetailMetrics.margin)
                            }
                        }
                        PlaySection(item: item, mediaSourceID: selectedSourceID, trailer: trailer, onPlaybackFinished: refresh)

                        if item.type == .movie {
                            StreamingAvailabilityRow(item: item)
                        }

                        if item.type == .episode, item.seriesID != nil {
                            NavigationLink(value: seriesStub) {
                                Label("Go to \(item.seriesName ?? "show")", systemImage: "tv")
                            }
                        }
                    }
                }

                if !extras.isEmpty {
                    DetailSection(title: "Extras") { ExtrasRow(extras: extras) }
                }
                PeopleSections(people: item.people ?? [])
            }
            .padding(.bottom, 60)
        }
        .ignoresSafeArea(edges: .top)
        .artworkThemed(by: item)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
    }

    /// Enough of the show for navigation; the show page loads the rest.
    private var seriesStub: BaseItemDto {
        var series = BaseItemDto()
        series.id = item.seriesID
        series.name = item.seriesName
        series.type = .series
        return series
    }

    private func load() async {
        await refresh()
        if item.type == .movie {
            extras = await library.service.extras(for: item)
            trailer = await TrailerFinder.trailer(for: item, extras: extras, library: library)
        }
    }

    /// Fetch the full item so the page has the overview, cast, versions and everything else.
    private func refresh() async {
        guard let id = item.id, let full = try? await library.service.item(id: id) else { return }
        item = full
        if selectedSourceID == nil || !(full.mediaSources ?? []).contains(where: { $0.id == selectedSourceID }) {
            selectedSourceID = full.mediaSources?.first?.id
        }
    }

    /// Jellyfin often names versions "Film Name - 4K"; show just "4K".
    static func versionTitle(_ name: String?, itemName: String?, index: Int) -> String {
        guard var title = name, !title.isEmpty else { return "Version \(index + 1)" }
        if let itemName, title.hasPrefix(itemName + " - ") {
            title = String(title.dropFirst(itemName.count + 3))
        }
        return title.isEmpty ? "Version \(index + 1)" : title
    }
}
