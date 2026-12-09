import JellyfinAPI
import SwiftUI

enum DetailMetrics {
    #if os(tvOS)
    static let margin: CGFloat = 20
    static let sectionSpacing: CGFloat = 50
    static let textMaxWidth: CGFloat = 1100
    /// Share of the screen the backdrop fills, and where the title starts.
    static let imageFraction: CGFloat = 1
    static let textStartFraction: CGFloat = 0.42
    static let logoSize = CGSize(width: 640, height: 200)
    #else
    static let margin: CGFloat = 24
    static let sectionSpacing: CGFloat = 30
    static let textMaxWidth: CGFloat = 720
    static let imageFraction: CGFloat = 0.62
    static let textStartFraction: CGFloat = 0.36
    static let logoSize = CGSize(width: 420, height: 130)
    #endif
}

/// The hero for a Jellyfin film or episode page.
struct DetailHero<Actions: View>: View {
    @Environment(LibraryModel.self) private var library
    let item: BaseItemDto
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        DetailHeroLayout(
            backdropURL: library.client.backdropURL(for: item),
            facts: FactsLine.text(for: item),
            tagline: item.taglines?.first,
            overview: item.overview,
            genres: item.genres ?? [],
            title: { titleBlock },
            actions: actions
        )
    }

    @ViewBuilder private var titleBlock: some View {
        if item.type == .episode {
            VStack(alignment: .leading, spacing: 8) {
                LogoOrTitle(
                    url: library.client.imageURL(itemID: item.parentLogoItemID, type: .logo, tag: item.parentLogoImageTag, maxWidth: 600),
                    title: item.seriesName ?? "",
                    font: .title2.bold(),
                    scale: 0.6
                )
                Text(item.name ?? "Episode")
                    .font(.largeTitle.bold())
                    .lineLimit(2)
            }
        } else {
            LogoOrTitle(url: library.client.logoURL(for: item), title: item.name ?? "Untitled", font: .largeTitle.bold(), scale: 1)
        }
    }
}

/// Full-bleed backdrop that fades into the page colour, with the logo or title,
/// facts and overview laid over it, and the page's buttons underneath.
/// Shared by Jellyfin pages and pages for titles from TMDB (such as films owned on Apple).
struct DetailHeroLayout<Title: View, Actions: View>: View {
    @Environment(\.artworkTheme) private var theme
    let backdropURL: URL?
    let facts: String
    var tagline: String?
    var overview: String?
    var genres: [String] = []
    @ViewBuilder var title: () -> Title
    @ViewBuilder var actions: () -> Actions
    @State private var badges: [String] = []
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    var body: some View {
        ZStack(alignment: .top) {
            RemoteImage(url: backdropURL)
                .containerRelativeFrame(.vertical) { height, _ in height * DetailMetrics.imageFraction }
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay { fades }

            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .containerRelativeFrame(.vertical) { height, _ in height * DetailMetrics.textStartFraction }
                HStack(alignment: .mediaBadges, spacing: 32) {
                    textColumn
                    if badgesOnRight {
                        Spacer(minLength: 0)
                        MediaBadgeRow(badges: badges, alignment: .trailing)
                            .alignmentGuide(.mediaBadges) { $0[.top] }
                            .shadow(color: .black.opacity(0.35), radius: 8)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DetailMetrics.margin)
        }
        .foregroundStyle(.white)
        .onPreferenceChange(MediaBadgesKey.self) { badges = $0 }
    }

    /// Picture and sound tags sit to the right of the buttons when there's room, otherwise under them.
    private var badgesOnRight: Bool {
        guard !badges.isEmpty else { return false }
        #if os(iOS)
        return horizontalSizeClass == .regular
        #else
        return true
        #endif
    }

    private var textColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            title()
            if !facts.isEmpty {
                Text(facts)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let tagline, !tagline.isEmpty {
                Text(tagline).font(.headline).italic()
            }
            if let overview, !overview.isEmpty {
                Text(overview)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(4)
            }
            if !genres.isEmpty {
                Text(genres.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            actions()
                .padding(.top, 6)
            if !badges.isEmpty && !badgesOnRight {
                MediaBadgeRow(badges: badges)
            }
        }
        .frame(maxWidth: DetailMetrics.textMaxWidth, alignment: .leading)
        .shadow(color: .black.opacity(0.35), radius: 8)
    }

    /// Bottom fade into the page colour, plus a side fade so text stays readable over bright artwork.
    private var fades: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: theme.background.opacity(0), location: 0.3),
                    .init(color: theme.background.opacity(0.7), location: 0.7),
                    .init(color: theme.background, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            LinearGradient(
                colors: [theme.background.opacity(0.75), theme.background.opacity(0)],
                startPoint: .leading,
                endPoint: UnitPoint(x: 0.7, y: 0.5)
            )
        }
    }
}

/// The item's logo artwork when it has one, otherwise its name in large type.
struct LogoOrTitle: View {
    let url: URL?
    let title: String
    let font: Font
    let scale: CGFloat

    var body: some View {
        if let url {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: DetailMetrics.logoSize.width * scale,
                               maxHeight: DetailMetrics.logoSize.height * scale,
                               alignment: .leading)
                        .accessibilityLabel(title)
                } else {
                    titleText
                }
            }
        } else {
            titleText
        }
    }

    private var titleText: some View {
        Text(title).font(font).lineLimit(2)
    }
}

/// "2019 · 12A · 2h 4m · ★ 7.8 · 3D"
struct FactsLine: View {
    let item: BaseItemDto

    var body: some View {
        Text(Self.text(for: item))
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    static func text(for item: BaseItemDto) -> String {
        [
            item.type == .episode ? item.seasonEpisodeText : item.productionYear.map(String.init),
            item.officialRating,
            item.runtimeText,
            item.communityRating.map { String(format: "★ %.1f", $0) },
            item.is3D ? "3D" : nil,
            item.isPlayed ? "Watched" : nil,
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}

private extension BaseItemDto {
    /// "S2 · E5"
    var seasonEpisodeText: String? {
        let parts = [parentIndexNumber.map { "S\($0)" }, indexNumber.map { "E\($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
