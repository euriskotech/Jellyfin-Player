import CoreImage
import Foundation
import JellyfinAPI
import SwiftUI

/// Colours for a film or show page, taken from its artwork.
struct ArtworkTheme: Equatable {
    /// Page background at the top, and where the hero image fades to.
    var background: Color
    /// Darker shade the page fades to further down.
    var deepBackground: Color
    /// Bright colour for buttons and the selected season or version. Nil keeps the app's accent.
    var accent: Color?

    /// Charcoal look for artwork with no colour, or when artwork colours are off.
    static let neutral = ArtworkTheme(
        background: Color(hue: 0, saturation: 0, brightness: 0.12),
        deepBackground: Color(hue: 0, saturation: 0, brightness: 0.05),
        accent: nil
    )

    init(background: Color, deepBackground: Color, accent: Color?) {
        self.background = background
        self.deepBackground = deepBackground
        self.accent = accent
    }

    /// Builds a theme around one colour, keeping its hue but making it dark enough for white text.
    init(red: Double, green: Double, blue: Double) {
        let (hue, saturation, brightness) = Self.hsb(red: red, green: green, blue: blue)
        guard saturation > 0.12, brightness > 0.06 else {
            self = .neutral
            return
        }
        let backgroundSaturation = min(max(saturation, 0.35), 0.8)
        background = Color(hue: hue, saturation: backgroundSaturation, brightness: 0.22)
        deepBackground = Color(hue: hue, saturation: backgroundSaturation, brightness: 0.08)
        accent = Color(hue: hue, saturation: min(max(saturation, 0.45), 0.7), brightness: 1)
    }

    var backgroundGradient: LinearGradient {
        LinearGradient(colors: [background, deepBackground], startPoint: .top, endPoint: .bottom)
    }

    // MARK: Loading

    /// Works out the theme for an item: from Jellyfin's blur hash when it has one (no download),
    /// otherwise from the average colour of a small copy of the artwork.
    static func load(for item: BaseItemDto, client: JellyfinClient) async -> ArtworkTheme {
        if let hash = blurHash(for: item), let rgb = averageColour(blurHash: hash) {
            return ArtworkTheme(red: rgb.red, green: rgb.green, blue: rgb.blue)
        }
        let url = client.backdropURL(for: item, maxWidth: 120) ?? client.posterURL(for: item, maxWidth: 120)
        if let url, let rgb = await averageColour(imageAt: url) {
            return ArtworkTheme(red: rgb.red, green: rgb.green, blue: rgb.blue)
        }
        return .neutral
    }

    /// Works out the theme from the average colour of an image, such as a small TMDB backdrop.
    static func load(imageURL: URL?) async -> ArtworkTheme {
        guard let imageURL, let rgb = await averageColour(imageAt: imageURL) else { return .neutral }
        return ArtworkTheme(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// The blur hash of the backdrop shown at the top of the page, else any backdrop or poster.
    private static func blurHash(for item: BaseItemDto) -> String? {
        let hashes = item.imageBlurHashes
        if let tag = item.backdropImageTags?.first ?? item.parentBackdropImageTags?.first,
           let hash = hashes?.backdrop?[tag] {
            return hash
        }
        return hashes?.backdrop?.values.first ?? hashes?.primary?.values.first
    }

    private static let base83 = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~")

    /// A blur hash stores the image's average colour in characters 2 to 5, as a base-83 sRGB value.
    static func averageColour(blurHash: String) -> (red: Double, green: Double, blue: Double)? {
        let characters = Array(blurHash)
        guard characters.count >= 6 else { return nil }
        var value = 0
        for character in characters[2..<6] {
            guard let digit = base83.firstIndex(of: character) else { return nil }
            value = value * 83 + digit
        }
        return (
            Double((value >> 16) & 255) / 255,
            Double((value >> 8) & 255) / 255,
            Double(value & 255) / 255
        )
    }

    private static func averageColour(imageAt url: URL) async -> (red: Double, green: Double, blue: Double)? {
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let image = CIImage(data: data),
              let filter = CIFilter(name: "CIAreaAverage", parameters: [
                  kCIInputImageKey: image,
                  kCIInputExtentKey: CIVector(cgRect: image.extent),
              ]),
              let output = filter.outputImage
        else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(
            output,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: nil
        )
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }

    private static func hsb(red: Double, green: Double, blue: Double) -> (Double, Double, Double) {
        let maximum = max(red, green, blue)
        let minimum = min(red, green, blue)
        let delta = maximum - minimum
        var hue = 0.0
        if delta > 0 {
            if maximum == red {
                hue = (green - blue) / delta
            } else if maximum == green {
                hue = 2 + (blue - red) / delta
            } else {
                hue = 4 + (red - green) / delta
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        let saturation = maximum == 0 ? 0 : delta / maximum
        return (hue, saturation, maximum)
    }
}

private struct ArtworkThemeKey: EnvironmentKey {
    static let defaultValue = ArtworkTheme.neutral
}

extension EnvironmentValues {
    /// The current film or show page's colours, so the hero can fade into the page background.
    var artworkTheme: ArtworkTheme {
        get { self[ArtworkThemeKey.self] }
        set { self[ArtworkThemeKey.self] = newValue }
    }
}

/// Paints a detail page in its artwork's colours: background, accent, and a dark colour scheme for legible text.
struct ArtworkThemedPage: ViewModifier {
    @Environment(LibraryModel.self) private var library
    /// Changes when the artwork does, so the colours are worked out again.
    let key: String
    let load: @MainActor (LibraryModel) async -> ArtworkTheme
    @State private var theme = ArtworkTheme.neutral

    func body(content: Content) -> some View {
        let enabled = library.appearance.artworkColours
        let current = enabled ? theme : .neutral
        content
            .background { current.backgroundGradient.ignoresSafeArea() }
            .environment(\.artworkTheme, current)
            .environment(\.colorScheme, .dark)
            .tint(current.accent ?? library.appearance.accent.color)
            #if os(iOS)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #endif
            .task(id: key) {
                let loaded = await load(library)
                withAnimation(.easeInOut(duration: 0.4)) { theme = loaded }
            }
    }
}

extension View {
    func artworkThemed(by item: BaseItemDto) -> some View {
        // Reload when the artwork changes, such as when the full item arrives with its blur hashes.
        let key = [item.id, item.backdropImageTags?.first, item.parentBackdropImageTags?.first, item.imageBlurHashes == nil ? "0" : "1"]
            .map { $0 ?? "-" }
            .joined(separator: "|")
        return modifier(ArtworkThemedPage(key: key) { library in
            await ArtworkTheme.load(for: item, client: library.client)
        })
    }

    /// Colours a page from any image, for titles that aren't in Jellyfin.
    func artworkThemed(imageURL: URL?) -> some View {
        modifier(ArtworkThemedPage(key: imageURL?.absoluteString ?? "-") { _ in
            await ArtworkTheme.load(imageURL: imageURL)
        })
    }
}
