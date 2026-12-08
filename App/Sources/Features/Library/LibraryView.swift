import JellyfinAPI
import SwiftUI

/// A whole library as a poster grid, loaded in pages as you scroll. Movies and TV Shows also get a
/// Jellyfin | Netflix switch, to browse what's on Netflix alongside what you have.
struct LibraryView: View {
    @Environment(LibraryModel.self) private var library
    let libraryItem: BaseItemDto

    @State private var items: [BaseItemDto] = []
    @State private var total = 0
    @State private var sort: LibraryService.Sort = .name
    @State private var isLoading = false
    @State private var error: String?
    @State private var source: Source = .jellyfin

    enum Source: Hashable {
        case jellyfin
        case service(StreamingService)
    }

    private let pageSize = 60

    init(library: BaseItemDto) {
        libraryItem = library
    }

    /// Films or shows, when this library can be compared with a streaming service.
    private var streamingKind: TMDBTitle.Kind? {
        guard library.streaming.isEnabled else { return nil }
        switch libraryItem.collectionType {
        case .movies: return .movie
        case .tvshows: return .tv
        default: return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if streamingKind != nil {
                sourcePicker
            }
            switch source {
            case .jellyfin:
                jellyfinGrid
            case let .service(service):
                if let streamingKind {
                    StreamingCatalogueGrid(service: service, kind: streamingKind)
                } else {
                    jellyfinGrid
                }
            }
        }
        .navigationTitle(libraryItem.name ?? "Library")
        .toolbar {
            if source == .jellyfin {
                sortMenu
            }
        }
        .onChange(of: sort) { Task { await reload() } }
        .task { if items.isEmpty { await reload() } }
    }

    private var sourcePicker: some View {
        Picker("Source", selection: $source) {
            Text("Jellyfin").tag(Source.jellyfin)
            ForEach(StreamingService.allCases) { service in
                Text(service.name).tag(Source.service(service))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        #if os(tvOS)
        .frame(maxWidth: 600)
        #else
        .frame(maxWidth: 360)
        #endif
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var jellyfinGrid: some View {
        LoadState(isLoading: isLoading, error: error, isEmpty: items.isEmpty, retry: reload) {
            ScrollView {
                PosterGrid(items: items, onItemAppear: loadMoreIfNeeded) {
                    if isLoading { ProgressView().padding() }
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var sortMenu: some ToolbarContent {
        ToolbarItem {
            Menu {
                Picker("Sort by", selection: $sort) {
                    ForEach(LibraryService.Sort.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
        }
    }

    private func reload() async {
        items = []
        total = 0
        await loadPage()
    }

    private func loadMoreIfNeeded(_ item: BaseItemDto) {
        guard !isLoading, items.count < total else { return }
        // Start the next page when one of the last few items scrolls into view.
        if let index = items.firstIndex(where: { $0.id == item.id }), index >= items.count - 12 {
            Task { await loadPage() }
        }
    }

    private func loadPage() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let page = try await library.service.items(in: libraryItem, sort: sort, startIndex: items.count, limit: pageSize)
            items.append(contentsOf: page.items)
            total = page.total
        } catch {
            self.error = "Couldn't load \(libraryItem.name ?? "this library"). \(error.localizedDescription)"
        }
    }
}
