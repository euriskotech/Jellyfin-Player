import Observation
import SwiftUI

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "Match Device"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case jellyfin, blue, teal, green, yellow, orange, red, pink

    var id: Self { self }

    var title: String {
        switch self {
        case .jellyfin: "Jellyfin Purple"
        default: rawValue.capitalized
        }
    }

    var color: Color {
        switch self {
        case .jellyfin: Color(red: 0.667, green: 0.392, blue: 0.902)
        case .blue: .blue
        case .teal: .teal
        case .green: .green
        case .yellow: .yellow
        case .orange: .orange
        case .red: .red
        case .pink: .pink
        }
    }
}

enum CardSize: String, CaseIterable, Identifiable {
    case small, medium, large

    var id: Self { self }
    var title: String { rawValue.capitalized }

    var scale: CGFloat {
        switch self {
        case .small: 0.8
        case .medium: 1
        case .large: 1.25
        }
    }
}

/// A row on the home screen. Recently Added rows are one per library.
enum HomeSection: Hashable, Identifiable {
    /// A big carousel of random films and shows from Jellyfin and owned on Apple.
    case randomPicks
    case libraries
    case continueWatching
    case nextUp
    case favourites
    case recentlyAdded(libraryID: String)
    /// Popular on a streaming service and not in the Jellyfin library.
    case notInLibrary(StreamingService)

    var id: String {
        switch self {
        case .randomPicks: "random-picks"
        case .libraries: "libraries"
        case .continueWatching: "continue-watching"
        case .nextUp: "next-up"
        case .favourites: "favourites"
        case let .recentlyAdded(libraryID): "latest:\(libraryID)"
        case let .notInLibrary(service): "\(service.rawValue)-not-in-library"
        }
    }

    init?(id: String) {
        switch id {
        case "random-picks": self = .randomPicks
        case "libraries": self = .libraries
        case "continue-watching": self = .continueWatching
        case "next-up": self = .nextUp
        case "favourites": self = .favourites
        default:
            if id.hasSuffix("-not-in-library"),
               let service = StreamingService(rawValue: String(id.dropLast("-not-in-library".count))) {
                self = .notInLibrary(service)
                return
            }
            guard id.hasPrefix("latest:") else { return nil }
            self = .recentlyAdded(libraryID: String(id.dropFirst("latest:".count)))
        }
    }

    static let fixed: [HomeSection] = [.randomPicks, .continueWatching, .nextUp, .libraries, .favourites]
}

/// Per-user look and home screen layout, stored on this device.
@MainActor
@Observable
final class AppearanceSettings {
    private let defaults = UserDefaults.standard
    private let accountID: String

    var theme: ThemeMode {
        didSet { defaults.set(theme.rawValue, forKey: key("theme")) }
    }

    var accent: AccentChoice {
        didSet { defaults.set(accent.rawValue, forKey: key("accent")) }
    }

    var cardSize: CardSize {
        didSet { defaults.set(cardSize.rawValue, forKey: key("card-size")) }
    }

    /// Colour film and show pages from their artwork. Off gives them a neutral dark look.
    var artworkColours: Bool {
        didSet { defaults.set(artworkColours, forKey: key("artwork-colours")) }
    }

    /// Saved order of home rows, by id. Rows not in here yet (such as a new library) go at the end.
    private(set) var sectionOrder: [String] {
        didSet { defaults.set(sectionOrder, forKey: key("home-order")) }
    }

    private(set) var hiddenSections: Set<String> {
        didSet { defaults.set(Array(hiddenSections), forKey: key("home-hidden")) }
    }

    init(accountID: String) {
        self.accountID = accountID
        let store = UserDefaults.standard
        let prefix = "\(accountID)|"
        theme = store.string(forKey: prefix + "theme").flatMap(ThemeMode.init(rawValue:)) ?? .system
        accent = store.string(forKey: prefix + "accent").flatMap(AccentChoice.init(rawValue:)) ?? .jellyfin
        cardSize = store.string(forKey: prefix + "card-size").flatMap(CardSize.init(rawValue:)) ?? .medium
        artworkColours = store.object(forKey: prefix + "artwork-colours") as? Bool ?? true
        sectionOrder = store.stringArray(forKey: prefix + "home-order") ?? []
        hiddenSections = Set(store.stringArray(forKey: prefix + "home-hidden") ?? [])
    }

    /// Every available row in the user's order, shown or not.
    /// Random Picks goes at the top for someone who already arranged their rows before it existed.
    func orderedSections(available: [HomeSection]) -> [HomeSection] {
        let byID = Dictionary(available.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let saved = sectionOrder.compactMap { byID[$0] }
        let savedIDs = Set(saved.map(\.id))
        let new = available.filter { !savedIDs.contains($0.id) }
        let top = new.filter { $0 == .randomPicks }
        return top + saved + new.filter { $0 != .randomPicks }
    }

    /// The rows to draw on the home screen, in order.
    func visibleSections(available: [HomeSection]) -> [HomeSection] {
        orderedSections(available: available).filter { !hiddenSections.contains($0.id) }
    }

    func isVisible(_ section: HomeSection) -> Bool {
        !hiddenSections.contains(section.id)
    }

    func setVisible(_ visible: Bool, for section: HomeSection) {
        if visible { hiddenSections.remove(section.id) } else { hiddenSections.insert(section.id) }
    }

    func move(in available: [HomeSection], fromOffsets source: IndexSet, toOffset destination: Int) {
        var ordered = orderedSections(available: available)
        ordered.move(fromOffsets: source, toOffset: destination)
        sectionOrder = ordered.map(\.id)
    }

    func move(_ section: HomeSection, by offset: Int, in available: [HomeSection]) {
        var ordered = orderedSections(available: available)
        guard let index = ordered.firstIndex(of: section) else { return }
        let target = index + offset
        guard ordered.indices.contains(target) else { return }
        ordered.swapAt(index, target)
        sectionOrder = ordered.map(\.id)
    }

    func resetHome() {
        sectionOrder = []
        hiddenSections = []
    }

    private func key(_ name: String) -> String { "\(accountID)|\(name)" }
}

private struct CardScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// Multiplier for poster and card sizes, from Settings > Appearance.
    var cardScale: CGFloat {
        get { self[CardScaleKey.self] }
        set { self[CardScaleKey.self] = newValue }
    }
}
