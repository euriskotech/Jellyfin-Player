import Foundation

/// Gets a Jellyfin HLS stream going before AVPlayer sees it.
///
/// Jellyfin only starts FFmpeg when the first segment is asked for, and on a busy or modest server
/// that can take several seconds. AVPlayer gives up on the init segment ("map") after about 3 seconds
/// (CoreMediaErrorDomain -12889, "No response for map"), so a stream that would have played fine fails.
/// Here we ask for the playlists, the segment playback will start on, and the map with a generous
/// timeout, so by the time AVPlayer asks they're ready on the server.
enum HLSPrimer {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    /// Primes the stream at `masterURL` for playback from `startSeconds`. Never throws: if anything here
    /// fails, AVPlayer still gets the stream and reports its own error.
    static func prime(masterURL: URL, startSeconds: Double) async {
        guard let master = await text(at: masterURL),
              let variantURL = firstURI(in: master, relativeTo: masterURL),
              let variant = await text(at: variantURL)
        else { return }

        let playlist = parse(variant, relativeTo: variantURL)
        // The segment first: asking for it starts FFmpeg at that point and waits until it's written.
        if let segment = playlist.segment(at: startSeconds) {
            await waitForResponse(segment)
        }
        if let map = playlist.map {
            await fetch(map)
        }
    }

    // MARK: Playlists

    private struct MediaPlaylist {
        var map: URL?
        var segments: [(start: Double, url: URL)] = []

        func segment(at seconds: Double) -> URL? {
            segments.last { $0.start <= seconds + 0.01 }?.url ?? segments.first?.url
        }
    }

    private static func firstURI(in playlist: String, relativeTo base: URL) -> URL? {
        playlist
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") }
            .flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
    }

    private static func parse(_ playlist: String, relativeTo base: URL) -> MediaPlaylist {
        var result = MediaPlaylist()
        var position = 0.0
        var pendingDuration: Double?
        for raw in playlist.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-MAP:") {
                result.map = attribute("URI", in: line).flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
            } else if line.hasPrefix("#EXTINF:") {
                let value = line.dropFirst("#EXTINF:".count).split(separator: ",").first ?? ""
                pendingDuration = Double(value.trimmingCharacters(in: .whitespaces))
            } else if !line.isEmpty, !line.hasPrefix("#") {
                if let url = URL(string: line, relativeTo: base)?.absoluteURL {
                    result.segments.append((position, url))
                }
                position += pendingDuration ?? 0
                pendingDuration = nil
            }
        }
        return result
    }

    /// Reads `URI="…"` from an attribute list.
    private static func attribute(_ name: String, in line: String) -> String? {
        guard let range = line.range(of: name + "=\"") else { return nil }
        let rest = line[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    // MARK: Network

    private static func text(at url: URL) async -> String? {
        guard let (data, response) = try? await session.data(from: url),
              ((response as? HTTPURLResponse)?.statusCode ?? 0) < 400
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Waits until the server starts answering, without downloading the whole (possibly large) segment.
    private static func waitForResponse(_ url: URL) async {
        guard let (bytes, _) = try? await session.bytes(from: url) else { return }
        bytes.task.cancel()
    }

    private static func fetch(_ url: URL) async {
        _ = try? await session.data(from: url)
    }
}
