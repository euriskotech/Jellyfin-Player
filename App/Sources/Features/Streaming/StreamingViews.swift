import JellyfinAPI
import SwiftUI

extension StreamingService {
    var color: Color {
        switch self {
        case .netflix: Color(red: 0.898, green: 0.035, blue: 0.078)
        }
    }
}

/// Small coloured "On Netflix" pill.
struct StreamingBadge: View {
    let service: StreamingService
    var text: String?

    var body: some View {
        Text(text ?? "On \(service.name)")
            .font(.caption.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(service.color, in: Capsule())
            .foregroundStyle(.white)
    }
}

/// "In library" tick for streaming titles you already have in Jellyfin.
struct InLibraryBadge: View {
    var body: some View {
        Label("In Library", systemImage: "checkmark.circle.fill")
            .labelStyle(.iconOnly)
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, .tint)
            .font(.title3)
            .padding(6)
    }
}

/// TMDB's terms ask for JustWatch to be credited wherever where-to-watch data is shown.
struct JustWatchCredit: View {
    var body: some View {
        Text("Streaming availability from JustWatch via TMDB")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}

// MARK: Opening Netflix

/// Hands off to the Netflix app at the title's page, or as close as the platform allows.
struct OpenInNetflixButton: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.openURL) private var openURL
    let kind: TMDBTitle.Kind
    let tmdbID: Int
    let title: String

    @State private var isOpening = false
    @State private var showNotInstalled = false

    var body: some View {
        Button {
            Task { await open() }
        } label: {
            HStack(spacing: 8) {
                if isOpening {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.up.forward.app")
                }
                Text("Open in Netflix")
            }
            .font(.headline)
        }
        .buttonStyle(.borderedProminent)
        .tint(StreamingService.netflix.color)
        .disabled(isOpening)
        .alert("Couldn't open Netflix", isPresented: $showNotInstalled) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Netflix doesn't seem to be installed on this device.")
        }
    }

    private func open() async {
        isOpening = true
        defer { isOpening = false }
        let netflixID = await library.streaming.netflixID(kind: kind, tmdbID: tmdbID)
        for url in NetflixLinks.candidates(netflixID: netflixID, title: title) {
            if await tryOpen(url) { return }
        }
        showNotInstalled = true
    }

    private func tryOpen(_ url: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            openURL(url) { accepted in continuation.resume(returning: accepted) }
        }
    }
}

/// Badge and button on a Jellyfin film or show page when it's also on Netflix.
struct StreamingAvailabilityRow: View {
    @Environment(LibraryModel.self) private var library
    let item: BaseItemDto

    @State private var match: (kind: TMDBTitle.Kind, tmdbID: Int)?

    var body: some View {
        Group {
            if let match {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        StreamingBadge(service: .netflix, text: "Also on Netflix")
                        OpenInNetflixButton(kind: match.kind, tmdbID: match.tmdbID, title: item.name ?? "")
                    }
                    JustWatchCredit()
                }
            }
        }
        .task(id: lookupKey) { await load() }
    }

    /// Changes when the full item (with provider IDs) arrives, or the country changes.
    private var lookupKey: String {
        [item.id, item.providerID("Tmdb"), item.providerID("Imdb"), library.streaming.settings.region,
         library.streaming.isEnabled ? "on" : "off"]
            .map { $0 ?? "-" }
            .joined(separator: "|")
    }

    private func load() async {
        guard let result = await library.streaming.availability(for: item),
              result.availability.includes(.netflix)
        else {
            match = nil
            return
        }
        match = (result.kind, result.tmdbID)
    }
}

// MARK: Cards, rows and grids

/// Poster for a title from TMDB, ticked when it's already in Jellyfin.
struct StreamingTitleCard: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.cardScale) private var scale
    let title: TMDBTitle
    var width: CGFloat?

    private var size: CGFloat { (width ?? CardMetrics.posterWidth) * scale }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(url: title.posterURL())
                .frame(width: size, height: size * 1.5)
                .overlay {
                    if title.posterPath == nil {
                        Text(title.title)
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if library.isInLibrary(title) { InLibraryBadge() }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))

            Text(title.title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Text(library.isInLibrary(title) ? [title.year, "In your library"].compactMap { $0 }.joined(separator: " · ") : title.year ?? " ")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: size, alignment: .leading)
    }
}

/// Opens the Jellyfin page when you have the title, otherwise the Netflix title page.
struct StreamingTitleLink: View {
    @Environment(LibraryModel.self) private var library
    let title: TMDBTitle
    var width: CGFloat?

    var body: some View {
        Group {
            if let owned = library.libraryItem(matching: title) {
                NavigationLink(value: owned) { StreamingTitleCard(title: title, width: width) }
            } else {
                NavigationLink(value: title) { StreamingTitleCard(title: title, width: width) }
            }
        }
        .cardButtonStyle()
    }
}

/// A titled horizontal row of streaming titles, laid out like the other rows.
struct StreamingTitleRow: View {
    let title: String
    let titles: [TMDBTitle]

    var body: some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(title).font(.title3.bold())
                    StreamingBadge(service: .netflix, text: "Netflix")
                }
                .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: CardMetrics.rowSpacing) {
                        ForEach(titles) { StreamingTitleLink(title: $0) }
                    }
                    .padding(.horizontal)
                    #if os(tvOS)
                    .padding(.vertical, 30)
                    #endif
                }
                #if os(tvOS)
                .scrollClipDisabled()
                #endif
            }
        }
    }
}

/// The Netflix side of the Jellyfin | Netflix switch in Movies and TV Shows: Netflix's catalogue
/// in your country, paged, with titles you already have ticked or hidden.
struct StreamingCatalogueGrid: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.cardScale) private var scale
    let service: StreamingService
    let kind: TMDBTitle.Kind

    @State private var titles: [TMDBTitle] = []
    @State private var page = 0
    @State private var totalPages = 1
    @State private var isLoading = false
    @State private var error: String?
    @AppStorage("streaming-sort") private var sort: StreamingSort = .popular
    @AppStorage("streaming-hide-owned") private var hideOwned = false

    private var shown: [TMDBTitle] {
        hideOwned ? titles.filter { !library.isInLibrary($0) } : titles
    }

    var body: some View {
        ScrollView {
            controls
                .padding(.horizontal)
                .padding(.top, 8)

            if let error, titles.isEmpty {
                VStack(spacing: 16) {
                    Label(error, systemImage: "exclamationmark.triangle").multilineTextAlignment(.center)
                    Button("Try Again") { Task { await reload() } }
                }
                .padding(40)
            } else if isLoading && titles.isEmpty {
                ProgressView().padding(60)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: CardMetrics.gridMinimum * scale), spacing: CardMetrics.rowSpacing, alignment: .top)],
                          spacing: CardMetrics.rowSpacing * 1.5) {
                    ForEach(shown) { title in
                        StreamingTitleLink(title: title, width: CardMetrics.gridMinimum)
                            .onAppear { loadMoreIfNeeded(title) }
                    }
                }
                .padding()
                if isLoading { ProgressView().padding() }
                JustWatchCredit().padding(.bottom)
            }
        }
        .task(id: "\(sort.rawValue)|\(library.streaming.settings.region)") { await reload() }
        .task { await library.loadTMDBIndex(kind) }
        .onChange(of: hideOwned) {
            // Hiding owned titles can leave the screen short; fetch more to fill it.
            if hideOwned, shown.count < 20 { Task { await loadPage() } }
        }
    }

    private var controls: some View {
        HStack(spacing: 20) {
            Menu {
                Picker("Sort by", selection: $sort) {
                    ForEach(StreamingSort.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label(sort.title, systemImage: "arrow.up.arrow.down")
            }
            Toggle(isOn: $hideOwned) {
                Text("Hide ones I have")
            }
            #if os(iOS)
            .toggleStyle(.button)
            #endif
            .fixedSize()
            Spacer()
        }
    }

    private func reload() async {
        titles = []
        page = 0
        totalPages = 1
        await loadPage()
    }

    private func loadMoreIfNeeded(_ title: TMDBTitle) {
        guard !isLoading, page < totalPages else { return }
        if let index = shown.firstIndex(of: title), index >= shown.count - 12 {
            Task { await loadPage() }
        }
    }

    private func loadPage() async {
        guard !isLoading, page < totalPages else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let result = try await library.streaming.discover(service, kind: kind, sort: sort, page: page + 1)
            let known = Set(titles.map(\.id))
            titles.append(contentsOf: result.titles.filter { !known.contains($0.id) })
            page = result.page
            totalPages = result.totalPages
        } catch {
            self.error = "Couldn't load \(service.name). \(error.localizedDescription)"
        }
    }
}

// MARK: Title page

/// Page for a Netflix title that isn't in the Jellyfin library.
struct StreamingTitleView: View {
    let title: TMDBTitle

    #if os(tvOS)
    private let heroHeight: CGFloat = 620
    #else
    private let heroHeight: CGFloat = 360
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZStack(alignment: .bottomLeading) {
                    RemoteImage(url: title.backdropURL ?? title.posterURL(width: 780))
                        .frame(height: heroHeight)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .overlay {
                            LinearGradient(colors: [.clear, .black.opacity(0.6), .black], startPoint: .center, endPoint: .bottom)
                        }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title.title).font(.largeTitle.bold()).lineLimit(2)
                        Text(facts).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, DetailMetrics.margin)
                    .padding(.bottom, 8)
                }

                VStack(alignment: .leading, spacing: 18) {
                    StreamingBadge(service: .netflix, text: "On Netflix · not in your library")
                    if let overview = title.overview, !overview.isEmpty {
                        Text(overview)
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(maxWidth: DetailMetrics.textMaxWidth, alignment: .leading)
                    }
                    OpenInNetflixButton(kind: title.kind, tmdbID: title.tmdbID, title: title.title)
                    JustWatchCredit()
                }
                .padding(.horizontal, DetailMetrics.margin)
            }
            .padding(.bottom, 60)
        }
        .ignoresSafeArea(edges: .top)
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var facts: String {
        [
            title.year,
            title.kind == .movie ? "Film" : "TV Show",
            title.rating.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil },
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}
