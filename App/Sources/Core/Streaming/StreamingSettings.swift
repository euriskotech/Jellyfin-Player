import Foundation
import Observation

/// Where-to-watch settings. Shared by everyone on this device, since the API key and country are the same for all.
@MainActor
@Observable
final class StreamingSettings {
    private let defaults = UserDefaults.standard
    private static let keychainKey = "tmdb-api-key"

    /// Show streaming logos, the library switch and the streaming rows.
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: "streaming-enabled") }
    }

    /// Services turned off in Settings (stored this way round so new services start switched on).
    var hiddenServices: Set<String> {
        didSet { defaults.set(Array(hiddenServices), forKey: "streaming-hidden-services") }
    }

    /// The services to show, in the app's standard order.
    var services: [StreamingService] {
        StreamingService.allCases.filter { !hiddenServices.contains($0.rawValue) }
    }

    func isShown(_ service: StreamingService) -> Bool { !hiddenServices.contains(service.rawValue) }

    func setShown(_ shown: Bool, _ service: StreamingService) {
        if shown { hiddenServices.remove(service.rawValue) } else { hiddenServices.insert(service.rawValue) }
    }

    /// Two-letter country code for availability, e.g. "GB".
    var region: String {
        didSet { defaults.set(region, forKey: "streaming-region") }
    }

    /// A key typed in Settings. Overrides one built into the app.
    var apiKey: String {
        didSet {
            let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { Keychain.remove(Self.keychainKey) } else { Keychain.set(trimmed, for: Self.keychainKey) }
        }
    }

    init() {
        isEnabled = defaults.object(forKey: "streaming-enabled") as? Bool ?? true
        hiddenServices = Set(defaults.stringArray(forKey: "streaming-hidden-services") ?? [])
        region = defaults.string(forKey: "streaming-region") ?? Locale.current.region?.identifier ?? "GB"
        apiKey = Keychain.string(for: Self.keychainKey) ?? ""
    }

    /// Key set at build time through Config/Secrets.xcconfig, so Apple TV doesn't need one typed in.
    static let builtInKey: String? = {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "TMDBAPIKey") as? String else { return nil }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.hasPrefix("$(") ? nil : trimmed
    }()

    var effectiveKey: String? {
        let typed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? Self.builtInKey : typed
    }

    var hasBuiltInKey: Bool { Self.builtInKey != nil }

    /// Countries offered in Settings, with the current one kept even if it isn't listed.
    var regionChoices: [String] {
        let common = ["GB", "IE", "US", "CA", "AU", "NZ", "DE", "FR", "ES", "IT", "NL", "SE", "NO", "DK"]
        return common.contains(region) ? common : [region] + common
    }

    static func regionName(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }
}
