import JellyfinAPI
import SwiftUI

/// Play / Resume buttons with audio and subtitle pickers, pre-set from the user's defaults.
struct PlaySection: View {
    @Environment(LibraryModel.self) private var library
    let item: BaseItemDto
    /// Which version to play when the film has several. Nil plays the first.
    var mediaSourceID: String?
    /// The film's trailer, shown as a button beside Play.
    var trailer: Trailer?
    /// Called after the player closes, so the page can refresh its resume point and watched state.
    var onPlaybackFinished: () async -> Void = {}

    @State private var selection = TrackSelection()
    @State private var isStarting = false
    @State private var errorMessage: String?

    private var streams: [MediaStream] {
        let source = item.mediaSources?.first(where: { $0.id == mediaSourceID }) ?? item.mediaSources?.first
        return source?.mediaStreams ?? item.mediaStreams ?? []
    }

    private var audioStreams: [MediaStream] { streams.filter { $0.type == .audio } }
    private var subtitleStreams: [MediaStream] { streams.filter { $0.type == .subtitle } }

    private var resumeMinutes: Int? {
        guard let ticks = item.userData?.playbackPositionTicks, ticks > 0, !item.isPlayed else { return nil }
        return ticks / 600_000_000
    }

    private var selectedSource: MediaSourceInfo? {
        item.mediaSources?.first(where: { $0.id == mediaSourceID }) ?? item.mediaSources?.first
    }

    /// Running time of the chosen version, falling back to the item's.
    private var runTimeSeconds: Double? {
        guard let ticks = selectedSource?.runTimeTicks ?? item.runTimeTicks, ticks > 0 else { return nil }
        return Double(ticks) / 10_000_000
    }

    private var audioLabel: String {
        audioStreams.first { $0.index == selection.audioIndex }?.trackLabel ?? audioStreams.first?.trackLabel ?? "Default"
    }

    /// "4K", "Dolby Vision", "Dolby Atmos"… for the chosen version and audio track.
    private var badges: [String] {
        MediaBadges.badges(source: selectedSource, streams: streams, audioIndex: selection.audioIndex)
    }

    private var subtitleLabel: String {
        subtitleStreams.first { $0.index == selection.subtitleIndex }?.trackLabel ?? "Off"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                if let minutes = resumeMinutes {
                    Button { play(fromBeginning: false) } label: {
                        Label("Resume from \(Self.format(minutes: minutes))", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button { play(fromBeginning: true) } label: {
                        Label("Start Over", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button { play(fromBeginning: true) } label: {
                        Label("Play", systemImage: "play.fill").frame(minWidth: 120)
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let trailer {
                    TrailerButton(trailer: trailer)
                }
                if isStarting {
                    ProgressView()
                } else if let runTimeSeconds {
                    RunningTime(total: runTimeSeconds, watched: resumeMinutes.map { Double($0 * 60) })
                }
            }
            .disabled(isStarting)

            if !audioStreams.isEmpty || !subtitleStreams.isEmpty {
                HStack(alignment: .top, spacing: 14) {
                    if !audioStreams.isEmpty {
                        TrackMenu(title: "Audio", systemImage: "speaker.wave.2.fill", value: audioLabel) {
                            Picker("Audio", selection: $selection.audioIndex) {
                                ForEach(audioStreams, id: \.index) { stream in
                                    Text(stream.trackLabel).tag(stream.index)
                                }
                            }
                            .pickerStyle(.inline)
                        }
                        .disabled(audioStreams.count < 2)
                    }
                    if !subtitleStreams.isEmpty {
                        TrackMenu(title: "Subtitles", systemImage: "captions.bubble.fill", value: subtitleLabel) {
                            Picker("Subtitles", selection: $selection.subtitleIndex) {
                                Text("Off").tag(Int?.none)
                                ForEach(subtitleStreams, id: \.index) { stream in
                                    Text(stream.trackLabel).tag(stream.index)
                                }
                            }
                            .pickerStyle(.inline)
                        }
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red)
            }
        }
        .alignmentGuide(.mediaBadges) { $0[.top] }
        .preference(key: MediaBadgesKey.self, value: badges)
        .onAppear(perform: applyDefaults)
        .onChange(of: streams.compactMap(\.index)) { applyDefaults() }
        .onChange(of: mediaSourceID) { applyDefaults() }
    }

    /// Picks tracks from the user's defaults every time the page loads, so nothing carries over by accident.
    private func applyDefaults() {
        let preferences = library.playback
        selection = TrackSelection.choose(
            from: streams,
            audioLanguage: preferences.audioLanguage,
            subtitleLanguage: preferences.subtitleLanguage,
            subtitleMode: preferences.subtitleMode
        )
    }

    private func play(fromBeginning: Bool) {
        guard !isStarting else { return }
        isStarting = true
        errorMessage = nil
        let session = PlaybackSession(
            item: item,
            selection: selection,
            mediaSourceID: mediaSourceID,
            fromBeginning: fromBeginning,
            library: library
        )
        Task {
            defer { isStarting = false }
            do {
                try await PlayerPresenter.shared.play(session) {
                    Task { await onPlaybackFinished() }
                }
            } catch {
                errorMessage = "Couldn't start playback. \(error.localizedDescription)"
            }
        }
    }

    private static func format(minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// "2h 24m · Ends at 1:34 am" beside the play button, or the time left when resuming.
struct RunningTime: View {
    let total: Double
    var watched: Double?

    var body: some View {
        TimelineView(.everyMinute) { context in
            let remaining = max(total - (watched ?? 0), 0)
            let length = Self.format(seconds: watched == nil ? total : remaining) + (watched == nil ? "" : " left")
            let ends = context.date.addingTimeInterval(remaining).formatted(date: .omitted, time: .shortened)
            Text("\(length) · Ends at \(ends)")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private static func format(seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// A clearly labelled box for the audio or subtitle choice, opening a menu of tracks.
private struct TrackMenu<Content: View>: View {
    let title: String
    let systemImage: String
    let value: String
    @ViewBuilder var content: () -> Content
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(value)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                if isEnabled {
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            #if os(iOS)
            .frame(maxWidth: 300, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.22), lineWidth: 1))
            #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
    }
}
