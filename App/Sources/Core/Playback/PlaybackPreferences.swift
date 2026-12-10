import Foundation
import JellyfinAPI
import Observation

/// When subtitles should come on by themselves.
enum SubtitleMode: String, CaseIterable, Identifiable {
    case off
    case forcedOnly
    case foreignAudio
    case always

    var id: Self { self }

    var title: String {
        switch self {
        case .off: "Off"
        case .forcedOnly: "Forced only"
        case .foreignAudio: "When audio isn't in my language"
        case .always: "Always"
        }
    }

    var explanation: String {
        switch self {
        case .off: "Subtitles stay off unless you pick a track."
        case .forcedOnly: "Only forced subtitles, such as translations of foreign dialogue."
        case .foreignAudio: "Full subtitles when the audio isn't in your subtitle language; otherwise only forced ones."
        case .always: "Subtitles in your language whenever there are some."
        }
    }
}

/// Which player plays a film.
enum PlayerEngineChoice: String, CaseIterable, Identifiable {
    /// Apple's player for files it can play as they are, the built-in player for everything else.
    case automatic
    /// Always the built-in player (mpv), which plays almost any file straight from the server.
    case builtIn
    /// Always Apple's player, with the server repackaging or converting what it can't play.
    case apple

    var id: Self { self }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .builtIn: "Built-in player"
        case .apple: "Apple player"
        }
    }

    var explanation: String {
        switch self {
        case .automatic: "MP4 and MOV files play in Apple's player. Everything else, such as MKV with DTS or TrueHD sound, plays in the built-in player straight from the server, with no conversion."
        case .builtIn: "Every film plays in the built-in player straight from the server, with no conversion."
        case .apple: "Every film plays in Apple's player. Files it can't play are repackaged or converted by the server, which needs working transcoding on the server."
        }
    }
}

/// Per-user audio and subtitle defaults, stored on this device and applied to every play.
@MainActor
@Observable
final class PlaybackPreferences {
    private let defaults = UserDefaults.standard
    private let accountID: String

    var audioLanguage: String {
        didSet { defaults.set(audioLanguage, forKey: key("audio-language")) }
    }

    var subtitleLanguage: String {
        didSet { defaults.set(subtitleLanguage, forKey: key("subtitle-language")) }
    }

    var subtitleMode: SubtitleMode {
        didSet { defaults.set(subtitleMode.rawValue, forKey: key("subtitle-mode")) }
    }

    /// Seconds jumped by a click left (back) or right (forward) on the remote, or the skip buttons.
    var skipBackSeconds: Int {
        didSet { defaults.set(skipBackSeconds, forKey: key("skip-back")) }
    }

    var skipForwardSeconds: Int {
        didSet { defaults.set(skipForwardSeconds, forKey: key("skip-forward")) }
    }

    static let skipChoices = [5, 10, 15, 30, 60]

    var engine: PlayerEngineChoice {
        didSet { defaults.set(engine.rawValue, forKey: key("player-engine")) }
    }

    /// First run takes its defaults from the user's Jellyfin settings, then the device language.
    init(accountID: String, configuration: UserConfiguration?) {
        self.accountID = accountID
        let stored = { (name: String) in UserDefaults.standard.string(forKey: "\(accountID)|\(name)") }

        audioLanguage = stored("audio-language")
            ?? Languages.normalise(configuration?.audioLanguagePreference)
            ?? Languages.deviceDefault
        subtitleLanguage = stored("subtitle-language")
            ?? Languages.normalise(configuration?.subtitleLanguagePreference)
            ?? Languages.deviceDefault

        let storedInt = { (name: String) in UserDefaults.standard.object(forKey: "\(accountID)|\(name)") as? Int }
        skipBackSeconds = storedInt("skip-back") ?? 10
        skipForwardSeconds = storedInt("skip-forward") ?? 30
        engine = stored("player-engine").flatMap(PlayerEngineChoice.init(rawValue:)) ?? .automatic

        if let raw = stored("subtitle-mode"), let mode = SubtitleMode(rawValue: raw) {
            subtitleMode = mode
        } else {
            switch configuration?.subtitleMode {
            case .always: subtitleMode = .always
            case .smart: subtitleMode = .foreignAudio
            case .some(.none): subtitleMode = .off
            // Jellyfin's "Default" follows whatever the file is flagged with, which is how
            // subtitles end up switching themselves on. Forced-only is the safer starting point.
            default: subtitleMode = .forcedOnly
            }
        }
    }

    private func key(_ name: String) -> String { "\(accountID)|\(name)" }
}
