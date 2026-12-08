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

/// A "Cast" row in billing order, then a "Crew" row starting with the director.
struct PeopleSections: View {
    let people: [BaseItemPerson]

    private var cast: [BaseItemPerson] { people.filter(\.isCast) }

    /// Crew ordered director, writer, producer, then everyone else; someone with several jobs appears once.
    private var crew: [BaseItemPerson] {
        let rank = { (person: BaseItemPerson) -> Int in
            switch person.kindKey {
            case "director": 0
            case "writer": 1
            case "producer": 2
            case "composer": 3
            default: 4
            }
        }
        let sorted = people.enumerated()
            .filter { !$0.element.isCast }
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
        var merged: [BaseItemPerson] = []
        for person in sorted {
            if let id = person.id, let index = merged.firstIndex(where: { $0.id == id }) {
                let existing = merged[index].roleText ?? ""
                if let job = person.roleText, !existing.contains(job) {
                    merged[index].role = existing.isEmpty ? job : "\(existing), \(job)"
                }
            } else {
                var copy = person
                copy.role = person.roleText
                merged.append(copy)
            }
        }
        return merged
    }

    var body: some View {
        if !cast.isEmpty {
            DetailSection(title: "Cast") { PeopleRow(people: cast) }
        }
        if !crew.isEmpty {
            DetailSection(title: "Crew") { PeopleRow(people: crew) }
        }
    }
}

private struct PeopleRow: View {
    let people: [BaseItemPerson]

    var body: some View {
        DetailRow {
            LazyHStack(alignment: .top, spacing: CardMetrics.rowSpacing) {
                ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                    NavigationLink(value: person.navigationStub) {
                        PersonCard(person: person)
                    }
                    .cardButtonStyle()
                    .disabled(person.id == nil)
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
            PersonPhoto(url: library.client.imageURL(itemID: person.id, type: .primary, tag: person.primaryImageTag, maxWidth: 300), size: size)

            Text(person.name ?? "")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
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
        .contentShape(Rectangle())
    }
}

/// Round headshot, or a silhouette when there's no photo.
struct PersonPhoto: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        Group {
            if let url {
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
    }
}

private extension BaseItemPerson {
    /// "actor", "director" and so on, lowercased, whatever form the server sent it in.
    var kindKey: String {
        type.map { String(describing: $0).lowercased() } ?? ""
    }

    var isCast: Bool {
        ["actor", "gueststar", ""].contains(kindKey)
    }

    /// The character for actors, otherwise the job.
    var roleText: String? {
        if isCast { return role.flatMap { $0.isEmpty ? nil : $0 } }
        if let role, !role.isEmpty, role.lowercased() != kindKey { return role }
        let kind = type.map { String(describing: $0) } ?? ""
        return kind.prefix(1).uppercased() + kind.dropFirst()
    }

    /// Enough of the person to open their page and show their photo straight away.
    var navigationStub: BaseItemDto {
        var item = BaseItemDto()
        item.id = id
        item.name = name
        item.type = .person
        if let primaryImageTag {
            item.imageTags = [ImageType.primary.rawValue: primaryImageTag]
        }
        return item
    }
}
