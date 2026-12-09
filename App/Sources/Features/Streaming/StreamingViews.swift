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

// MARK: Library switch

/// What a Movies or TV Shows library is showing: your Jellyfin files, or a streaming service's catalogue.
enum LibrarySource: Hashable {
    case jellyfin
    case service(StreamingService)
}

/// Jellyfin plus a logo for each streaming service, at the top of Movies and TV Shows.
struct LibrarySourceSwitch: View {
    let services: [StreamingService]
    @Binding var selection: LibrarySource

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: LogoMetrics.picker * 0.35) {
                Button {
                    selection = .jellyfin
                } label: {
                    Text("Jellyfin")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .frame(height: LogoMetrics.picker)
                        .background(Color.secondary.opacity(0.25), in: RoundedRectangle(cornerRadius: LogoMetrics.picker * 0.22, style: .continuous))
                }
                .buttonStyle(LogoButtonStyle(isSelected: selection == .jellyfin, cornerRadius: LogoMetrics.picker * 0.22))

                ForEach(services) { service in
                    Button {
                        selection = .service(service)
                    } label: {
                        ServiceLogo(service: service, size: LogoMetrics.picker)
                    }
                    .buttonStyle(LogoButtonStyle(isSelected: selection == .service(service), cornerRadius: LogoMetrics.picker * 0.22))
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
        }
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

    @State private var isOpening = false
    @State private var showFailure = false

    var body: some View {
        Button {
            Task { await open() }
        } label: {
            ServiceLogo(service: service, size: size)
                .overlay {
                    if isOpening {
                        ProgressView().tint(.white)
                    }
                }
        }
        .buttonStyle(LogoButtonStyle(cornerRadius: size * 0.22))
        .disabled(isOpening)
        .accessibilityLabel("Open in \(service.name)")
        .alert("Couldn't open \(service.name)", isPresented: $showFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(service.name) doesn't seem to be installed on this device.")
        }
    }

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

/// "Watch on" and a logo button for each service the title is on.
struct WatchOnRow: View {
    let services: [StreamingService]
    let kind: TMDBTitle.Kind
    let tmdbID: Int
    let title: String

    var body: some View {
        if !services.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Also streaming on")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: LogoMetrics.button * 0.3) {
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

    @State private var match: (kind: TMDBTitle.Kind, tmdbID: Int, services: [StreamingService])?

    var body: some View {
        Group {
            if let match {
                WatchOnRow(services: match.services, kind: match.kind, tmdbID: match.tmdbID, title: item.name ?? "")
            }
        }
        .task(id: lookupKey) { await load() }
    }

    /// Changes when the full item (with provider IDs) arrives, or the settings change.
    private var lookupKey: String {
        [item.id, item.providerID("Tmdb"), item.providerID("Imdb"), library.streaming.settings.region,
         library.streaming.services.map(\.rawValue).joined(separator: ",")]
            .map { $0 ?? "-" }
            .joined(separator: "|")
    }

    private func load() async {
        guard let result = await library.streaming.availability(for: item) else {
            match = nil
            return
        }
        let services = result.availability.services.filter { library.streaming.services.contains($0) }
        match = services.isEmpty ? nil : (result.kind, result.tmdbID, services)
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

/// Page for a streaming title that isn't in the Jellyfin library.
struct StreamingTitleView: View {
    @Environment(LibraryModel.self) private var library
    let title: TMDBTitle
    @State private var services: [StreamingService]?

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
                    Text("Not in your Jellyfin library")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let overview = title.overview, !overview.isEmpty {
                        Text(overview)
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(maxWidth: DetailMetrics.textMaxWidth, alignment: .leading)
                    }
                    if let services {
                        if services.isEmpty {
                            Text("Not on any of your streaming services right now.")
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Watch on")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                HStack(spacing: LogoMetrics.button * 0.3) {
                                    ForEach(services) { service in
                                        OpenInServiceButton(service: service, kind: title.kind, tmdbID: title.tmdbID, title: title.title)
                                    }
                                }
                                .padding(6)
                                JustWatchCredit()
                            }
                        }
                    } else {
                        ProgressView()
                    }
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
        .task {
            let availability = await library.streaming.availability(kind: title.kind, tmdbID: title.tmdbID)
            services = (availability?.services ?? []).filter { library.streaming.services.contains($0) }
        }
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
