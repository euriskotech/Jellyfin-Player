import AVKit
import SwiftUI

/// Sizes for the player chrome. Apple TV is viewed from across the room, so everything is much bigger there.
enum PlayerMetrics {
    #if os(tvOS)
    static let mainButton: CGFloat = 120
    static let button: CGFloat = 96
    static let icon: CGFloat = 40
    static let mainIcon: CGFloat = 52
    static let edge: CGFloat = 90
    static let bar: CGFloat = 48
    static let barScrubbing: CGFloat = 60
    static let preview: CGFloat = 400
    static let title: Font = .system(size: 44, weight: .bold)
    static let time: Font = .system(size: 32, weight: .semibold).monospacedDigit()
    static let scrubTime: Font = .system(size: 40, weight: .bold).monospacedDigit()
    static let label: Font = .system(size: 24, weight: .medium)
    static let panelWidth: CGFloat = 640
    #else
    static let mainButton: CGFloat = 84
    static let button: CGFloat = 60
    static let icon: CGFloat = 24
    static let mainIcon: CGFloat = 36
    static let edge: CGFloat = 20
    static let bar: CGFloat = 32
    static let barScrubbing: CGFloat = 40
    static let preview: CGFloat = 220
    static let title: Font = .headline
    static let time: Font = .subheadline.weight(.semibold).monospacedDigit()
    static let scrubTime: Font = .title3.weight(.bold).monospacedDigit()
    static let label: Font = .caption.weight(.medium)
    static let panelWidth: CGFloat = 340
    #endif
}

struct PlayerOverlay: View {
    @Bindable var model: PlayerModel

    var body: some View {
        ZStack {
            #if !os(tvOS)
            TouchSurface(model: model)
            #endif

            if (model.controlsVisible || model.isScrubbing), model.problem == nil {
                chrome
                    .transition(.opacity)
            }

            if model.showsSpinner {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .allowsHitTesting(false)
            }

            if let problem = model.problem {
                Color.black.opacity(0.55).ignoresSafeArea()
                ProblemCard(model: model, problem: problem)
                    .transition(.opacity)
            }

            if let panel = model.panel {
                HStack {
                    Spacer()
                    PlayerPanel(model: model, panel: panel)
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.controlsVisible)
        .animation(.easeInOut(duration: 0.25), value: model.panel)
        .animation(.easeInOut(duration: 0.25), value: model.problem)
        .animation(.easeInOut(duration: 0.2), value: model.actionsActive)
        .foregroundStyle(.white)
    }

    private var chrome: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 220)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 420)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                #if !os(tvOS)
                if !model.isScrubbing {
                    CenterTransport(model: model)
                }
                Spacer()
                #endif
                bottomBar
            }
            .padding(.horizontal, PlayerMetrics.edge)
            .padding(.vertical, PlayerMetrics.edge / 2)
        }
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 16) {
            #if !os(tvOS)
            PlayerIconButton(systemImage: "xmark", label: nil, size: 48, iconSize: 20) { model.close() }
            #endif
            VStack(alignment: .leading, spacing: 4) {
                Text(model.title).font(PlayerMetrics.title).lineLimit(1)
                if let subtitle = model.subtitle {
                    Text(subtitle).font(PlayerMetrics.label).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
            Spacer()
            #if !os(tvOS)
            AirPlayButton()
                .frame(width: 48, height: 48)
            #endif
        }
    }

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 18) {
            #if os(tvOS)
            if model.actionsActive {
                // Press up from the buttons to land on the bar; click it to start scrubbing.
                Button { model.beginScrub() } label: { Timeline(model: model) }
                    .buttonStyle(TimelineButtonStyle())
            } else {
                Timeline(model: model)
            }
            #else
            Timeline(model: model)
            #endif
            timesRow
            #if os(tvOS)
            if model.actionsActive {
                ActionRow(model: model)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                hint
            }
            #else
            HStack {
                Spacer()
                ActionRow(model: model)
            }
            #endif
        }
    }

    private var timesRow: some View {
        HStack {
            Text(PlayerModel.format(model.displayTime))
                .font(model.isScrubbing ? PlayerMetrics.scrubTime : PlayerMetrics.time)
            Spacer()
            if let chapter = model.currentChapter, !chapter.name.isEmpty {
                Text(chapter.name).font(PlayerMetrics.label).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                Spacer()
            }
            Text("-" + PlayerModel.format(max(model.duration - model.displayTime, 0)))
                .font(PlayerMetrics.time)
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    #if os(tvOS)
    private var hint: some View {
        HStack(spacing: 40) {
            if model.isScrubbing {
                HintLabel(systemImage: "hand.tap", text: "Click to play from here")
                HintLabel(systemImage: "arrow.left.and.right", text: "Click left or right for \u{00B1}10s")
                HintLabel(systemImage: "chevron.backward.circle", text: "Back to cancel")
            } else {
                HintLabel(systemImage: "hand.draw", text: "Swipe to scrub")
                HintLabel(systemImage: "arrow.left.and.right", text: "Click left/right to skip \(Int(model.skipBackSeconds))s/\(Int(model.skipForwardSeconds))s")
                HintLabel(systemImage: "chevron.down", text: "Swipe down for subtitles, audio and more")
            }
        }
        .font(PlayerMetrics.label)
        .foregroundStyle(.white.opacity(0.7))
    }
    #endif
}

/// What went wrong, what the server was doing, and what to try next.
private struct ProblemCard: View {
    let model: PlayerModel
    let problem: PlayerProblem

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: problem.canKeepWaiting ? "hourglass" : "exclamationmark.triangle.fill")
                .font(.system(size: 44))
            Text(problem.title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            Text(problem.detail)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            buttons
                .padding(.top, 8)
        }
        .padding(36)
        .frame(maxWidth: 820)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
        .environment(\.colorScheme, .dark)
        .padding(40)
    }

    private var buttons: some View {
        ViewThatFits {
            HStack(spacing: 20) { buttonList }
            VStack(spacing: 14) { buttonList }
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    @ViewBuilder private var buttonList: some View {
        if let retryLabel = problem.retryLabel {
            Button(retryLabel) { model.retry() }
                .buttonStyle(.borderedProminent)
        }
        if problem.canKeepWaiting {
            Button("Keep Waiting") { model.keepWaiting() }
                .buttonStyle(.bordered)
        }
        Button("Close") { model.close() }
            .buttonStyle(.bordered)
    }
}

private struct HintLabel: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label(text, systemImage: systemImage)
    }
}

// MARK: Timeline

#if os(tvOS)
/// Outlines the bar when it has focus, with a reminder that clicking starts scrubbing.
private struct TimelineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TimelineButtonBody(configuration: configuration)
    }
}

private struct TimelineButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 24).fill(.white.opacity(isFocused ? 0.15 : 0))
                    RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(isFocused ? 0.9 : 0), lineWidth: 4)
                }
            }
            .overlay(alignment: .top) {
                if isFocused {
                    Label("Click to scrub", systemImage: "hand.tap")
                        .font(PlayerMetrics.label)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.6), in: Capsule())
                        .offset(y: -48)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}
#endif

/// The progress bar. Grows while scrubbing and shows a preview frame above the scrub position.
private struct Timeline: View {
    @Bindable var model: PlayerModel
    #if !os(tvOS)
    @State private var dragStartX: CGFloat?
    @State private var lastX: CGFloat = 0
    #endif

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = model.isScrubbing ? PlayerMetrics.barScrubbing : PlayerMetrics.bar
            let x = width * model.progress

            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25)).frame(height: height)
                if model.duration > 0 {
                    Capsule().fill(.white.opacity(0.35))
                        .frame(width: width * min(model.bufferedTime / model.duration, 1), height: height)
                }
                Capsule().fill(.white).frame(width: max(x, height), height: height)

                // Chapter marks.
                ForEach(model.chapters.dropFirst()) { chapter in
                    if model.duration > 0 {
                        Rectangle()
                            .fill(.black.opacity(0.6))
                            .frame(width: 3, height: height)
                            .offset(x: width * chapter.start / model.duration - 1.5)
                    }
                }

                // Where playback was before the scrub started.
                if model.isScrubbing, model.duration > 0 {
                    Capsule()
                        .fill(.white.opacity(0.6))
                        .frame(width: 4, height: height + 16)
                        .offset(x: width * model.currentTime / model.duration - 2)
                }

                Circle()
                    .fill(.white)
                    .frame(width: height + 16, height: height + 16)
                    .shadow(radius: 4)
                    .offset(x: x - (height + 16) / 2)

                if model.isScrubbing {
                    ScrubPreview(model: model)
                        .position(x: previewX(x, width: width), y: -previewHeight / 2 - 30)
                }
            }
            .frame(width: width, height: geometry.size.height)
            #if !os(tvOS)
            .contentShape(Rectangle())
            .gesture(drag(width: width))
            #endif
        }
        .frame(height: PlayerMetrics.barScrubbing + 28)
        .animation(.easeOut(duration: 0.15), value: model.isScrubbing)
    }

    private var previewHeight: CGFloat {
        model.hasPreviews ? PlayerMetrics.preview * 9 / 16 + 60 : 60
    }

    private func previewX(_ x: CGFloat, width: CGFloat) -> CGFloat {
        let half = PlayerMetrics.preview / 2
        return min(max(x, half), max(width - half, half))
    }

    #if !os(tvOS)
    /// Drag along the bar to scrub. Moving the finger up, away from the bar, slows the scrub down for precision.
    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard width > 0, model.duration > 0 else { return }
                if dragStartX == nil {
                    model.beginScrub()
                    dragStartX = value.location.x
                    lastX = value.location.x
                    model.scrubTo(Double(value.location.x / width) * model.duration)
                    return
                }
                let distance = abs(value.translation.height)
                let (factor, label): (Double, String?) = switch distance {
                case ..<60: (1, nil)
                case ..<140: (0.5, "Half-speed scrubbing")
                case ..<220: (0.25, "Quarter-speed scrubbing")
                default: (0.1, "Fine scrubbing")
                }
                model.setScrubPrecision(label)
                let dx = value.location.x - lastX
                lastX = value.location.x
                model.moveScrub(by: Double(dx / width) * model.duration * factor)
            }
            .onEnded { _ in
                dragStartX = nil
                model.commitScrub()
            }
    }
    #endif
}

private struct ScrubPreview: View {
    let model: PlayerModel

    var body: some View {
        VStack(spacing: 8) {
            if model.hasPreviews {
                Group {
                    if let image = model.scrubPreview {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Color.black.opacity(0.6)
                    }
                }
                .frame(width: PlayerMetrics.preview, height: PlayerMetrics.preview * 9 / 16)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white, lineWidth: 3))
                .shadow(radius: 10)
            }
            VStack(spacing: 2) {
                Text(PlayerModel.format(model.scrubTime)).font(PlayerMetrics.scrubTime)
                if let precision = model.scrubPrecision {
                    Text(precision).font(PlayerMetrics.label)
                } else if let chapter = model.currentChapter, !chapter.name.isEmpty {
                    Text(chapter.name).font(PlayerMetrics.label).lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.black.opacity(0.6), in: Capsule())
        }
        .allowsHitTesting(false)
    }
}

// MARK: Buttons

/// Big round icon buttons. On Apple TV the focused one turns solid white and grows, so it's obvious from the sofa.
struct PlayerButtonStyle: ButtonStyle {
    var size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        PlayerButtonBody(configuration: configuration, size: size)
    }
}

private struct PlayerButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            .frame(width: size, height: size)
            .foregroundStyle(isFocused ? Color.black : Color.white)
            .background {
                Circle().fill(isFocused ? AnyShapeStyle(Color.white) : AnyShapeStyle(Material.ultraThinMaterial))
            }
            .overlay { Circle().stroke(.white.opacity(isFocused ? 0 : 0.25), lineWidth: 1) }
            .scaleEffect(configuration.isPressed ? 0.92 : (isFocused ? 1.18 : 1))
            .shadow(color: .black.opacity(isFocused ? 0.5 : 0), radius: 16, y: 8)
            .animation(.easeOut(duration: 0.15), value: isFocused)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct PlayerIconButton: View {
    let systemImage: String
    let label: String?
    var size: CGFloat = PlayerMetrics.button
    var iconSize: CGFloat = PlayerMetrics.icon
    let action: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .semibold))
            }
            .buttonStyle(PlayerButtonStyle(size: size))
            .accessibilityLabel(label ?? systemImage)
            #if os(tvOS)
            if let label {
                Text(label).font(PlayerMetrics.label).foregroundStyle(.white.opacity(0.85))
            }
            #endif
        }
    }
}

#if !os(tvOS)
/// Large skip back / play / skip forward in the middle of the screen (iPhone and iPad).
private struct CenterTransport: View {
    let model: PlayerModel

    var body: some View {
        HStack(spacing: 56) {
            PlayerIconButton(systemImage: skipImage("gobackward", model.skipBackSeconds), label: "Back \(Int(model.skipBackSeconds)) seconds") {
                model.skip(by: -model.skipBackSeconds)
            }
            PlayerIconButton(
                systemImage: model.isPlaying ? "pause.fill" : "play.fill",
                label: model.isPlaying ? "Pause" : "Play",
                size: PlayerMetrics.mainButton,
                iconSize: PlayerMetrics.mainIcon
            ) { model.togglePlay() }
            PlayerIconButton(systemImage: skipImage("goforward", model.skipForwardSeconds), label: "Forward \(Int(model.skipForwardSeconds)) seconds") {
                model.skip(by: model.skipForwardSeconds)
            }
        }
    }
}

/// Taps on the video: single tap shows/hides the controls, double tap on either side skips.
/// A sideways swipe anywhere on the video scrubs finely (a full-width swipe is about three minutes).
private struct TouchSurface: View {
    let model: PlayerModel
    @State private var swipeScrubbing: Bool?
    @State private var lastX: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                zone(side: -1)
                Color.clear.contentShape(Rectangle())
                    .frame(width: geometry.size.width * 0.2)
                    .onTapGesture { model.toggleControls() }
                zone(side: 1)
            }
            .gesture(swipe(width: geometry.size.width))
        }
        .ignoresSafeArea()
    }

    private func swipe(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard width > 0, model.duration > 0 else { return }
                if swipeScrubbing == nil {
                    let horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.5
                    swipeScrubbing = horizontal
                    guard horizontal else { return }
                    model.beginScrub()
                    model.setScrubPrecision("Swipe scrubbing")
                    lastX = value.location.x
                    return
                }
                guard swipeScrubbing == true else { return }
                let dx = value.location.x - lastX
                lastX = value.location.x
                model.moveScrub(by: Double(dx / width) * 180)
            }
            .onEnded { _ in
                if swipeScrubbing == true { model.commitScrub() }
                swipeScrubbing = nil
            }
    }

    private func zone(side: Int) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                model.skip(by: side < 0 ? -model.skipBackSeconds : model.skipForwardSeconds)
            }
            .onTapGesture { model.toggleControls() }
    }
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif

/// SF Symbols has skip icons for 5, 10, 15, 30, 45, 60, 75 and 90 seconds; other values get the plain arrow.
func skipImage(_ base: String, _ seconds: Double) -> String {
    let supported = [5, 10, 15, 30, 45, 60, 75, 90]
    let value = Int(seconds)
    return supported.contains(value) ? "\(base).\(value)" : base
}

// MARK: Action row

/// Apple TV: the row you swipe down into. iPhone/iPad: the small row above the timeline's right edge.
private struct ActionRow: View {
    let model: PlayerModel
    #if os(tvOS)
    @FocusState private var focused: Item?
    #endif

    enum Item: Hashable { case back, play, forward, chapters, subtitles, audio, speed, restart }

    var body: some View {
        HStack(spacing: PlayerMetrics.edge / 2) {
            #if os(tvOS)
            button(.back, skipImage("gobackward", model.skipBackSeconds), "Back \(Int(model.skipBackSeconds))s") {
                model.skip(by: -model.skipBackSeconds)
            }
            button(.play, model.isPlaying ? "pause.fill" : "play.fill", model.isPlaying ? "Pause" : "Play") {
                model.togglePlay()
            }
            button(.forward, skipImage("goforward", model.skipForwardSeconds), "Forward \(Int(model.skipForwardSeconds))s") {
                model.skip(by: model.skipForwardSeconds)
            }
            Spacer().frame(width: 30)
            #endif

            if !model.chapters.isEmpty {
                button(.chapters, "list.bullet.rectangle", "Chapters") { model.panel = .chapters }
            }
            button(.subtitles, "captions.bubble", "Subtitles") { model.panel = .subtitles }
            if model.audioOptions.count > 1 {
                button(.audio, "speaker.wave.2", "Audio") { model.panel = .audio }
            }
            button(.speed, "gauge.with.dots.needle.67percent", "Speed") { model.panel = .speed }

            #if os(tvOS)
            button(.restart, "backward.end.fill", "Restart") { model.restart() }
            #endif
        }
        #if os(tvOS)
        .focusSection()
        .defaultFocus($focused, .play)
        .onAppear { focused = .play }
        #endif
    }

    @ViewBuilder
    private func button(_ item: Item, _ systemImage: String, _ label: String, action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        PlayerIconButton(systemImage: systemImage, label: label, action: action)
            .focused($focused, equals: item)
        #else
        PlayerIconButton(systemImage: systemImage, label: label, size: 48, iconSize: 20, action: action)
        #endif
    }
}

// MARK: Panel

/// Side panel listing subtitle tracks, audio tracks, speeds or chapters, with big focusable rows.
private struct PlayerPanel: View {
    let model: PlayerModel
    let panel: PlayerModel.Panel
    @FocusState private var focusedRow: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(panel.title).font(PlayerMetrics.title)
                Spacer()
                #if !os(tvOS)
                Button { model.panel = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2)
                }
                .buttonStyle(.plain)
                #endif
            }
            ScrollView {
                VStack(spacing: 8) { rows }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 8)
            }
            #if os(tvOS)
            Text("Press Back to close").font(PlayerMetrics.label).foregroundStyle(.white.opacity(0.6))
            #endif
        }
        .padding(PlayerMetrics.edge / 2)
        .frame(width: PlayerMetrics.panelWidth)
        .frame(maxHeight: .infinity)
        .background(Material.ultraThinMaterial)
        .background(Color.black.opacity(0.4))
        #if os(tvOS)
        .focusSection()
        .onAppear { focusedRow = selectedKey ?? firstKey }
        #endif
    }

    /// Row keys, so the panel opens with focus on the current choice.
    private var selectedKey: String? {
        switch panel {
        case .subtitles: model.selectedSubtitle.map { "s\($0)" } ?? "off"
        case .audio: model.selectedAudio.map { "a\($0)" }
        case .speed: "r\(model.rate)"
        case .chapters: model.currentChapter.map { "c\($0.start)" }
        }
    }

    private var firstKey: String? {
        switch panel {
        case .subtitles: "off"
        case .audio: model.audioOptions.first.map { "a\($0.id)" }
        case .speed: "r1.0"
        case .chapters: model.chapters.first.map { "c\($0.start)" }
        }
    }

    @ViewBuilder
    private var rows: some View {
        switch panel {
        case .subtitles:
            if model.subtitlesBurnedIn {
                Text("These subtitles are part of the picture for this video, so they can't be changed during playback. Pick another track before pressing Play.")
                    .font(PlayerMetrics.label)
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                PanelRow(title: "Off", selected: model.selectedSubtitle == nil) {
                    model.selectSubtitle(nil)
                    model.panel = nil
                }
                .focused($focusedRow, equals: "off")
                ForEach(model.subtitleOptions) { option in
                    PanelRow(title: option.name, selected: model.selectedSubtitle == option.id) {
                        model.selectSubtitle(option.id)
                        model.panel = nil
                    }
                    .focused($focusedRow, equals: "s\(option.id)")
                }
            }
        case .audio:
            ForEach(model.audioOptions) { option in
                PanelRow(title: option.name, selected: model.selectedAudio == option.id) {
                    model.selectAudio(option.id)
                    model.panel = nil
                }
                .focused($focusedRow, equals: "a\(option.id)")
            }
        case .speed:
            ForEach(PlayerModel.speeds, id: \.self) { speed in
                PanelRow(title: speed == 1 ? "Normal" : String(format: "%gx", speed), selected: model.rate == speed) {
                    model.setRate(speed)
                    model.panel = nil
                }
                .focused($focusedRow, equals: "r\(speed)")
            }
        case .chapters:
            ForEach(model.chapters) { chapter in
                PanelRow(
                    title: chapter.name.isEmpty ? "Chapter" : chapter.name,
                    detail: PlayerModel.format(chapter.start),
                    selected: model.currentChapter == chapter
                ) {
                    model.jump(to: chapter)
                    model.panel = nil
                }
                .focused($focusedRow, equals: "c\(chapter.start)")
            }
        }
    }
}

private struct PanelRow: View {
    let title: String
    var detail: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: "checkmark")
                    .opacity(selected ? 1 : 0)
                    .fontWeight(.bold)
                Text(title).lineLimit(2).multilineTextAlignment(.leading)
                Spacer()
                if let detail {
                    Text(detail).monospacedDigit().opacity(0.7)
                }
            }
        }
        .buttonStyle(PanelRowStyle())
    }
}

private struct PanelRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PanelRowBody(configuration: configuration)
    }
}

private struct PanelRowBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            #if os(tvOS)
            .font(.system(size: 30, weight: .semibold))
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            #else
            .font(.body.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            #endif
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(isFocused ? Color.black : Color.white)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isFocused ? Color.white : Color.white.opacity(configuration.isPressed ? 0.25 : 0.08))
            )
            .scaleEffect(isFocused ? 1.04 : 1)
            .animation(.easeOut(duration: 0.12), value: isFocused)
    }
}
