import AVFoundation
import AVKit
import JellyfinAPI
import SwiftUI
import UIKit

/// Presents the full-screen player over the app.
@MainActor
final class PlayerPresenter {
    static let shared = PlayerPresenter()

    private var current: PlayerViewController?

    func play(_ session: PlaybackSession, onFinish: @escaping () -> Void) async throws {
        configureAudioSession()
        async let details: Void = session.loadDetails()
        let playerItem = try await session.makePlayerItem()
        await details
        let controller = PlayerViewController(session: session, playerItem: playerItem) { [weak self] in
            self?.current = nil
            onFinish()
        }
        current = controller
        guard let presenter = Self.topViewController() else { return }
        presenter.present(controller, animated: true) {
            controller.start()
        }
    }

    private func configureAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
            ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

/// The video surface. On Apple TV it takes focus while the controls are passive, so it receives
/// the remote's clicks and touch-surface swipes.
final class PlayerVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var acceptsFocus = true

    #if os(tvOS)
    override var canBecomeFocused: Bool { acceptsFocus }
    #endif
}

/// Full-screen player: the video, the SwiftUI controls on top, the Siri Remote handling,
/// and one playback session's reporting to the server.
///
/// Siri Remote while watching:
/// - Click centre or Play/Pause: pause or play.
/// - Click left/right: skip back/forward (Settings > Player). Hold: scan, speeding up the longer you hold.
/// - Swipe left/right on the touch surface: scrub with thumbnail previews. Slow swipes move a few seconds,
///   fast swipes cover minutes. Click to play from there; Back returns to where you were.
/// - Swipe or click down: big buttons for subtitles, audio, speed, chapters. Back to leave them.
/// - Back: hide the controls, then close the player.
final class PlayerViewController: UIViewController {
    private let session: PlaybackSession
    private let playerItem: AVPlayerItem
    private let onFinish: () -> Void
    private let player: AVPlayer
    let model: PlayerModel

    private let videoView = PlayerVideoView()
    private var hosting: UIHostingController<PlayerOverlay>?

    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var lastReported = Date.distantPast
    private var started = false
    private var finished = false

    #if os(tvOS)
    private enum PanMode { case undecided, scrub, done }
    private var panMode = PanMode.undecided
    private var lastPanX: CGFloat = 0
    private var holdTimer: Timer?
    private var scanTimer: Timer?
    private var scanStep: Double = 0
    private var handledPresses = Set<UIPress.PressType>()
    #endif

    @MainActor
    init(session: PlaybackSession, playerItem: AVPlayerItem, onFinish: @escaping () -> Void) {
        self.session = session
        self.playerItem = playerItem
        self.onFinish = onFinish
        player = AVPlayer(playerItem: playerItem)
        // Stop AVPlayer choosing subtitles from the file's flags or the system caption setting.
        // Tracks are chosen from the user's defaults in applySubtitleSelection instead.
        player.appliesMediaSelectionCriteriaAutomatically = false
        model = PlayerModel(
            player: player,
            title: session.item.displayTitle,
            subtitle: session.item.displaySubtitle,
            duration: session.runTimeSeconds,
            skipBack: session.skipBackSeconds,
            skipForward: session.skipForwardSeconds
        )
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        #if !os(tvOS)
        isModalInPresentation = true
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        videoView.frame = view.bounds
        videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        videoView.playerLayer.player = player
        videoView.playerLayer.videoGravity = .resizeAspect
        view.addSubview(videoView)

        let hosting = UIHostingController(rootView: PlayerOverlay(model: model))
        hosting.view.backgroundColor = .clear
        hosting.view.frame = view.bounds
        hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(hosting)
        view.addSubview(hosting.view)
        hosting.didMove(toParent: self)
        self.hosting = hosting

        model.onClose = { [weak self] in self?.close() }

        #if os(tvOS)
        hosting.view.isUserInteractionEnabled = false
        model.onFocusModeChange = { [weak self] in self?.focusModeChanged() }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        videoView.addGestureRecognizer(pan)
        #endif
    }

    #if !os(tvOS)
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
    #endif

    // MARK: Playback lifecycle

    @MainActor
    func start() {
        statusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .readyToPlay else { return }
            Task { @MainActor in await self?.itemReady() }
        }

        controlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor in self?.model.update(status: status) }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in await self?.tick(time.seconds) }
        }
    }

    @MainActor
    private func itemReady() async {
        guard !started else { return }
        started = true
        statusObservation = nil

        await session.applySubtitleSelection(to: playerItem)

        let start = session.startSeconds
        if start > 0 {
            _ = await player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        player.play()
        await session.reportStart(positionSeconds: start)

        model.configure(
            chapters: session.chapters,
            trickplay: session.makeTrickplay(),
            asset: session.playMethod == .directPlay ? playerItem.asset : nil,
            subtitlesBurnedIn: session.subtitlesBurnedIn
        )
        await model.loadTracks(from: playerItem)
    }

    @MainActor
    private func tick(_ seconds: Double) async {
        let duration = playerItem.duration.seconds
        let buffered = playerItem.loadedTimeRanges
            .map(\.timeRangeValue)
            .first { $0.start.seconds <= seconds + 1 && $0.end.seconds >= seconds }
            .map { $0.end.seconds } ?? seconds
        model.update(time: seconds, itemDuration: duration, buffered: buffered)
        await report()
    }

    /// Reports progress every 10 seconds while playing, and straight away on pause.
    @MainActor
    private func report() async {
        guard started, !finished else { return }
        let isPaused = player.timeControlStatus == .paused
        guard Date().timeIntervalSince(lastReported) >= 10 || isPaused else { return }
        if isPaused, lastReported > Date().addingTimeInterval(-10) { return }
        lastReported = Date()
        await session.reportProgress(positionSeconds: player.currentTime().seconds, isPaused: isPaused)
    }

    @MainActor
    private func close() {
        if presentingViewController != nil, !isBeingDismissed {
            dismiss(animated: true)
        } else {
            finish()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            finish()
        }
    }

    @MainActor
    private func finish() {
        guard !finished else { return }
        finished = true
        #if os(tvOS)
        stopHold()
        #endif
        let position = player.currentTime().seconds
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        controlObservation = nil
        let session = session
        let onFinish = onFinish
        Task { @MainActor in
            await session.reportStopped(positionSeconds: position)
            onFinish()
        }
    }

    // MARK: Siri Remote

    #if os(tvOS)
    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if model.actionsActive, let hostingView = hosting?.view { return [hostingView] }
        return [videoView]
    }

    private func focusModeChanged() {
        let interactive = model.actionsActive
        hosting?.view.isUserInteractionEnabled = interactive
        videoView.acceptsFocus = !interactive
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    /// True while the button row (or a panel opened from it) has focus; the focus engine handles arrows then.
    private var buttonsHaveFocus: Bool { model.actionsActive }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            if pressBegan(press.type) {
                handledPresses.insert(press.type)
            } else {
                unhandled.insert(press)
            }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            if handledPresses.remove(press.type) != nil {
                pressEnded(press.type)
            } else {
                unhandled.insert(press)
            }
        }
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            if handledPresses.remove(press.type) != nil {
                if press.type == .leftArrow || press.type == .rightArrow { stopHold() }
            } else {
                unhandled.insert(press)
            }
        }
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    /// Whether this controller takes the press. Actions happen on release, except holds.
    private func pressBegan(_ type: UIPress.PressType) -> Bool {
        if buttonsHaveFocus { return type == .menu }
        switch type {
        case .leftArrow:
            startHold(direction: -1)
            return true
        case .rightArrow:
            startHold(direction: 1)
            return true
        case .menu, .select, .playPause, .upArrow, .downArrow:
            return true
        default:
            return false
        }
    }

    private func pressEnded(_ type: UIPress.PressType) {
        if buttonsHaveFocus {
            if type == .menu {
                if model.panel != nil {
                    model.panel = nil
                } else {
                    model.actionsActive = false
                    model.poke()
                }
            }
            return
        }
        switch type {
        case .select:
            if model.isScrubbing { model.commitScrub() } else { model.togglePlay() }
        case .playPause:
            model.togglePlay()
        case .leftArrow:
            endHold(direction: -1)
        case .rightArrow:
            endHold(direction: 1)
        case .upArrow:
            model.showControls()
        case .downArrow:
            if !model.isScrubbing { model.actionsActive = true }
        case .menu:
            if model.isScrubbing {
                model.cancelScrub()
            } else if model.controlsVisible {
                model.hideControls()
            } else {
                close()
            }
        default:
            break
        }
    }

    // Click = skip. Hold = scan, getting faster the longer it's held; let go to land in scrub mode
    // with a preview, then click to play from there.
    private func startHold(direction: Double) {
        stopHold()
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.startScan(direction: direction) }
        }
    }

    private func startScan(direction: Double) {
        holdTimer = nil
        model.beginScrub()
        scanStep = 2 * direction
        scanTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.moveScrub(by: self.scanStep)
                let grown = abs(self.scanStep) * 1.07
                self.scanStep = min(grown, 60) * direction
            }
        }
    }

    private func endHold(direction: Double) {
        let wasScanning = scanTimer != nil
        stopHold()
        guard !wasScanning else { return }
        if model.isScrubbing {
            model.moveScrub(by: 10 * direction)
        } else {
            model.skip(by: direction < 0 ? -model.skipBackSeconds : model.skipForwardSeconds)
        }
    }

    private func stopHold() {
        holdTimer?.invalidate()
        scanTimer?.invalidate()
        holdTimer = nil
        scanTimer = nil
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard !buttonsHaveFocus else { return }
        let translation = gesture.translation(in: videoView)
        switch gesture.state {
        case .began:
            panMode = .undecided
            lastPanX = 0
        case .changed:
            if panMode == .undecided {
                if abs(translation.x) > 50, abs(translation.x) > abs(translation.y) * 1.2 {
                    panMode = .scrub
                    lastPanX = translation.x
                    model.beginScrub()
                } else if translation.y > 90, abs(translation.y) > abs(translation.x) * 1.5 {
                    panMode = .done
                    if !model.isScrubbing { model.actionsActive = true }
                } else if translation.y < -90, abs(translation.y) > abs(translation.x) * 1.5 {
                    panMode = .done
                    model.showControls()
                }
                return
            }
            guard panMode == .scrub else { return }
            let dx = translation.x - lastPanX
            lastPanX = translation.x
            let speed = abs(gesture.velocity(in: videoView).x)
            model.moveScrub(by: Double(dx) * Self.secondsPerPoint(speed: speed))
        default:
            panMode = .undecided
        }
    }

    /// Slow, deliberate swipes move a few seconds for frame-accurate positioning;
    /// fast flicks accelerate sharply so the whole film is a few swipes away.
    private static func secondsPerPoint(speed: CGFloat) -> Double {
        let factor = min(1 + pow(Double(speed) / 500, 2), 40)
        return 0.03 * factor
    }
    #endif
}
