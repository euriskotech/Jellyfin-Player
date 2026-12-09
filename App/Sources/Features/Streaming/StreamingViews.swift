import JellyfinAPI
import SwiftUI

extension StreamingService {
    /// Brand colour, used behind the name until the logo loads.
    var color: Color {
        switch self {
        case .netflix: Color(red: 0.898, green: 0.035, blue: 0.078)
        case .primeVideo: Color(red: 0.0, green: 0.659, blue: 0.882)
        case .disneyPlus: Color(red: 0.067, green: 0.235, blue: 0.812)
        case .appleTV: Color(white: 0.12)
        case .hboMax: Color(red: 0.0, green: 0.169, blue: 0.906)
        case .paramountPlus: Color(red: 0.0, green: 0.392, blue: 1.0)
        }
    }
}

enum LogoMetrics {
    #if os(tvOS)
    static let small: CGFloat = 44
    static let button: CGFloat = 90
    static let picker: CGFloat = 70
    #else
    static let small: CGFloat = 24
    static let button: CGFloat = 52
    static let picker: CGFloat = 40
    #endif
}

/// The service's logo from TMDB, or its name on its brand colour until that loads.
struct ServiceLogo: View {
    @Environment(LibraryModel.self) private var library
    let service: StreamingService
    var size: CGFloat = LogoMetrics.small

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
        AsyncImage(url: library.streaming.logoURL(for: service)) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                shape.fill(service.color)
                    .overlay {
                        Text(service.name)
                            .font(.system(size: size * 0.2, weight: .bold))
                            .minimumScaleFactor(0.5)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white)
                            .padding(2)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .accessibilityLabel(service.name)
        .task { await library.streaming.loadLogos() }
    }
}

/// Logo buttons grow and get a ring when focused on Apple TV, and a ring when selected.
struct LogoButtonStyle: ButtonStyle {
    var isSelected = false
    var cornerRadius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        LogoButtonLabel(configuration: configuration, isSelected: isSelected, cornerRadius: cornerRadius)
    }
}

private struct LogoButtonLabel: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    let cornerRadius: CGFloat
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            .overlay {
                if isSelected || isFocused {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(isFocused ? Color.white : Color.accentColor, lineWidth: 3)
                        .padding(-5)
                }
            }
            .opacity(isSelected || isFocused ? 1 : 0.8)
            .scaleEffect(isFocused ? 1.12 : (configuration.isPressed ? 0.93 : 1))
            .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 10, y: 6)
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

/// Films you own on Apple: the Apple logo on gold, so it can't be mistaken for Apple TV+ (black).
struct AppleOwnedLogo: View {
    var size: CGFloat

    static let gold = LinearGradient(
        colors: [Color(red: 0.96, green: 0.80, blue: 0.42), Color(red: 0.74, green: 0.53, blue: 0.16)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(Self.gold)
            .overlay {
                Image(systemName: "applelogo")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: size * 0.03)
                    .padding(size * 0.22)
            }
            .frame(width: size, height: size)
            .accessibilityLabel("Owned on Apple")
    }
}

/// "3D" in red and cyan on a dark tile, in the corner of 3D films, styled like the Jellyfin and Apple logos.
struct ThreeDLogo: View {
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(white: 0.2), Color(white: 0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            .overlay {
                ZStack {
                    label.foregroundStyle(Color(red: 1, green: 0.2, blue: 0.25)).offset(x: -size * 0.04)
                    label.foregroundStyle(Color(red: 0.1, green: 0.9, blue: 1)).offset(x: size * 0.04)
                    label.foregroundStyle(.white)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .strokeBorder(.white.opacity(0.25), lineWidth: max(size * 0.03, 0.5))
            )
            .frame(width: size, height: size)
            .accessibilityLabel("3D")
    }

    private var label: some View {
        Text("3D").font(.system(size: size * 0.46, weight: .black, design: .rounded))
    }
}

/// The 3D logo placed in a poster's corner.
struct ThreeDBadge: View {
    var body: some View {
        ThreeDLogo(size: LogoMetrics.small * 1.15)
            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
            .padding(6)
    }
}

/// Jellyfin logo in the corner of streaming titles you already have in Jellyfin.
struct InLibraryBadge: View {
    var body: some View {
        JellyfinLogo(size: LogoMetrics.small * 1.15)
            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
            .padding(6)
            .accessibilityLabel("In your Jellyfin library")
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

// MARK: Library switch

/// What a Movies or TV Shows library is showing: your Jellyfin files, or a streaming service's catalogue.
enum LibrarySource: Hashable {
    case jellyfin
    /// Films bought on Apple, played in the Apple TV app.
    case appleOwned
    case service(StreamingService)
}

/// Jellyfin plus a logo for each streaming service, at the top of Movies and TV Shows.
struct LibrarySourceSwitch: View {
    let services: [StreamingService]
    var showAppleOwned = false
    @Binding var selection: LibrarySource
    /// Inset at each end; zero when it sits in a row beside the page title.
    var horizontalPadding: CGFloat = 16

    /// Room at each end of the row for the first and last logo's selection ring.
    private var contentInset: CGFloat { max(horizontalPadding, 8) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: LogoMetrics.picker * 0.35) {
                Button {
                    selection = .jellyfin
                } label: {
                    JellyfinLogo(size: LogoMetrics.picker)
                }
                .buttonStyle(LogoButtonStyle(isSelected: selection == .jellyfin, cornerRadius: LogoMetrics.picker * 0.22))

                if showAppleOwned {
                    Button {
                        selection = .appleOwned
                    } label: {
                        AppleOwnedLogo(size: LogoMetrics.picker)
                    }
                    .buttonStyle(LogoButtonStyle(isSelected: selection == .appleOwned, cornerRadius: LogoMetrics.picker * 0.22))
                }

                if !services.isEmpty {
                    Divider().frame(height: LogoMetrics.picker * 0.6)
                }

                ForEach(services) { service in
                    Button {
                        selection = .service(service)
                    } label: {
                        ServiceLogo(service: service, size: LogoMetrics.picker)
                    }
                    .buttonStyle(LogoButtonStyle(isSelected: selection == .service(service), cornerRadius: LogoMetrics.picker * 0.22))
                }
            }
            .padding(.horizontal, contentInset)
            .padding(.vertical, 12)
        }
        // The selection ring sits 5pt outside each logo, so the row always keeps room for it inside the
        // scroll view; a negative pad gives that room back so the logos stay where the layout puts them.
        .padding(.horizontal, horizontalPadding - contentInset)
        #if os(tvOS)
        .scrollClipDisabled()
        #endif
    }
}

// MARK: Opening a service's app

/// The service's logo as a button that opens its app at the title, or as close as the platform allows.
struct OpenInServiceButton: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.openURL) private var openURL
    let service: StreamingService
    let kind: TMDBTitle.Kind
    let tmdbID: Int
    let title: String
    var size: CGFloat = LogoMetrics.button
    /// Shows the gold "owned on Apple" logo; the film opens in the Apple TV app like Apple TV+ titles do.
    var ownedOnApple = false
    /// A big Play button, like the one on Jellyfin pages, instead of the logo.
    var asPlayButton = false

    @State private var isOpening = false
    @State private var showFailure = false

    var body: some View {
        Group {
            if asPlayButton {
                Button {
                    Task { await open() }
                } label: {
                    Label(ownedOnApple ? "Play in Apple TV" : "Play in \(service.name)", systemImage: "play.fill")
                        .frame(minWidth: 120)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    Task { await open() }
                } label: {
                    Group {
                        if ownedOnApple {
                            AppleOwnedLogo(size: size)
                        } else {
                            ServiceLogo(service: service, size: size)
                        }
                    }
                    .overlay {
                        if isOpening {
                            ProgressView().tint(.white)
                        }
                    }
                }
                .buttonStyle(LogoButtonStyle(cornerRadius: size * 0.22))
            }
        }
        .disabled(isOpening)
        .accessibilityLabel(ownedOnApple ? "Play your copy in the Apple TV app" : "Open in \(service.name)")
        .alert("Couldn't open \(appName)", isPresented: $showFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(appName) doesn't seem to be installed on this device.")
        }
    }

    private var appName: String { ownedOnApple ? "the Apple TV app" : service.name }

    private func open() async {
        isOpening = true
        defer { isOpening = false }
        let serviceID = await library.streaming.serviceID(service, kind: kind, tmdbID: tmdbID)
        let urls = ServiceLinks.candidates(service, kind: kind, serviceID: serviceID, title: title, region: library.streaming.settings.region)
        for url in urls {
            if await tryOpen(url) { return }
        }
        showFailure = true
    }

    private func tryOpen(_ url: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            openURL(url) { accepted in continuation.resume(returning: accepted) }
        }
    }
}

/// "Available on": the Jellyfin logo (it's in your library), then a logo button for each service the title is on.
struct WatchOnRow: View {
    let services: [StreamingService]
    var ownedOnApple = false
    let kind: TMDBTitle.Kind
    let tmdbID: Int
    let title: String

    var body: some View {
        if !services.isEmpty || ownedOnApple {
            VStack(alignment: .leading, spacing: 10) {
                Text("Available on")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: LogoMetrics.button * 0.3) {
                        JellyfinLogo(size: LogoMetrics.button)
                            .accessibilityLabel("In your Jellyfin library")
                        if ownedOnApple {
                            OpenInServiceButton(service: .appleTV, kind: kind, tmdbID: tmdbID, title: title, ownedOnApple: true)
                        }
                        ForEach(services) { service in
                            OpenInServiceButton(service: service, kind: kind, tmdbID: tmdbID, title: title)
                        }
                    }
                    .padding(6)
                }
                #if os(tvOS)
                .scrollClipDisabled()
                #endif
                JustWatchCredit()
            }
        }
    }
}

/// Streaming logos on a Jellyfin film or show page, for the services it's also on.
struct StreamingAvailabilityRow: View {
    @Environment(LibraryModel.self) private var library
    let item: BaseItemDto

    @State private var match: (kind: TMDBTitle.Kind, tmdbID: Int, services: [StreamingService], ownedOnApple: Bool)?

    var body: some View {
        Group {
            if let match {
                WatchOnRow(services: match.services, ownedOnApple: match.ownedOnApple, kind: match.kind, tmdbID: match.tmdbID, title: item.name ?? "")
            }
        }
        .task(id: lookupKey) { await load() }
    }

    /// Changes when the full item (with provider IDs) arrives, or the settings change.
    private var lookupKey: String {
        [item.id, item.providerID("Tmdb"), item.providerID("Imdb"), library.streaming.settings.region,
         library.streaming.services.map(\.rawValue).joined(separator: ","), String(library.streaming.apple.matchedCount)]
            .map { $0 ?? "-" }
            .joined(separator: "|")
    }

    private func load() async {
        guard let result = await library.streaming.availability(for: item) else {
            match = nil
            return
        }
        let services = result.availability.services.filter { library.streaming.services.contains($0) }
        let owned = result.kind == .movie && library.streaming.apple.isOwned(tmdbID: result.tmdbID)
        match = services.isEmpty && !owned ? nil : (result.kind, result.tmdbID, services, owned)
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
                .overlay(alignment: .topLeading) {
                    if library.streaming.apple.isOwned(title) {
                        AppleOwnedLogo(size: LogoMetrics.small * 1.15)
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
                            .padding(6)
                    }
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

/// Opens the Jellyfin page when you have the title, otherwise the streaming title page.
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
    let service: StreamingService
    let title: String
    let titles: [TMDBTitle]

    var body: some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ServiceLogo(service: service, size: LogoMetrics.small * 1.3)
                    Text(title).font(.title3.bold())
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

/// A service's side of the library switch in Movies and TV Shows: its catalogue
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
    @AppStorage("streaming-period") private var period: ReleasePeriod = .any
    /// 0 means all genres. Film and TV genres differ, so each kind remembers its own.
    @AppStorage private var genreID: Int
    @State private var genres: [TMDBGenre] = []
    @Environment(PageScroller.self) private var pageScroller: PageScroller?

    init(service: StreamingService, kind: TMDBTitle.Kind) {
        self.service = service
        self.kind = kind
        _genreID = AppStorage(wrappedValue: 0, "streaming-genre-\(kind.rawValue)")
    }

    private var genreTitle: String {
        genres.first { $0.id == genreID }?.name ?? "All Genres"
    }

    private var shown: [TMDBTitle] {
        hideOwned ? titles.filter { !library.isOwned($0) } : titles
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
        .pageScrolling(pageScroller)
        .task(id: "\(sort.rawValue)|\(genreID)|\(period.rawValue)|\(library.streaming.settings.region)") { await reload() }
        .task {
            genres = await library.streaming.genres(kind: kind)
            await library.loadTMDBIndex(kind)
            await library.streaming.matchAppleLibrary()
        }
        .onChange(of: hideOwned) {
            // Hiding owned titles can leave the screen short; fetch more to fill it.
            if hideOwned, shown.count < 20 { Task { await loadPage() } }
        }
    }

    private var controls: some View {
        ScrollView(.horizontal, showsIndicators: false) { controlButtons }
        #if os(tvOS)
            .scrollClipDisabled()
        #endif
    }

    private var controlButtons: some View {
        HStack(spacing: 20) {
            Menu {
                Picker("Sort by", selection: $sort) {
                    ForEach(StreamingSort.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label(sort.title, systemImage: "arrow.up.arrow.down")
            }
            Menu {
                Picker("Genre", selection: $genreID) {
                    Text("All Genres").tag(0)
                    ForEach(genres) { Text($0.name).tag($0.id) }
                }
            } label: {
                Label(genreTitle, systemImage: "theatermasks")
            }
            Menu {
                Picker("Released", selection: $period) {
                    ForEach(ReleasePeriod.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label(period.title, systemImage: "calendar")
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
            let result = try await library.streaming.discover(
                service,
                kind: kind,
                sort: sort,
                genreID: genreID == 0 ? nil : genreID,
                period: period,
                page: page + 1
            )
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

/// Page for a title that isn't in the Jellyfin library, such as a film owned on Apple,
/// laid out like a Jellyfin film page: full backdrop coloured from the artwork, logo, facts,
/// a Play button for films you own on Apple, the services it's on, then cast and crew.
struct StreamingTitleView: View {
    @Environment(LibraryModel.self) private var library
    let title: TMDBTitle
    @State private var services: [StreamingService]?
    @State private var details: TMDBDetails?

    private var owned: Bool { library.streaming.apple.isOwned(title) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DetailMetrics.sectionSpacing) {
                DetailHeroLayout(
                    backdropURL: title.backdropURL ?? details?.backdropURL ?? title.posterURL(width: 780),
                    facts: facts,
                    tagline: details?.tagline,
                    overview: title.overview.flatMap { $0.isEmpty ? nil : $0 } ?? details?.overview,
                    genres: details?.genres ?? [],
                    title: {
                        LogoOrTitle(url: details?.logoURL, title: title.title, font: .largeTitle.bold(), scale: 1)
                    },
                    actions: { actions }
                )

                TMDBPeopleSections(cast: details?.cast ?? [], crew: details?.crew ?? [])
            }
            .padding(.bottom, 60)
        }
        .ignoresSafeArea(edges: .top)
        .artworkThemed(imageURL: themeImageURL)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            async let detailsLoad = library.streaming.details(for: title)
            let availability = await library.streaming.availability(kind: title.kind, tmdbID: title.tmdbID)
            services = (availability?.services ?? []).filter { library.streaming.services.contains($0) }
            details = await detailsLoad
        }
    }

    /// A small copy of the backdrop, enough to pick the page colour from.
    private var themeImageURL: URL? {
        (title.backdropPath ?? title.posterPath).flatMap { URL(string: "https://image.tmdb.org/t/p/w300\($0)") }
    }

    @ViewBuilder private var actions: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                if owned {
                    OpenInServiceButton(service: .appleTV, kind: title.kind, tmdbID: title.tmdbID, title: title.title,
                                        ownedOnApple: true, asPlayButton: true)
                }
                TrailerButtonLoader(load: { await TrailerFinder.trailer(kind: title.kind, tmdbID: title.tmdbID, library: library) },
                                    id: title.id)
                if owned, let minutes = details?.runtimeMinutes {
                    RunningTime(total: Double(minutes * 60))
                }
            }

            Text(owned ? "Not in your Jellyfin library · owned on Apple" : "Not in your Jellyfin library")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if let services {
                if services.isEmpty && !owned {
                    Text("Not on any of your streaming services right now.")
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Available on")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: LogoMetrics.button * 0.3) {
                                if owned {
                                    OpenInServiceButton(service: .appleTV, kind: title.kind, tmdbID: title.tmdbID, title: title.title, ownedOnApple: true)
                                }
                                ForEach(services) { service in
                                    OpenInServiceButton(service: service, kind: title.kind, tmdbID: title.tmdbID, title: title.title)
                                }
                            }
                            .padding(6)
                        }
                        #if os(tvOS)
                        .scrollClipDisabled()
                        #endif
                        JustWatchCredit()
                    }
                }
            } else {
                ProgressView()
            }
        }
    }

    /// "1987 · 18 · 1h 34m · ★ 6.9", like the Jellyfin pages.
    private var facts: String {
        [
            title.year,
            details?.certificate,
            details?.runtimeMinutes.map { $0 >= 60 ? "\($0 / 60)h \($0 % 60)m" : "\($0)m" },
            title.rating.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil },
            title.kind == .movie ? nil : "TV Show",
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}

/// Cast and crew rows for a TMDB title, styled like the Jellyfin ones. Tapping someone opens
/// their page, matched to the same person in Jellyfin by name when they're there.
struct TMDBPeopleSections: View {
    let cast: [TMDBDetails.Person]
    let crew: [TMDBDetails.Person]

    var body: some View {
        if !cast.isEmpty {
            DetailSection(title: "Cast") { TMDBPeopleRow(people: cast) }
        }
        if !crew.isEmpty {
            DetailSection(title: "Crew") { TMDBPeopleRow(people: crew) }
        }
    }
}

private struct TMDBPeopleRow: View {
    let people: [TMDBDetails.Person]

    #if os(tvOS)
    private let size: CGFloat = 170
    #else
    private let size: CGFloat = 92
    #endif

    var body: some View {
        DetailRow {
            LazyHStack(alignment: .top, spacing: CardMetrics.rowSpacing) {
                ForEach(people) { person in
                    NavigationLink(value: stub(for: person)) {
                        VStack(spacing: 6) {
                            PersonPhoto(url: person.photoURL, size: size)
                            Text(person.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            if let role = person.role {
                                Text(role)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .frame(width: size + 20)
                        .contentShape(Rectangle())
                    }
                    .cardButtonStyle()
                }
            }
        }
    }

    /// A Jellyfin-style person with just a name and TMDB ID; the person page finds the rest.
    private func stub(for person: TMDBDetails.Person) -> BaseItemDto {
        var item = BaseItemDto()
        item.name = person.name
        item.type = .person
        item.providerIDs = ["Tmdb": String(person.tmdbID)]
        return item
    }
}
