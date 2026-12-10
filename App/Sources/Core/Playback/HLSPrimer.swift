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
    /// Returns what the server did, e.g. "Server: first segment ready in 4s, map in 0s", for the problem message.
    @discardableResult
    static func prime(masterURL: URL, startSeconds: Double) async -> String {
        let master = await get(masterURL, bodyNeeded: true)
        guard let body = master.body else { return "Server: master playlist " + master.outcome }
        guard let variantURL = firstURI(in: body, relativeTo: masterURL) else { return "Server: master playlist had no streams" }
        let variant = await get(variantURL, bodyNeeded: true)
        guard let variantBody = variant.body else { return "Server: stream playlist " + variant.outcome }

        let playlist = parse(variantBody, relativeTo: variantURL)
        var parts: [String] = []
        // The segment first: asking for it starts FFmpeg at that point and waits until it's written.
        if let segment = playlist.segment(at: startSeconds) {
            parts.append("first segment " + (await get(segment, bodyNeeded: false)).outcome)
        } else {
            parts.append("no segments listed")
        }
        if let map = playlist.map {
            parts.append("map " + (await get(map, bodyNeeded: true)).outcome)
        }
        return "Server: " + parts.joined(separator: ", ")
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

    private struct FetchResult {
        var body: String?
        /// "ready in 3s", "error 500 after 1s", "no answer after 45s".
        var outcome: String
    }

    /// Fetches `url`. Without `bodyNeeded` it only waits until the server starts answering, so a large
    /// segment isn't downloaded twice.
    private static func get(_ url: URL, bodyNeeded: Bool) async -> FetchResult {
        let started = Date()
        func elapsed() -> String { "\(Int(Date().timeIntervalSince(started).rounded()))s" }
        do {
            let status: Int
            var body: String?
            if bodyNeeded {
                let (data, response) = try await session.data(from: url)
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                body = String(data: data, encoding: .utf8)
            } else {
                let (bytes, response) = try await session.bytes(from: url)
                bytes.task.cancel()
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
            }
            guard status < 400 else { return FetchResult(body: nil, outcome: "error \(status) after \(elapsed())") }
            return FetchResult(body: body ?? "", outcome: "ready in \(elapsed())")
        } catch let error as URLError where error.code == .timedOut {
            return FetchResult(body: nil, outcome: "no answer after \(elapsed())")
        } catch {
            return FetchResult(body: nil, outcome: "failed after \(elapsed()) (\((error as NSError).code))")
        }
    }
}
