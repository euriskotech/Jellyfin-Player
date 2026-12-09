import JellyfinAPI
import SwiftUI

/// The Random Picks marquee at the top of Home: big backdrop slides of random films and shows from
/// Jellyfin and films owned on Apple, moving on by themselves every few seconds.
/// It holds still while a slide is focused on Apple TV, and the shuffle button deals a new set.
struct RandomPicksCarousel: View {
    let picks: [RandomPick]
    let isLoading: Bool
    let shuffle: () -> Void

    @State private var current: String?
    @FocusState private var focusedID: String?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    private static let interval: Duration = .seconds(7)

    /// How much of the screen width one slide takes, leaving a peek of the next.
    private var slideFraction: CGFloat {
        #if os(tvOS)
        0.7
        #else
        horizontalSizeClass == .regular ? 0.62 : 0.9
        #endif
    }

    var body: some View {
        if !picks.isEmpty || isLoading {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Random Picks").font(.title3.bold())
                    Spacer()
                    Button(action: shuffle) {
                        Label("Shuffle", systemImage: "shuffle")
                            #if os(iOS)
                            .labelStyle(.iconOnly)
                            #endif
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("Shuffle Random Picks")
                }
                .padding(.horizontal)

                if picks.isEmpty {
                    placeholder
                } else {
                    slides
                    dots
                }
            }
        }
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(.quaternary)
            .aspectRatio(16 / 9, contentMode: .fit)
            .containerRelativeFrame(.horizontal) { length, _ in length * slideFraction }
            .overlay { ProgressView() }
            .padding(.horizontal)
    }

    private var slides: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: CardMetrics.rowSpacing) {
                ForEach(picks) { pick in
                    RandomPickLink(pick: pick)
                        .containerRelativeFrame(.horizontal) { length, _ in length * slideFraction }
                        .focused($focusedID, equals: pick.id)
                        .id(pick.id)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal)
            #if os(tvOS)
            .padding(.vertical, 40)
            #endif
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $current, anchor: .leading)
        #if os(tvOS)
        .scrollClipDisabled()
        #endif
        .onAppear { if current == nil { current = picks.first?.id } }
        .onChange(of: picks) { _, newPicks in current = newPicks.first?.id }
        .onChange(of: focusedID) { _, focused in
            if let focused { current = focused }
        }
        // Restarts whenever the slide changes or focus moves, so a swipe or a focused slide resets the clock.
        .task(id: "\(current ?? "")|\(focusedID ?? "")") {
            try? await Task.sleep(for: Self.interval)
            guard !Task.isCancelled, focusedID == nil else { return }
            advance()
        }
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(picks) { pick in
                Circle()
                    .fill(pick.id == current ? Color.primary : Color.secondary.opacity(0.4))
                    .frame(width: 6, height: 6)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func advance() {
        guard picks.count > 1 else { return }
        let index = picks.firstIndex { $0.id == current } ?? 0
        withAnimation(.easeInOut(duration: 0.6)) {
            current = picks[(index + 1) % picks.count].id
        }
    }
}

/// A slide that opens the film or show: its Jellyfin page, or the TMDB page with the Apple play button.
private struct RandomPickLink: View {
    let pick: RandomPick

    var body: some View {
        Group {
            switch pick {
            case let .jellyfin(item):
                NavigationLink(value: item) { RandomPickSlide(pick: pick) }
            case let .apple(title):
                NavigationLink(value: title) { RandomPickSlide(pick: pick) }
            }
        }
        .cardButtonStyle()
    }
}

private struct RandomPickSlide: View {
    @Environment(LibraryModel.self) private var library
    let pick: RandomPick

    private var imageURL: URL? {
        switch pick {
        case let .jellyfin(item): library.client.backdropURL(for: item, maxWidth: 1600) ?? library.client.landscapeURL(for: item, maxWidth: 1600)
        case let .apple(title): title.backdropURL
        }
    }

    private var logoURL: URL? {
        guard case let .jellyfin(item) = pick, item.imageTags?[ImageType.logo.rawValue] != nil else { return nil }
        return library.client.logoURL(for: item)
    }

    private var title: String {
        switch pick {
        case let .jellyfin(item): item.displayTitle
        case let .apple(title): title.title
        }
    }

    private var details: String {
        var parts: [String] = []
        switch pick {
        case let .jellyfin(item):
            parts.append(item.type == .series ? "TV Show" : "Film")
            if let year = item.productionYear { parts.append(String(year)) }
            if let runtime = item.runtimeText, item.type == .movie { parts.append(runtime) }
            if let rating = item.communityRating, rating > 0 { parts.append(String(format: "★ %.1f", rating)) }
        case let .apple(title):
            parts.append("Film")
            if let year = title.year { parts.append(year) }
            if let rating = title.rating, rating > 0 { parts.append(String(format: "★ %.1f", rating)) }
        }
        return parts.joined(separator: " · ")
    }

    private var overview: String? {
        switch pick {
        case let .jellyfin(item): item.overview
        case let .apple(title): title.overview
        }
    }

    var body: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay { RemoteImage(url: imageURL) }
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.25), .black.opacity(0.85)],
                               startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) { caption }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title), \(details)")
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let logoURL {
                AsyncImage(url: logoURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else {
                        titleText
                    }
                }
                .frame(maxWidth: Metrics.logoWidth, maxHeight: Metrics.logoHeight, alignment: .bottomLeading)
            } else {
                titleText
            }
            HStack(spacing: 8) {
                switch pick {
                case .jellyfin: JellyfinLogo(size: Metrics.badge)
                case .apple: AppleOwnedLogo(size: Metrics.badge)
                }
                Text(details)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            #if !os(iOS)
            if let overview {
                Text(overview).font(.caption).lineLimit(2).opacity(0.85)
            }
            #endif
        }
        .foregroundStyle(.white)
        .padding(Metrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titleText: some View {
        Text(title)
            .font(.title2.bold())
            .lineLimit(2)
            .shadow(color: .black.opacity(0.5), radius: 4)
    }

    private enum Metrics {
        #if os(tvOS)
        static let logoWidth: CGFloat = 420
        static let logoHeight: CGFloat = 130
        static let badge: CGFloat = 40
        static let padding: CGFloat = 32
        #else
        static let logoWidth: CGFloat = 220
        static let logoHeight: CGFloat = 70
        static let badge: CGFloat = 22
        static let padding: CGFloat = 16
        #endif
    }
}
