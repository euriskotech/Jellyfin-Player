import AVFoundation
import Observation
import SwiftUI

struct PlayerChapter: Identifiable, Hashable {
    let name: String
    let start: Double
    var id: Double { start }
}

/// Shown over the video when a stream fails or won't start, instead of an endless spinner.
struct PlayerProblem: Equatable {
    var title: String
    var detail: String
    /// e.g. "Try with server conversion". Nil when there's nothing else to try.
    var retryLabel: String?
    /// Stalls can still recover by themselves; failures can't.
    var canKeepWaiting: Bool
}

struct PlayerTrackOption: Identifiable, Hashable {
    let id: Int
    let name: String
}

/// State and actions for the custom player: transport, skip, scrubbing with previews, tracks and speed.
/// The views and the remote/touch handling only call into this.
@MainActor
@Observable
final class PlayerModel {
    enum Panel: String, Identifiable {
        case subtitles, audio, speed, chapters
        var id: Self { self }

        var title: String {
            switch self {
            case .subtitles: "Subtitles"
            case .audio: "Audio"
            case .speed: "Speed"
            case .chapters: "Chapters"
            }
        }
    }

    static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    let player: AVPlayer
    let title: String
    let subtitle: String?
    let skipBackSeconds: Double
    let skipForwardSeconds: Double

    private(set) var chapters: [PlayerChapter] = []
    private(set) var hasPreviews = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double
    private(set) var bufferedTime: Double = 0
    private(set) var isPlaying = false
    private(set) var isBuffering = true
    /// True until the stream is ready and playing has been asked for, so the spinner shows while it loads.
    private(set) var isLoadingStream = true

    var problem: PlayerProblem? {
        didSet {
            guard (problem == nil) != (oldValue == nil) else { return }
            if problem != nil {
                actionsActive = false
                panel = nil
                isScrubbing = false
            }
            onFocusModeChange?()
        }
    }

    /// The transport bar (title, timeline, times).
    private(set) var controlsVisible = true
    /// Apple TV: the row of big buttons has focus. Swipe down to get there, Back to leave.
    var actionsActive = false {
        didSet {
            if actionsActive != oldValue { onFocusModeChange?() }
            if actionsActive { showControls() }
        }
    }
    var panel: Panel? {
        didSet { if panel != nil { showControls() } else { poke() } }
    }

    private(set) var isScrubbing = false
    private(set) var scrubTime: Double = 0
    private(set) var scrubPreview: CGImage?
    /// iPhone/iPad: how much finer the scrub is as the finger moves away from the bar.
    private(set) var scrubPrecision: String?

    private(set) var subtitleOptions: [PlayerTrackOption] = []
    private(set) var audioOptions: [PlayerTrackOption] = []
    private(set) var selectedSubtitle: Int?
    private(set) var selectedAudio: Int?
    private(set) var subtitlesBurnedIn = false
    private(set) var rate: Float = 1

    @ObservationIgnored var onClose: (() -> Void)?
    @ObservationIgnored var onFocusModeChange: (() -> Void)?
    @ObservationIgnored var onRetry: (() -> Void)?
    @ObservationIgnored var onKeepWaiting: (() -> Void)?

    @ObservationIgnored private var trickplay: TrickplayProvider?
    @ObservationIgnored private var frameGenerator: AVAssetImageGenerator?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var resumeAfterScrub = false
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var seekGeneration = 0
    @ObservationIgnored private var legibleGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var audibleGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var legibleOptions: [AVMediaSelectionOption] = []
    @ObservationIgnored private var audibleOptions: [AVMediaSelectionOption] = []

    init(player: AVPlayer, title: String, subtitle: String?, duration: Double, skipBack: Int, skipForward: Int) {
        self.player = player
        self.title = title
        self.subtitle = subtitle
        self.duration = duration
        skipBackSeconds = Double(skipBack)
        skipForwardSeconds = Double(skipForward)
    }

    // MARK: Setup

    func configure(chapters: [PlayerChapter], trickplay: TrickplayProvider?, asset: AVAsset?, subtitlesBurnedIn: Bool) {
        self.chapters = chapters
        self.trickplay = trickplay
        self.subtitlesBurnedIn = subtitlesBurnedIn
        if trickplay == nil, let asset {
            // No server thumbnails: grab frames straight from the file instead (direct play only).
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 270)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 4, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 4, preferredTimescale: 600)
            frameGenerator = generator
        }
        hasPreviews = trickplay != nil || frameGenerator != nil
    }

    /// Called by the controller on its periodic time observer.
    func update(time: Double, itemDuration: Double, buffered: Double) {
        if pendingSeek == nil { currentTime = time }
        if itemDuration.isFinite, itemDuration > 0 { duration = itemDuration }
        bufferedTime = buffered
    }

    func setLoadingStream(_ loading: Bool) {
        isLoadingStream = loading
    }

    /// Whether a spinner should be on screen.
    var showsSpinner: Bool { (isBuffering || isLoadingStream) && !isScrubbing && problem == nil }

    func retry() { onRetry?() }

    func keepWaiting() {
        problem = nil
        onKeepWaiting?()
    }

    func update(status: AVPlayer.TimeControlStatus) {
        isPlaying = status != .paused
        isBuffering = status == .waitingToPlayAtSpecifiedRate
        if status == .paused { showControls() } else { poke() }
    }

    func loadTracks(from item: AVPlayerItem) async {
        if let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
            legibleGroup = group
            legibleOptions = group.options
            subtitleOptions = group.options.enumerated().map { PlayerTrackOption(id: $0.offset, name: Self.name(of: $0.element)) }
            let selected = item.currentMediaSelection.selectedMediaOption(in: group)
            selectedSubtitle = selected.flatMap { group.options.firstIndex(of: $0) }
        }
        if let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) {
            audibleGroup = group
            audibleOptions = group.options
            audioOptions = group.options.enumerated().map { PlayerTrackOption(id: $0.offset, name: Self.name(of: $0.element)) }
            let selected = item.currentMediaSelection.selectedMediaOption(in: group)
            selectedAudio = selected.flatMap { group.options.firstIndex(of: $0) }
        }
    }

    private static func name(of option: AVMediaSelectionOption) -> String {
        var name = option.displayName
        if option.hasMediaCharacteristic(.containsOnlyForcedSubtitles), !name.localizedCaseInsensitiveContains("forced") {
            name += " (Forced)"
        }
        return name
    }

    // MARK: Controls visibility

    func showControls() {
        controlsVisible = true
        poke()
    }

    func hideControls() {
        hideTask?.cancel()
        actionsActive = false
        panel = nil
        controlsVisible = false
    }

    func toggleControls() {
        controlsVisible ? hideControls() : showControls()
    }

    /// Restarts the auto-hide countdown.
    func poke() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            if self.isPlaying, !self.isScrubbing, self.panel == nil, !self.actionsActive {
                withAnimation(.easeOut(duration: 0.3)) { self.controlsVisible = false }
            }
        }
    }

    // MARK: Transport

    func togglePlay() {
        if isScrubbing { commitScrub(); return }
        if player.timeControlStatus == .paused {
            if duration > 0, currentTime >= duration - 1 { seek(to: 0) }
            player.play()
        } else {
            player.pause()
        }
        showControls()
    }

    func skip(by seconds: Double) {
        if isScrubbing {
            moveScrub(by: seconds)
            return
        }
        // Rapid clicks add up from where the last skip was heading, not from where playback has got to.
        let base = pendingSeek ?? currentTime
        seek(to: base + seconds)
        showControls()
    }

    func seek(to seconds: Double) {
        let target = clamp(seconds)
        pendingSeek = target
        currentTime = target
        seekGeneration += 1
        let generation = seekGeneration
        let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.seekGeneration == generation else { return }
                self.pendingSeek = nil
            }
        }
    }

    func restart() {
        seek(to: 0)
        player.play()
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        player.defaultRate = newRate
        if player.timeControlStatus != .paused { player.rate = newRate }
    }

    func close() {
        onClose?()
    }

    // MARK: Chapters

    var currentChapter: PlayerChapter? {
        let time = isScrubbing ? scrubTime : currentTime
        return chapters.last { $0.start <= time + 0.5 }
    }

    func jump(to chapter: PlayerChapter) {
        if isScrubbing {
            scrubTo(chapter.start)
        } else {
            seek(to: chapter.start)
        }
    }

    /// Next or previous chapter start from the current (or scrub) position.
    func chapterStep(_ direction: Int) {
        guard !chapters.isEmpty else { return }
        let time = isScrubbing ? scrubTime : currentTime
        let target: PlayerChapter? = direction > 0
            ? chapters.first { $0.start > time + 1 }
            // Back goes to the start of this chapter, or the one before if we're right at its start.
            : chapters.last { $0.start < time - 3 }
        guard let target else { return }
        jump(to: target)
        showControls()
    }

    // MARK: Scrubbing

    func beginScrub() {
        guard !isScrubbing else { return }
        resumeAfterScrub = player.timeControlStatus != .paused
        player.pause()
        scrubTime = pendingSeek ?? currentTime
        isScrubbing = true
        actionsActive = false
        panel = nil
        showControls()
        refreshPreview()
    }

    func moveScrub(by seconds: Double) {
        guard isScrubbing else { return }
        scrubTo(scrubTime + seconds)
    }

    func scrubTo(_ seconds: Double) {
        guard isScrubbing else { return }
        scrubTime = clamp(seconds)
        refreshPreview()
    }

    func setScrubPrecision(_ label: String?) {
        if scrubPrecision != label { scrubPrecision = label }
    }

    /// Play from the scrub position.
    func commitScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        scrubPrecision = nil
        previewTask?.cancel()
        seek(to: scrubTime)
        player.play()
        poke()
    }

    /// Go back to where playback was before scrubbing.
    func cancelScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        scrubPrecision = nil
        previewTask?.cancel()
        if resumeAfterScrub { player.play() }
        poke()
    }

    private func refreshPreview() {
        guard hasPreviews else { return }
        previewTask?.cancel()
        let time = scrubTime
        if let trickplay {
            previewTask = Task { [weak self] in
                let image = await trickplay.image(at: time)
                guard !Task.isCancelled, let self, self.isScrubbing else { return }
                if let image { self.scrubPreview = image }
            }
        } else if let generator = frameGenerator {
            previewTask = Task { [weak self] in
                // Pause briefly so a fast swipe doesn't queue up dozens of frame grabs.
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                generator.cancelAllCGImageGeneration()
                guard let result = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) else { return }
                guard !Task.isCancelled, let self, self.isScrubbing else { return }
                self.scrubPreview = result.image
            }
        }
    }

    // MARK: Tracks

    func selectSubtitle(_ id: Int?) {
        guard let group = legibleGroup, let item = player.currentItem else { return }
        if let id, legibleOptions.indices.contains(id) {
            item.select(legibleOptions[id], in: group)
        } else {
            item.select(nil, in: group)
        }
        selectedSubtitle = id
    }

    func selectAudio(_ id: Int) {
        guard let group = audibleGroup, let item = player.currentItem, audibleOptions.indices.contains(id) else { return }
        item.select(audibleOptions[id], in: group)
        selectedAudio = id
    }

    // MARK: Helpers

    var displayTime: Double { isScrubbing ? scrubTime : currentTime }

    var progress: Double { duration > 0 ? min(max(displayTime / duration, 0), 1) : 0 }

    private func clamp(_ seconds: Double) -> Double {
        let upper = duration > 0 ? max(duration - 1, 0) : seconds
        return min(max(seconds, 0), upper)
    }

    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
