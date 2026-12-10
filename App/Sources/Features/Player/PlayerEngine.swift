import AVFoundation
import JellyfinAPI
import MPVUI
import SwiftUI
import UIKit

/// What an engine tells the player screen.
@MainActor
struct PlayerEngineEvents {
    /// The stream is loaded and can start. Called once.
    var ready: () -> Void = {}
    /// The stream can't play. The text explains why, for the problem message.
    var failed: (String) -> Void = { _ in }
    var ended: () -> Void = {}
    var status: (_ isPlaying: Bool, _ isBuffering: Bool) -> Void = { _, _ in }
    var time: (_ current: Double, _ duration: Double, _ buffered: Double) -> Void = { _, _, _ in }
    /// Audio or subtitle tracks changed (e.g. a subtitle file finished loading).
    var tracksChanged: () -> Void = {}
}

/// The part of a player that actually decodes and draws: Apple's AVPlayer, or the built-in mpv player.
/// The controls and remote handling only talk to this, so either can sit behind them.
@MainActor
protocol PlayerEngine: AnyObject {
    /// The video surface. It never takes touches or focus; the player screen handles those.
    var videoView: UIView { get }
    /// A controller to add as a child alongside `videoView`, when the surface is SwiftUI.
    var videoController: UIViewController? { get }
    var events: PlayerEngineEvents { get set }

    /// Paused by intent (not merely waiting for data).
    var isPaused: Bool { get }
    var currentSeconds: Double { get }
    /// Frames for scrub previews when the server has no thumbnails. Apple direct play only.
    var previewAsset: AVAsset? { get }
    /// The engine's own last error or reason for waiting, for the problem message.
    var diagnostics: String? { get }

    /// Starts loading. Call once the video view is on screen.
    func start()
    /// After `ready`: applies the chosen audio and subtitles and moves to the start position, still paused.
    func prepare() async
    func play()
    func pause()
    func seek(to seconds: Double, completion: @escaping @MainActor () -> Void)
    func setRate(_ rate: Float)
    func trackOptions() async -> (subtitles: [PlayerTrackOption], selectedSubtitle: Int?, audio: [PlayerTrackOption], selectedAudio: Int?)
    func selectSubtitle(_ id: Int?)
    func selectAudio(_ id: Int)
    /// Stops for good and lets go of the stream.
    func stop()
}

extension PlayerEngine {
    var videoController: UIViewController? { nil }
}

@MainActor
enum PlayerEngines {
    static func make(for stream: PlayerStream, session: PlaybackSession) -> PlayerEngine {
        switch stream {
        case let .apple(item): AppleEngine(item: item, session: session)
        case let .builtIn(url): BuiltInEngine(url: url, session: session)
        }
    }
}

// MARK: - Apple (AVPlayer)

private final class AVPlayerSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

@MainActor
final class AppleEngine: PlayerEngine {
    let player: AVPlayer
    private let item: AVPlayerItem
    private let session: PlaybackSession
    private let surface = AVPlayerSurface()
    var events = PlayerEngineEvents()

    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    private var notificationObservers: [NSObjectProtocol] = []
    private var didSignalReady = false
    private var legibleGroup: AVMediaSelectionGroup?
    private var audibleGroup: AVMediaSelectionGroup?

    init(item: AVPlayerItem, session: PlaybackSession) {
        self.item = item
        self.session = session
        player = AVPlayer(playerItem: item)
        // Stop AVPlayer choosing subtitles from the file's flags or the system caption setting.
        // Tracks are chosen from the user's defaults in applySubtitleSelection instead.
        player.appliesMediaSelectionCriteriaAutomatically = false
        surface.playerLayer.player = player
        surface.playerLayer.videoGravity = .resizeAspect
        surface.isUserInteractionEnabled = false
        surface.backgroundColor = .black
    }

    var videoView: UIView { surface }
    var isPaused: Bool { player.timeControlStatus == .paused }
    var currentSeconds: Double { player.currentTime().seconds }
    var previewAsset: AVAsset? { session.playMethod == .directPlay ? item.asset : nil }

    var diagnostics: String? {
        var parts: [String] = []
        if let reason = player.reasonForWaitingToPlay { parts.append("Waiting: \(reason.rawValue)") }
        if let event = item.errorLog()?.events.last {
            var log: [String] = []
            if event.errorStatusCode != 0 { log.append("Error \(event.errorStatusCode)") }
            if let comment = event.errorComment, !comment.isEmpty { log.append(comment) }
            if !log.isEmpty { parts.append("Player log: " + log.joined(separator: ": ")) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    func start() {
        // .initial matters: a fast local stream can be ready before the player has finished appearing.
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            let status = item.status
            let message = Self.describe(item.error)
            Task { @MainActor in
                guard let self else { return }
                switch status {
                case .readyToPlay:
                    guard !self.didSignalReady else { return }
                    self.didSignalReady = true
                    self.events.ready()
                case .failed:
                    self.events.failed(message)
                default:
                    break
                }
            }
        }

        controlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor in
                self?.events.status(status != .paused, status == .waitingToPlayAtSpecifiedRate)
            }
        }

        let center = NotificationCenter.default
        notificationObservers.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.events.ended() }
        })
        notificationObservers.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
            let message = Self.describe(note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)
            Task { @MainActor in self?.events.failed(message) }
        })

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let seconds = time.seconds
                let buffered = self.item.loadedTimeRanges
                    .map(\.timeRangeValue)
                    .first { $0.start.seconds <= seconds + 1 && $0.end.seconds >= seconds }
                    .map { $0.end.seconds } ?? seconds
                self.events.time(seconds, self.item.duration.seconds, buffered)
            }
        }
    }

    nonisolated private static func describe(_ error: Error?) -> String {
        guard let error else { return "The stream couldn't be played." }
        var text = error.localizedDescription
        if let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " (\(underlying.domain) \(underlying.code))"
        }
        return text
    }

    func prepare() async {
        await session.applySubtitleSelection(to: item)
        let start = session.startSeconds
        if start > 0 {
            _ = await player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func seek(to seconds: Double, completion: @escaping @MainActor () -> Void) {
        let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance) { _ in
            Task { @MainActor in completion() }
        }
    }

    func setRate(_ rate: Float) {
        player.defaultRate = rate
        if player.timeControlStatus != .paused { player.rate = rate }
    }

    func trackOptions() async -> (subtitles: [PlayerTrackOption], selectedSubtitle: Int?, audio: [PlayerTrackOption], selectedAudio: Int?) {
        var subtitles: [PlayerTrackOption] = [], audio: [PlayerTrackOption] = []
        var selectedSubtitle: Int?, selectedAudio: Int?
        if let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
            legibleGroup = group
            subtitles = group.options.enumerated().map { PlayerTrackOption(id: $0.offset, name: Self.name(of: $0.element)) }
            selectedSubtitle = item.currentMediaSelection.selectedMediaOption(in: group).flatMap { group.options.firstIndex(of: $0) }
        }
        if let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) {
            audibleGroup = group
            audio = group.options.enumerated().map { PlayerTrackOption(id: $0.offset, name: Self.name(of: $0.element)) }
            selectedAudio = item.currentMediaSelection.selectedMediaOption(in: group).flatMap { group.options.firstIndex(of: $0) }
        }
        return (subtitles, selectedSubtitle, audio, selectedAudio)
    }

    private static func name(of option: AVMediaSelectionOption) -> String {
        var name = option.displayName
        if option.hasMediaCharacteristic(.containsOnlyForcedSubtitles), !name.localizedCaseInsensitiveContains("forced") {
            name += " (Forced)"
        }
        return name
    }

    func selectSubtitle(_ id: Int?) {
        guard let group = legibleGroup else { return }
        if let id, group.options.indices.contains(id) {
            item.select(group.options[id], in: group)
        } else {
            item.select(nil, in: group)
        }
    }

    func selectAudio(_ id: Int) {
        guard let group = audibleGroup, group.options.indices.contains(id) else { return }
        item.select(group.options[id], in: group)
    }

    func stop() {
        player.pause()
        statusObservation = nil
        controlObservation = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        for observer in notificationObservers { NotificationCenter.default.removeObserver(observer) }
        notificationObservers = []
    }
}

// MARK: - Built-in (mpv)

/// Plays the original file straight from the server with mpv, so MKV, DTS, TrueHD, PGS subtitles and the rest
/// need no server conversion.
@MainActor
final class BuiltInEngine: PlayerEngine {
    private(set) var player: MPVPlayer
    private let url: URL
    private let session: PlaybackSession
    private let hosting: UIHostingController<MPVVideoPlayer>
    var events = PlayerEngineEvents()

    private var eventTask: Task<Void, Never>?
    private var timingTask: Task<Void, Never>?
    private var didSignalReady = false
    private var didFail = false
    /// mpv draws the picture itself with Metal (libplacebo) instead of handing frames to Apple's native output:
    /// from the start for Dolby Vision profile 7, or after the native output refused the file.
    private var usesMetal: Bool
    /// Set while reloading after playback had already started, so it carries on by itself.
    private var resumeAfterReload: Double?
    /// Last resort for Dolby Vision files: drop the Dolby Vision metadata and play the HDR10 base layer.
    private var stripsDolbyVision = false
    private let isDolbyVision: Bool

    init(url: URL, session: PlaybackSession) {
        self.url = url
        self.session = session
        // Dolby Vision profile 7 (UHD Blu-ray rips) can't go to Apple's native output reliably: VideoToolbox may
        // hand back software frames, which the native output refuses ("software Dolby Vision needs libplacebo
        // reshaping"). mpv's Metal output does the Dolby Vision reshaping itself with libplacebo.
        let video = session.sourceStreams.first { $0.type == .video }
        isDolbyVision = video?.dvProfile != nil || video?.videoRangeType?.rawValue.hasPrefix("DOVI") == true
        let metal = video?.dvProfile == 7
        usesMetal = metal
        player = Self.makePlayer(metal: metal)
        hosting = UIHostingController(rootView: MPVVideoPlayer(player: player))
        hosting.view.backgroundColor = .black
        hosting.view.isUserInteractionEnabled = false
    }

    /// UHD Blu-ray rips are usually Dolby Vision profile 7, which Apple's decoder can't take as-is.
    /// Profile 7 compatibility converts it to profile 8.1 (dropping the enhancement layer, as Apple TV
    /// players generally do), so it still plays in Dolby Vision.
    private static func makePlayer(metal: Bool) -> MPVPlayer {
        MPVPlayer(configuration: .init(
            automaticallyPlays: false,
            dolbyVisionPolicy: .profile7Compatibility,
            videoOutput: metal ? .metal : .sampleBuffer
        ))
    }

    var videoView: UIView { hosting.view }
    var videoController: UIViewController? { hosting }
    var isPaused: Bool { player.isPaused }
    var currentSeconds: Double { Self.seconds(player.position) }
    var previewAsset: AVAsset? { nil }

    var diagnostics: String? {
        var parts: [String] = []
        if let error = player.lastError { parts.append(error.message) }
        parts.append((usesMetal ? "Output: Metal" : "Output: native") + (stripsDolbyVision ? ", Dolby Vision removed" : ""))
        if let decoder = player.mediaInformation.hardwareDecoder, !decoder.isEmpty { parts.append("Decoder: \(decoder)") }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    func start() {
        let start = resumeAfterReload ?? session.startSeconds
        player.load(url, playAutomatically: false, startTime: start > 0 ? .milliseconds(Int64(start * 1000)) : nil)
        if let subtitle = session.externalSubtitleURL {
            player.loadExternalSubtitle(subtitle, selecting: .primary)
        }

        let events = player.makeEventStream()
        eventTask = Task { [weak self] in
            for await event in events {
                guard let self, !Task.isCancelled else { return }
                self.handle(event.change)
            }
        }
        let timing = player.makeTimingStream()
        timingTask = Task { [weak self] in
            for await tick in timing {
                guard let self, !Task.isCancelled else { return }
                let current = Self.seconds(tick.position)
                let buffered = tick.buffer.bufferedEnd.map(Self.seconds) ?? current + Self.seconds(tick.buffer.bufferedDurationAhead)
                self.events.time(current, Self.seconds(tick.duration), buffered)
            }
        }
    }

    private func handle(_ change: MPVPlaybackEvent.Change) {
        switch change {
        case .snapshot, .readinessChanged:
            if player.isPlaybackReady, resumeAfterReload != nil {
                // Reloaded mid-play: pick the same tracks again and carry on.
                resumeAfterReload = nil
                Task { [weak self] in
                    guard let self else { return }
                    await self.prepare()
                    self.player.play()
                    self.events.tracksChanged()
                }
            } else if player.isPlaybackReady, !didSignalReady {
                didSignalReady = true
                events.ready()
            }
            emitStatus()
        case let .stateChanged(state):
            switch state {
            case let .failed(error): handle(error, fatal: true)
            case .ended: events.ended()
            default: emitStatus()
            }
        case .pauseChanged:
            emitStatus()
        case .mediaInformationChanged:
            events.tracksChanged()
        case let .error(error, fatal):
            handle(error, fatal: fatal)
        default:
            break
        }
    }

    private func handle(_ error: MPVPlayerError, fatal: Bool) {
        if case .nativeVideoOutputUnavailable = error, !usesMetal {
            reload(stripDolbyVision: false)
            return
        }
        if fatal, isDolbyVision, !stripsDolbyVision {
            reload(stripDolbyVision: true)
            return
        }
        if fatal { fail(error.message) }
    }

    /// Reloads with mpv drawing the video itself (Metal, via libplacebo), from the same position:
    /// after Apple's native output refused the video, or, stripping Dolby Vision so only the HDR10 base layer
    /// is shown, when a Dolby Vision file fails even there.
    private func reload(stripDolbyVision: Bool) {
        guard !didFail else { return }
        usesMetal = true
        if stripDolbyVision { stripsDolbyVision = true }
        if didSignalReady {
            let position = currentSeconds
            resumeAfterReload = position > 0 ? position : session.startSeconds
        }
        eventTask?.cancel()
        timingTask?.cancel()
        player.stop()
        player = Self.makePlayer(metal: true)
        if stripsDolbyVision {
            // mpv's format filter can drop Dolby Vision metadata, leaving the HDR10 picture underneath.
            player.setProperty("vf", to: "format=dolbyvision=no")
        }
        hosting.rootView = MPVVideoPlayer(player: player)
        start()
    }

    private func fail(_ message: String) {
        guard !didFail else { return }
        didFail = true
        events.failed(message)
    }

    private func emitStatus() {
        let state = player.state
        let buffering = state == .loading || state == .buffering || player.bufferStatus.isBuffering
        events.status(!player.isPaused && !state.isTerminal, buffering && !player.isPaused)
    }

    func prepare() async {
        // The start position was given to load(). Audio and subtitles are picked by the stream indexes
        // Jellyfin uses, which are the file's own stream numbers, as mpv reports them.
        let streams = session.sourceStreams
        if let index = session.selection.audioIndex,
           let track = match(index, in: player.audioTracks, streams: streams, type: .audio) {
            player.selectTrack(track.id)
        }
        if session.externalSubtitleURL != nil {
            return // loaded and selected in start()
        }
        if let index = session.selection.subtitleIndex,
           let track = match(index, in: player.subtitleTracks, streams: streams, type: .subtitle) {
            player.selectSubtitle(track.id)
        } else {
            player.selectSubtitle(nil)
        }
    }

    /// The mpv track for a Jellyfin stream index: by the file's stream number, else by position among
    /// the same kind of embedded stream.
    private func match(_ index: Int, in tracks: [MPVMediaTrack], streams: [MediaStream], type: MediaStreamType) -> MPVMediaTrack? {
        if let track = tracks.first(where: { $0.sourceStreamIndex == index }) { return track }
        let embedded = streams.filter { $0.type == type && $0.isExternal != true }
        guard let position = embedded.firstIndex(where: { $0.index == index }) else { return nil }
        let candidates = tracks.filter { !$0.isExternal }
        return position < candidates.count ? candidates[position] : nil
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func seek(to seconds: Double, completion: @escaping @MainActor () -> Void) {
        let target = Duration.milliseconds(Int64(max(seconds, 0) * 1000))
        Task { [weak self] in
            _ = try? await self?.player.seekAndWait(to: target)
            completion()
        }
    }

    func setRate(_ rate: Float) {
        player.setPlaybackRate(Double(rate))
    }

    func trackOptions() async -> (subtitles: [PlayerTrackOption], selectedSubtitle: Int?, audio: [PlayerTrackOption], selectedAudio: Int?) {
        let subtitles = player.subtitleTracks
        let audio = player.audioTracks
        return (
            subtitles.enumerated().map { PlayerTrackOption(id: $0.offset, name: Self.name(of: $0.element)) },
            subtitles.firstIndex { $0.subtitleRole == .primary },
            audio.enumerated().map { PlayerTrackOption(id: $0.offset, name: Self.name(of: $0.element)) },
            audio.firstIndex { $0.isSelected }
        )
    }

    private static func name(of track: MPVMediaTrack) -> String {
        let language = track.language.flatMap { Locale.current.localizedString(forLanguageCode: $0) }
        var parts = [track.title, language].compactMap { $0 }.filter { !$0.isEmpty }
        if parts.count == 2, parts[0].localizedCaseInsensitiveContains(parts[1]) { parts.removeLast() }
        var name = parts.isEmpty ? (track.codec?.uppercased() ?? "Track \(track.mpvID)") : parts.joined(separator: " · ")
        if track.isForced, !name.localizedCaseInsensitiveContains("forced") { name += " (Forced)" }
        if track.isExternal { name += " (External)" }
        return name
    }

    func selectSubtitle(_ id: Int?) {
        let tracks = player.subtitleTracks
        if let id, tracks.indices.contains(id) {
            player.selectSubtitle(tracks[id].id)
        } else {
            player.selectSubtitle(nil)
        }
        refreshTracksSoon()
    }

    func selectAudio(_ id: Int) {
        let tracks = player.audioTracks
        guard tracks.indices.contains(id) else { return }
        player.selectTrack(tracks[id].id)
    }

    /// Selection is asynchronous in mpv; let the menus catch up once it lands.
    private func refreshTracksSoon() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.events.tracksChanged()
        }
    }

    func stop() {
        eventTask?.cancel()
        timingTask?.cancel()
        eventTask = nil
        timingTask = nil
        player.stop()
    }

    nonisolated private static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
