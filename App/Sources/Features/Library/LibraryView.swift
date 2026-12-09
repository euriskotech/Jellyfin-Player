import JellyfinAPI
import SwiftUI

/// A whole library as a poster grid, loaded in pages as you scroll. Movies and TV Shows also get a
/// switch with a logo per streaming service, to browse what's on each alongside what you have.
struct LibraryView: View {
    @Environment(LibraryModel.self) private var library
    let libraryItem: BaseItemDto

    @State private var items: [BaseItemDto] = []
    @State private var total = 0
    @State private var sort: LibraryService.Sort = .name
    @State private var isLoading = false
    @State private var error: String?
    @State private var source: LibrarySource = .jellyfin
    @State private var pageScroller = PageScroller()
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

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

    /// Movies libraries get an "Owned on Apple" tab once a list of Apple purchases is loaded.
    private var showAppleOwned: Bool {
        libraryItem.collectionType == .movies && !library.streaming.apple.films.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            switch source {
            case .jellyfin:
                jellyfinGrid
            case .appleOwned:
                if showAppleOwned { AppleOwnedGrid() } else { jellyfinGrid }
            case let .service(service):
                if let streamingKind, library.streaming.services.contains(service) {
                    StreamingCatalogueGrid(service: service, kind: streamingKind)
                        .id(service)
                } else {
                    jellyfinGrid
                }
            }
        }
        .environment(pageScroller)
        #if os(iOS)
        // The page draws its own title beside the service logos, so the bar stays slim.
        .navigationTitle(libraryItem.name ?? "Library")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
        }
        #endif
        .toolbar {
            if source == .jellyfin {
                sortMenu
            }
        }
        .onChange(of: sort) { Task { await reload() } }
        .task { if items.isEmpty { await reload() } }
    }

    private var hasSourceSwitch: Bool { streamingKind != nil || showAppleOwned }

    private var title: some View {
        Text(libraryItem.name ?? "Library")
            .font(.largeTitle.bold())
            .lineLimit(1)
            .fixedSize()
    }

    private func sourceSwitch(padding: CGFloat) -> some View {
        LibrarySourceSwitch(
            services: streamingKind == nil ? [] : library.streaming.services,
            showAppleOwned: showAppleOwned,
            selection: $source,
            horizontalPadding: padding
        )
    }

    /// Title with the service logos beside it, and page up / down on the right.
    /// On a phone the logos get their own line under the title.
    @ViewBuilder private var header: some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    title
                    Spacer(minLength: 0)
                    pageButtons
                }
                .padding(.horizontal)
                .padding(.top, 4)
                if hasSourceSwitch { sourceSwitch(padding: 16) }
            }
        } else {
            HStack(spacing: 24) {
                title
                if hasSourceSwitch {
                    sourceSwitch(padding: 0)
                } else {
                    Spacer(minLength: 0)
                }
                pageButtons
            }
            .padding(.horizontal, DetailMetrics.margin)
            .padding(.vertical, hasSourceSwitch ? 0 : 8)
        }
    }

    @ViewBuilder private var pageButtons: some View {
        #if os(iOS)
        PageButtons(scroller: pageScroller)
        #endif
    }

    private var isCompact: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return false
        #endif
    }

    private var jellyfinGrid: some View {
        LoadState(isLoading: isLoading, error: error, isEmpty: items.isEmpty, retry: reload) {
            ScrollView {
                PosterGrid(items: items, onItemAppear: loadMoreIfNeeded) {
                    if isLoading { ProgressView().padding() }
                }
            }
            .pageScrolling(pageScroller)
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
