import CoreGraphics
import Foundation
import ImageIO
import JellyfinAPI

/// Scrub-preview thumbnails from Jellyfin's trickplay images (Jellyfin 10.9+).
/// The server stores thumbnails as tiled sheets; this fetches a sheet once and crops out the frame for a time.
@MainActor
final class TrickplayProvider {
    private let client: JellyfinClient
    private let itemID: String
    private let mediaSourceID: String?
    private let width: Int
    private let thumbWidth: Int
    private let thumbHeight: Int
    private let columns: Int
    private let rows: Int
    private let intervalMs: Int
    private let count: Int

    private var sheets: [Int: CGImage] = [:]
    private var loading: [Int: Task<CGImage?, Never>] = [:]

    /// Aspect ratio of one thumbnail, for laying out the preview before it arrives.
    var aspectRatio: CGFloat { CGFloat(thumbWidth) / CGFloat(max(thumbHeight, 1)) }

    init?(item: BaseItemDto, mediaSourceID: String?, client: JellyfinClient) {
        guard let itemID = item.id, let manifest = item.trickplay, !manifest.isEmpty else { return nil }
        let bySize = mediaSourceID.flatMap { manifest[$0] } ?? manifest.values.first
        guard let bySize, !bySize.isEmpty else { return nil }

        // Prefer a size near 320 px wide: sharp enough on a TV, small enough to load quickly.
        let sizes = bySize.compactMap { key, info in Int(key).map { ($0, info) } }
        guard let best = sizes.min(by: { abs($0.0 - 320) < abs($1.0 - 320) }) else { return nil }
        let (width, info) = best
        guard let thumbWidth = info.width, let thumbHeight = info.height,
              let columns = info.tileWidth, let rows = info.tileHeight,
              let intervalMs = info.interval, let count = info.thumbnailCount,
              thumbWidth > 0, thumbHeight > 0, columns > 0, rows > 0, intervalMs > 0, count > 0
        else { return nil }

        self.client = client
        self.itemID = itemID
        self.mediaSourceID = mediaSourceID
        self.width = width
        self.thumbWidth = thumbWidth
        self.thumbHeight = thumbHeight
        self.columns = columns
        self.rows = rows
        self.intervalMs = intervalMs
        self.count = count
    }

    func image(at seconds: Double) async -> CGImage? {
        let index = min(max(Int(seconds * 1000) / intervalMs, 0), count - 1)
        let perSheet = columns * rows
        let sheetIndex = index / perSheet
        let position = index % perSheet
        guard let sheet = await sheet(sheetIndex) else { return nil }
        let rect = CGRect(
            x: (position % columns) * thumbWidth,
            y: (position / columns) * thumbHeight,
            width: thumbWidth,
            height: thumbHeight
        )
        return sheet.cropping(to: rect)
    }

    private func sheet(_ index: Int) async -> CGImage? {
        if let cached = sheets[index] { return cached }
        if let task = loading[index] { return await task.value }

        let request = Paths.getTrickplayTileImage(itemID: itemID, width: width, index: index, mediaSourceID: mediaSourceID)
        guard let url = client.url(with: request, queryAPIKey: true) else { return nil }
        let task = Task<CGImage?, Never>.detached(priority: .userInitiated) {
            guard let result = try? await URLSession.shared.data(from: url),
                  ((result.1 as? HTTPURLResponse)?.statusCode ?? 200) < 300,
                  let source = CGImageSourceCreateWithData(result.0 as CFData, nil)
            else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        loading[index] = task
        let image = await task.value
        loading[index] = nil
        if let image { sheets[index] = image }
        return image
    }
}
