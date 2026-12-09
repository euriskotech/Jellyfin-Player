import JellyfinAPI
import SwiftUI

/// Picture and sound tags for one version of a film or episode: "4K", "Dolby Vision", "Dolby Atmos", "5.1"…
enum MediaBadges {
    /// Tags for a version: its video stream sets the picture tags, the chosen audio track the sound tags.
    static func badges(source: MediaSourceInfo?, streams: [MediaStream], audioIndex: Int?) -> [String] {
        let video = streams.first { $0.type == .video }
        let audioStreams = streams.filter { $0.type == .audio }
        let audio = audioStreams.first { $0.index == audioIndex }
            ?? audioStreams.first { $0.isDefault == true }
            ?? audioStreams.first
        let subtitles = streams.filter { $0.type == .subtitle }

        var badges: [String] = []
        if let video {
            if let resolution = resolution(video) { badges.append(resolution) }
            if let range = dynamicRange(video) { badges.append(range) }
        }
        if source?.video3DFormat != nil { badges.append("3D") }
        if let audio {
            if let format = audioFormat(audio) { badges.append(format) }
            if let channels = channels(audio) { badges.append(channels) }
        }
        if subtitles.contains(where: { $0.isHearingImpaired == true }) {
            badges.append("SDH")
        } else if !subtitles.isEmpty {
            badges.append("CC")
        }
        return badges
    }

    /// Tags most of a season's episodes share, so a show page shows what to expect.
    static func common(to episodes: [BaseItemDto]) -> [String] {
        let perEpisode = episodes.compactMap { episode -> [String]? in
            let source = episode.mediaSources?.first
            let streams = source?.mediaStreams ?? episode.mediaStreams ?? []
            return streams.isEmpty ? nil : badges(source: source, streams: streams, audioIndex: nil)
        }
        guard !perEpisode.isEmpty else { return [] }
        var counts: [String: Int] = [:]
        var order: [String] = []
        for tags in perEpisode {
            for tag in tags {
                if counts[tag] == nil { order.append(tag) }
                counts[tag, default: 0] += 1
            }
        }
        return order.filter { (counts[$0] ?? 0) * 2 >= perEpisode.count }
    }

    private static func resolution(_ video: MediaStream) -> String? {
        let width = video.width ?? 0
        let height = video.height ?? 0
        guard width > 0 || height > 0 else { return nil }
        // Width first, since films are often letterboxed (a 4K scope film can be 3840 x 1600).
        if width >= 3200 || height >= 2000 { return "4K" }
        if width >= 1800 || height >= 1000 { return "1080p" }
        if width >= 1200 || height >= 700 { return "720p" }
        return "SD"
    }

    private static func dynamicRange(_ video: MediaStream) -> String? {
        switch video.videoRangeType {
        case .dovi, .doviWithHDR10, .doviWithHLG, .doviWithSDR, .doviWithEL, .doviWithHDR10Plus, .doviWithELHDR10Plus:
            return "Dolby Vision"
        case .hdr10Plus: return "HDR10+"
        case .hdr10: return "HDR10"
        case .hlg: return "HLG"
        default:
            return video.videoRange == .hdr ? "HDR" : nil
        }
    }

    private static func audioFormat(_ audio: MediaStream) -> String? {
        let text = [audio.profile, audio.displayTitle, audio.title].compactMap { $0 }.joined(separator: " ").lowercased()
        if audio.audioSpatialFormat == .dolbyAtmos || text.contains("atmos") { return "Dolby Atmos" }
        if audio.audioSpatialFormat == .dtsx || text.contains("dts:x") || text.contains("dts-x") { return "DTS:X" }
        switch audio.codec?.lowercased() {
        case "truehd": return "Dolby TrueHD"
        case "eac3": return "Dolby Digital+"
        case "ac3": return "Dolby Digital"
        case "dts", "dca":
            if text.contains("ma") || text.contains("master") { return "DTS-HD MA" }
            return "DTS"
        case "flac": return "FLAC"
        default: return nil
        }
    }

    private static func channels(_ audio: MediaStream) -> String? {
        switch audio.channels {
        case let count? where count >= 8: return "7.1"
        case 6, 7: return "5.1"
        case 2: return "Stereo"
        case 1: return "Mono"
        default: return nil
        }
    }
}

/// Lets the play section (or a show page) hand its tags up to the page header, which places them.
struct MediaBadgesKey: PreferenceKey {
    static let defaultValue: [String] = []
    static func reduce(value: inout [String], nextValue: () -> [String]) {
        let next = nextValue()
        if !next.isEmpty { value = next }
    }
}

extension VerticalAlignment {
    /// Lines the tags up with the top of the play buttons.
    private enum MediaBadgesAlignment: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.top] }
    }

    static let mediaBadges = VerticalAlignment(MediaBadgesAlignment.self)
}

/// The tags as outlined capsules, wrapping onto more lines when there are many.
struct MediaBadgeRow: View {
    let badges: [String]
    var alignment: HorizontalAlignment = .leading

    #if os(tvOS)
    private let font = Font.callout.weight(.semibold)
    private let maxWidth: CGFloat = 520
    #else
    private let font = Font.caption.weight(.bold)
    private let maxWidth: CGFloat = 340
    #endif

    var body: some View {
        FlowLayout(alignment: alignment, spacing: 8, idealWidth: maxWidth) {
            ForEach(badges, id: \.self) { badge in
                Text(badge)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(.white.opacity(0.9))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.55), lineWidth: 1.2))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lays views out left to right, wrapping onto new lines, each line aligned leading or trailing.
struct FlowLayout: Layout {
    var alignment: HorizontalAlignment = .leading
    var spacing: CGFloat = 8
    /// Width to wrap at when the parent doesn't offer one.
    var idealWidth: CGFloat = 340

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? idealWidth)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = alignment == .trailing ? bounds.maxX - row.width : bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
