import AVFoundation
import Foundation
import JellyfinAPI

/// One play of one item: asks the server how to stream it, builds the AVPlayerItem,
/// and reports start, progress and stop so resume points and watched status stay in sync.
@MainActor
final class PlaybackSession {
    enum PlaybackError: LocalizedError {
        case noMediaSource
        case noStreamURL

        var errorDescription: String? {
            switch self {
            case .noMediaSource: "The server didn't offer a playable version of this item."
            case .noStreamURL: "The server didn't return a stream for this item."
            }
        }
    }

    /// How hard the server is asked to work. The player steps down this list when a stream won't start.
    enum StreamMode: Int, Comparable {
        /// Play the file as-is when AVPlayer can, otherwise let the server pick (usually repackaging to HLS).
        case automatic
        /// Never send the raw file: the server repackages it into HLS, copying video where it can.
        case repackage
        /// The server converts video and audio to H.264/AAC HLS at a moderate bitrate. Slowest for the server,
        /// but the most likely to play.
        case convert

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let item: BaseItemDto
    let selection: TrackSelection
    private let fromBeginning: Bool
    let skipBackSeconds: Int
    let skipForwardSeconds: Int
    private let client: JellyfinClient
    private let userID: String
    /// The version (media source) the user picked, for films with more than one.
    private let requestedSourceID: String?

    private(set) var playSessionID: String?
    private(set) var mediaSourceID: String?
    private(set) var playMethod: PlayMethod = .directPlay
    /// Subtitle tracks in the order AVPlayer will list them, for matching up the chosen track.
    private(set) var subtitleStreams: [MediaStream] = []
    private(set) var subtitlesBurnedIn = false
    /// The item with every field (chapters, trickplay), fetched when playback starts.
    private(set) var details: BaseItemDto?
    private(set) var mode: StreamMode = .automatic
    /// Short description of the file and what the server is doing with it, shown when playback has trouble.
    private(set) var streamSummary = ""
    /// Where to start instead of the saved resume point, after the player retried mid-film.
    var startOverride: Double?

    init(
        item: BaseItemDto,
        selection: TrackSelection,
        mediaSourceID: String? = nil,
        fromBeginning: Bool = false,
        library: LibraryModel
    ) {
        self.item = item
        requestedSourceID = mediaSourceID
        self.selection = selection
        self.fromBeginning = fromBeginning
        client = library.client
        userID = library.session.account.userID
        skipBackSeconds = library.playback.skipBackSeconds
        skipForwardSeconds = library.playback.skipForwardSeconds
    }

    var startSeconds: Double {
        if let startOverride { return startOverride }
        guard !fromBeginning, let ticks = item.userData?.playbackPositionTicks, ticks > 0, item.userData?.isPlayed != true else { return 0 }
        return Double(ticks) / 10_000_000
    }

    // MARK: Player extras

    /// Fetches chapters and trickplay info, which list endpoints leave out.
    func loadDetails() async {
        guard details == nil, let itemID = item.id else { return }
        details = try? await client.send(Paths.getItem(itemID: itemID, userID: userID)).value
    }

    var chapters: [PlayerChapter] {
        let source = details?.chapters ?? item.chapters ?? []
        return source.compactMap { chapter in
            guard let ticks = chapter.startPositionTicks else { return nil }
            return PlayerChapter(name: chapter.name ?? "", start: Double(ticks) / 10_000_000)
        }
        .sorted { $0.start < $1.start }
    }

    /// Running time from the server, used until the stream reports its own duration.
    var runTimeSeconds: Double {
        guard let ticks = item.runTimeTicks, ticks > 0 else { return 0 }
        return Double(ticks) / 10_000_000
    }

    func makeTrickplay() -> TrickplayProvider? {
        TrickplayProvider(item: details ?? item, mediaSourceID: mediaSourceID, client: client)
    }

    // MARK: Stream

    /// The next, more conservative way to try if this stream won't start, or nil when there's nothing left to try.
    var nextMode: StreamMode? {
        switch mode {
        case .automatic: playMethod == .directPlay ? .repackage : .convert
        case .repackage: .convert
        case .convert: nil
        }
    }

    func makePlayerItem(mode: StreamMode = .automatic) async throws -> AVPlayerItem {
        guard let itemID = item.id else { throw PlaybackError.noMediaSource }
        self.mode = mode

        var request = PlaybackInfoDto()
        request.userID = userID
        request.enableTranscoding = true
        switch mode {
        case .automatic, .repackage:
            request.deviceProfile = AppDeviceProfile.make()
            request.maxStreamingBitrate = AppDeviceProfile.maxBitrate
            request.enableDirectPlay = mode == .automatic
            request.enableDirectStream = mode == .automatic
            request.allowAudioStreamCopy = true
            request.allowVideoStreamCopy = true
        case .convert:
            request.deviceProfile = AppDeviceProfile.make(convertOnly: true)
            request.maxStreamingBitrate = AppDeviceProfile.convertBitrate
            request.enableDirectPlay = false
            request.enableDirectStream = false
            request.allowAudioStreamCopy = false
            request.allowVideoStreamCopy = false
        }
        request.isAutoOpenLiveStream = true
        request.audioStreamIndex = selection.audioIndex
        // -1 tells the server explicitly that subtitles are off, rather than "use the file's default".
        request.subtitleStreamIndex = selection.subtitleIndex ?? -1
        request.mediaSourceID = requestedSourceID ?? item.mediaSources?.first?.id

        let response = try await client.send(
            Paths.getPostedPlaybackInfo(itemID: itemID, parameters: .init(userID: userID), request)
        ).value

        guard let source = response.mediaSources?.first(where: { $0.id == request.mediaSourceID }) ?? response.mediaSources?.first else { throw PlaybackError.noMediaSource }
        playSessionID = response.playSessionID
        mediaSourceID = source.id

        let url: URL
        if let transcodingURL = source.transcodingURL, let full = client.url(path: transcodingURL) {
            url = withAPIKey(full)
            playMethod = source.isSupportsDirectStream == true && transcodingURL.contains("Static=true")
                ? .directStream : .transcode
        } else if mode == .automatic, source.isSupportsDirectPlay == true || source.isSupportsDirectStream == true {
            var parameters = Paths.GetVideoStreamParameters()
            parameters.isStatic = true
            parameters.mediaSourceID = source.id
            parameters.playSessionID = response.playSessionID
            parameters.deviceID = DeviceIdentity.deviceID
            guard let direct = client.url(with: Paths.getVideoStream(itemID: itemID, parameters: parameters), queryAPIKey: true) else {
                throw PlaybackError.noStreamURL
            }
            url = direct
            playMethod = .directPlay
        } else {
            throw PlaybackError.noStreamURL
        }

        let streams = source.mediaStreams ?? []
        streamSummary = Self.summary(source: source, streams: streams, method: playMethod, mode: mode)
        let chosen = streams.first { $0.type == .subtitle && $0.index == selection.subtitleIndex }
        subtitlesBurnedIn = chosen?.deliveryMethod == .encode
        // Subtitles AVPlayer will see as selectable tracks, in file order.
        subtitleStreams = streams.filter { stream in
            guard stream.type == .subtitle else { return false }
            switch playMethod {
            case .directPlay: return stream.isExternal != true
            default: return stream.deliveryMethod == .hls
            }
        }

        if playMethod != .directPlay {
            // Start the server's transcode now, so AVPlayer doesn't time out waiting for it.
            let report = await HLSPrimer.prime(masterURL: url, startSeconds: startSeconds)
            streamSummary += "\n" + report
        }

        return AVPlayerItem(asset: AVURLAsset(url: url))
    }

    /// e.g. "MKV · HEVC · TRUEHD. The server is repackaging it (container not supported)."
    private static func summary(source: MediaSourceInfo, streams: [MediaStream], method: PlayMethod, mode: StreamMode) -> String {
        let file = [
            source.container?.uppercased(),
            streams.first { $0.type == .video }?.codec?.uppercased(),
            streams.first { $0.type == .audio }?.codec?.uppercased(),
        ].compactMap { $0 }.joined(separator: " · ")
        let action = switch method {
        case .directPlay: "Playing the original file."
        case .directStream: "The server is repackaging it."
        default: mode == .convert ? "The server is converting it to H.264." : "The server is streaming it via HLS."
        }
        var reasons = ""
        if let url = source.transcodingURL,
           let raw = URLComponents(string: url)?.queryItems?.first(where: { $0.name.lowercased() == "transcodereasons" })?.value,
           !raw.isEmpty {
            reasons = " (" + raw.replacingOccurrences(of: ",", with: ", ") + ")"
        }
        return file.isEmpty ? action : "\(file). \(action.dropLast())\(reasons)."
    }

    private func withAPIKey(_ url: URL) -> URL {
        guard let token = client.accessToken,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        var items = components.queryItems ?? []
        if !items.contains(where: { ["api_key", "apikey"].contains($0.name.lowercased()) }) {
            items.append(URLQueryItem(name: "ApiKey", value: token))
        }
        components.queryItems = items
        return components.url ?? url
    }

    // MARK: Subtitles

    /// Applies the chosen subtitle track (or none) to the player item.
    /// Called once the item is ready, so the file's own "default" flags can't switch subtitles on.
    func applySubtitleSelection(to playerItem: AVPlayerItem) async {
        guard let group = try? await playerItem.asset.loadMediaSelectionGroup(for: .legible) else { return }

        // Burned-in subtitles are part of the picture; any text track would double them up.
        guard let index = selection.subtitleIndex, !subtitlesBurnedIn else {
            if group.allowsEmptySelection {
                playerItem.select(nil, in: group)
            } else if let forcedOnly = AVMediaSelectionGroup.mediaSelectionOptions(
                from: group.options, withMediaCharacteristics: [.containsOnlyForcedSubtitles]
            ).first {
                playerItem.select(forcedOnly, in: group)
            }
            return
        }

        let options = group.options.filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) || isForced(index) }
        guard let stream = subtitleStreams.first(where: { $0.index == index }) else { return }

        // Match by title first (HLS renditions are named after the track), then by position.
        let byName = options.first { option in
            guard let title = stream.displayTitle else { return false }
            return option.displayName == title
        }
        let position = subtitleStreams.firstIndex { $0.index == index }
        let byPosition = position.flatMap { $0 < group.options.count ? group.options[$0] : nil }
        let byLanguage = options.first { Languages.matches($0.extendedLanguageTag ?? $0.locale?.identifier, stream.language) }

        if let option = byName ?? byPosition ?? byLanguage {
            playerItem.select(option, in: group)
        }
    }

    private func isForced(_ index: Int) -> Bool {
        subtitleStreams.first { $0.index == index }?.isForced == true
    }

    // MARK: Reporting

    func reportStart(positionSeconds: Double) async {
        var info = stateInfo(positionSeconds: positionSeconds, isPaused: false)
        info.canSeek = true
        try? await client.send(Paths.reportPlaybackStart(info))
    }

    func reportProgress(positionSeconds: Double, isPaused: Bool) async {
        try? await client.send(Paths.reportPlaybackProgress(stateInfo(positionSeconds: positionSeconds, isPaused: isPaused)))
    }

    func reportStopped(positionSeconds: Double) async {
        var info = PlaybackStopInfo()
        info.itemID = item.id
        info.mediaSourceID = mediaSourceID
        info.playSessionID = playSessionID
        info.positionTicks = ticks(positionSeconds)
        try? await client.send(Paths.reportPlaybackStopped(info))
    }

    private func stateInfo(positionSeconds: Double, isPaused: Bool) -> PlaybackStateInfo {
        var info = PlaybackStateInfo()
        info.itemID = item.id
        info.mediaSourceID = mediaSourceID
        info.playSessionID = playSessionID
        info.playMethod = playMethod
        info.audioStreamIndex = selection.audioIndex
        info.subtitleStreamIndex = selection.subtitleIndex ?? -1
        info.positionTicks = ticks(positionSeconds)
        info.isPaused = isPaused
        return info
    }

    private func ticks(_ seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(seconds * 10_000_000)
    }
}
