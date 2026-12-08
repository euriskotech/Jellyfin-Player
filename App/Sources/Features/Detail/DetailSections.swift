import JellyfinAPI
import SwiftUI

/// A titled section of a film or show page.
struct DetailSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.bold())
                .padding(.horizontal, DetailMetrics.margin)
            content()
        }
    }
}

/// Code shared by the horizontal rows on detail pages.
private struct DetailRow<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content()
                .padding(.horizontal, DetailMetrics.margin)
                #if os(tvOS)
                .padding(.vertical, 30)
                #endif
        }
        #if os(tvOS)
        .scrollClipDisabled()
        #endif
    }
}

// MARK: Season and version buttons

struct ChipOption: Identifiable, Equatable {
    let id: String
    let title: String
}

/// A row of pill buttons, one selected, used for seasons and film versions.
struct ChipPicker: View {
    let options: [ChipOption]
    @Binding var selection: String?

    var body: some View {
        DetailRow {
            HStack(spacing: 12) {
                ForEach(options) { option in
                    Button(option.title) { selection = option.id }
                        .buttonStyle(ChipButtonStyle(isSelected: option.id == selection))
                }
            }
        }
    }
}

struct ChipButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        ChipLabel(configuration: configuration, isSelected: isSelected)
    }
}

private struct ChipLabel: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            .font(.headline)
            .lineLimit(1)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .foregroundStyle(isSelected ? Color.black : Color.white)
            .background {
                if isSelected {
                    Capsule().fill(.tint)
                } else {
                    Capsule().fill(Color.white.opacity(isFocused ? 0.35 : 0.14))
                }
            }
            .overlay {
                if isFocused { Capsule().strokeBorder(.white.opacity(0.9), lineWidth: 3) }
            }
            .scaleEffect(isFocused ? 1.08 : (configuration.isPressed ? 0.95 : 1))
            .animation(.easeOut(duration: 0.15), value: isFocused)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: Episodes

/// A season's episodes side by side, scrolled to the first one not yet watched.
struct EpisodeStrip: View {
    let episodes: [BaseItemDto]

    var body: some View {
        ScrollViewReader { proxy in
            DetailRow {
                HStack(alignment: .top, spacing: CardMetrics.rowSpacing) {
                    ForEach(episodes) { episode in
                        NavigationLink(value: episode) {
                            EpisodeCard(episode: episode)
                        }
                        .cardButtonStyle()
                        .id(episode.id)
                    }
                }
            }
            .onAppear { scrollToNext(proxy) }
            .onChange(of: episodes.map(\.id)) { scrollToNext(proxy) }
        }
    }

    private func scrollToNext(_ proxy: ScrollViewProxy) {
        guard let index = episodes.firstIndex(where: { !$0.isPlayed }), index > 0 else { return }
        let target: String? = episodes[index].id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            withAnimation { proxy.scrollTo(target, anchor: .leading) }
        }
    }
}

private struct EpisodeCard: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.cardScale) private var scale
    let episode: BaseItemDto

    #if os(tvOS)
    private var width: CGFloat { 440 * scale }
    #else
    private var width: CGFloat { 280 * scale }
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(url: library.client.landscapeURL(for: episode))
                .frame(width: width, height: width * 9 / 16)
                .overlay(alignment: .topTrailing) {
                    if episode.isPlayed { WatchedBadge() }
                }
                .overlay(alignment: .bottom) {
                    if let progress = episode.progress, !episode.isPlayed { ProgressBar(value: progress) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))

            Text("\(episode.indexNumber.map { "\($0). " } ?? "")\(episode.name ?? "Episode")")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let runtime = episode.runtimeText {
                Text(runtime).font(.caption).foregroundStyle(.secondary)
            }
            Text(episode.overview ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3, reservesSpace: true)
                .multilineTextAlignment(.leading)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: Extras

/// Trailers, featurettes and other extras.
struct ExtrasRow: View {
    let extras: [BaseItemDto]

    var body: some View {
        DetailRow {
            HStack(alignment: .top, spacing: CardMetrics.rowSpacing) {
                ForEach(extras) { extra in
                    NavigationLink(value: extra) {
                        ExtraCard(item: extra)
                    }
                    .cardButtonStyle()
                }
            }
        }
    }
}

private struct ExtraCard: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.cardScale) private var scale
    let item: BaseItemDto

    #if os(tvOS)
    private var width: CGFloat { 360 * scale }
    #else
    private var width: CGFloat { 220 * scale }
    #endif

    private var imageURL: URL? {
        library.client.imageURL(itemID: item.id, type: .primary, tag: item.imageTags?[ImageType.primary.rawValue], maxWidth: 600)
            ?? library.client.landscapeURL(for: item)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(url: imageURL)
                .frame(width: width, height: width * 9 / 16)
                .overlay {
                    Image(systemName: "play.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.white.opacity(0.85))
                        .shadow(radius: 6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(item.name ?? "Extra")
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let runtime = item.runtimeText {
                Text(runtime).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: Cast and crew

/// Actors first, in billing order, then directors, writers and the rest of the crew.
struct CastRow: View {
    let people: [BaseItemPerson]

    private var ordered: [BaseItemPerson] {
        let rank = { (person: BaseItemPerson) -> Int in
            switch person.kindKey {
            case "actor", "gueststar": 0
            case "director": 1
            case "writer": 2
            case "producer": 3
            default: 4
            }
        }
        return people.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    var body: some View {
        DetailRow {
            LazyHStack(alignment: .top, spacing: CardMetrics.rowSpacing) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { _, person in
                    #if os(tvOS)
                    // Focusable so the row can be scrolled with the remote.
                    Button {} label: { PersonCard(person: person) }
                        .buttonStyle(.borderless)
                    #else
                    PersonCard(person: person)
                    #endif
                }
            }
        }
    }
}

private struct PersonCard: View {
    @Environment(LibraryModel.self) private var library
    let person: BaseItemPerson

    #if os(tvOS)
    private let size: CGFloat = 170
    #else
    private let size: CGFloat = 92
    #endif

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let url = library.client.imageURL(itemID: person.id, type: .primary, tag: person.primaryImageTag, maxWidth: 300) {
                    RemoteImage(url: url)
                } else {
                    ZStack {
                        Color.white.opacity(0.12)
                        Image(systemName: "person.fill")
                            .font(.system(size: size * 0.4))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())

            Text(person.name ?? "")
                .font(.caption.weight(.semibold))
                .lineLimit(2)
            if let role = person.roleText {
                Text(role)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .multilineTextAlignment(.center)
        .frame(width: size + 20)
    }
}

private extension BaseItemPerson {
    /// "actor", "director" and so on, lowercased, whatever form the server sent it in.
    var kindKey: String {
        type.map { String(describing: $0).lowercased() } ?? ""
    }

    /// The character for actors, otherwise the job.
    var roleText: String? {
        switch kindKey {
        case "actor", "gueststar":
            return role.flatMap { $0.isEmpty ? nil : $0 }
        case "":
            return role
        default:
            if let role, !role.isEmpty, role.lowercased() != kindKey { return role }
            let kind = String(describing: type.map { String(describing: $0) } ?? "")
            return kind.prefix(1).uppercased() + kind.dropFirst()
        }
    }
}
