import Foundation
import Observation

/// A film bought or rented on Apple (iTunes / Apple TV app), from an exported list.
struct AppleOwnedFilm: Identifiable, Hashable {
    let title: String
    let runtimeMinutes: Int?
    let director: String?
    let genre: String?

    var id: String { title.lowercased() }
}

/// Films the household owns on Apple. Apple gives other apps no way to read purchases, so the list comes
/// from a CSV (title, runtime, runtime_min, director, genre): imported in Settings on iPhone/iPad, or built
/// into the app from Config/AppleOwned/AppleOwnedFilms.csv, which is git-ignored so the list stays out of the repo.
/// Each film is matched to TMDB once, and the matches are saved on the device.
@MainActor
@Observable
final class AppleLibrary {
    private(set) var films: [AppleOwnedFilm] = []
    /// TMDB match per film ID. A film that's been tried but not found maps to nil.
    private(set) var matches: [String: TMDBTitle?] = [:]
    private(set) var isMatching = false
    /// Where the list came from, for Settings.
    private(set) var source: Source = .none

    enum Source: Equatable {
        case none, builtIn, imported
    }

    private var ownedTMDBIDs: Set<Int> = []

    init() {
        load()
    }

    var matchedCount: Int { matches.values.compactMap { $0 }.count }

    func match(for film: AppleOwnedFilm) -> TMDBTitle? { matches[film.id] ?? nil }

    /// Owned films whose title contains the search term (ignoring case, accents and punctuation).
    func search(_ term: String) -> [AppleOwnedFilm] {
        let wanted = Self.normalise(term)
        guard !wanted.isEmpty else { return [] }
        return films.filter { Self.normalise($0.title).contains(wanted) }
    }

    func isOwned(tmdbID: Int) -> Bool { ownedTMDBIDs.contains(tmdbID) }

    func isOwned(_ title: TMDBTitle) -> Bool { title.kind == .movie && isOwned(tmdbID: title.tmdbID) }

    // MARK: Loading and importing

    private static var folder: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppleOwned", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static var importedURL: URL { folder.appendingPathComponent("owned-films.csv") }
    private static var matchesURL: URL { folder.appendingPathComponent("matches.json") }

    private func load() {
        if let data = try? Data(contentsOf: Self.importedURL), let text = Self.decode(data) {
            films = Self.parse(text)
            source = .imported
        } else if let builtIn = Self.builtInFilms() {
            films = builtIn
            source = .builtIn
        }
        if let data = try? Data(contentsOf: Self.matchesURL),
           let saved = try? JSONDecoder().decode([String: TMDBTitle?].self, from: data) {
            matches = saved
        }
        rebuildIndex()
    }

    /// The list built into the app from Config/AppleOwned/. Any CSV there with a "title" column counts,
    /// whatever it's called, preferring AppleOwnedFilms.csv.
    private static func builtInFilms() -> [AppleOwnedFilm]? {
        var urls = Bundle.main.urls(forResourcesWithExtension: "csv", subdirectory: nil) ?? []
        urls += Bundle.main.urls(forResourcesWithExtension: "csv", subdirectory: "AppleOwned") ?? []
        let preferred = urls.filter { $0.deletingPathExtension().lastPathComponent == "AppleOwnedFilms" }
        for url in preferred + urls.filter({ !preferred.contains($0) }) {
            guard let data = try? Data(contentsOf: url), let text = decode(data) else { continue }
            let films = parse(text)
            if !films.isEmpty { return films }
        }
        return nil
    }

    /// Replaces the list with a CSV file the user picked. Returns how many films it held.
    @discardableResult
    func importCSV(from url: URL) throws -> Int {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let text = Self.decode(data) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        let parsed = Self.parse(text)
        guard !parsed.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        try data.write(to: Self.importedURL, options: .atomic)
        films = parsed
        source = .imported
        rebuildIndex()
        return parsed.count
    }

    /// Forgets an imported list, falling back to the built-in one if there is one.
    func removeImported() {
        try? FileManager.default.removeItem(at: Self.importedURL)
        films = []
        source = .none
        load()
    }

    // MARK: Matching

    /// Finds each unmatched film on TMDB, a few at a time, saving as it goes.
    func matchAll(using client: TMDBClient) async {
        guard !isMatching else { return }
        let pending = films.filter { !matches.keys.contains($0.id) }
        guard !pending.isEmpty else { return }
        isMatching = true
        defer { isMatching = false }

        for start in stride(from: 0, to: pending.count, by: 6) {
            let chunk = Array(pending[start..<min(start + 6, pending.count)])
            let found = await withTaskGroup(of: (String, TMDBTitle?, Bool).self) { group in
                for film in chunk {
                    group.addTask {
                        do {
                            return (film.id, try await Self.findOnTMDB(film, client: client), true)
                        } catch {
                            return (film.id, nil, false)
                        }
                    }
                }
                var results: [(String, TMDBTitle?, Bool)] = []
                for await result in group { results.append(result) }
                return results
            }
            // Only remember "not found" when TMDB actually answered, so network errors get retried later.
            for (id, title, answered) in found where answered {
                matches[id] = .some(title)
            }
            rebuildIndex()
            save()
        }
    }

    /// Search by title, prefer exact title matches, and use running time to pick between remakes.
    nonisolated private static func findOnTMDB(_ film: AppleOwnedFilm, client: TMDBClient) async throws -> TMDBTitle? {
        let results = try await client.searchMovies(searchTitle(film.title))
        guard !results.isEmpty else { return nil }
        let wanted = normalise(film.title)
        let exact = results.filter { normalise($0.title) == wanted }
        let candidates = Array((exact.isEmpty ? results : exact).prefix(3))

        guard let runtime = film.runtimeMinutes else { return candidates.first }
        if exact.count == 1, let only = exact.first { return only }
        for candidate in candidates {
            if let tmdbRuntime = try? await client.movieRuntime(id: candidate.tmdbID), abs(tmdbRuntime - runtime) <= 6 {
                return candidate
            }
        }
        return exact.first
    }

    private func rebuildIndex() {
        let ids = films.compactMap { match(for: $0) }.map(\.tmdbID)
        ownedTMDBIDs = Set(ids)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(matches) {
            try? data.write(to: Self.matchesURL, options: .atomic)
        }
    }

    // MARK: Text helpers

    /// Spreadsheet apps save CSVs as UTF-8 (often with a byte-order mark), UTF-16 or Mac Roman.
    nonisolated static func decode(_ data: Data) -> String? {
        for encoding in [String.Encoding.utf8, .utf16, .macOSRoman] {
            if let text = String(data: data, encoding: encoding) {
                return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
            }
        }
        return nil
    }

    /// Lowercased letters and digits only, with "&" read as "and".
    nonisolated static func normalise(_ title: String) -> String {
        title.lowercased()
            .replacingOccurrences(of: "&", with: "and")
            .folding(options: .diacriticInsensitive, locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Apple adds things like "(Extended Edition)" that TMDB search doesn't want.
    nonisolated static func searchTitle(_ title: String) -> String {
        var cleaned = title
        if let range = cleaned.range(of: #"\s*[\(\[].*[\)\]]\s*$"#, options: .regularExpression) {
            cleaned.removeSubrange(range)
        }
        return cleaned.isEmpty ? title : cleaned
    }

    /// Minimal CSV reader: quoted fields, doubled quotes, header row with named columns.
    nonisolated static func parse(_ text: String) -> [AppleOwnedFilm] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.makeIterator()
        var pending: Character?

        while let char = pending ?? iterator.next() {
            pending = nil
            if inQuotes {
                if char == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { field.append("\"") } else { inQuotes = false; pending = next }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(char)
                }
            } else {
                switch char {
                case "\"": inQuotes = true
                case ",": row.append(field); field = ""
                case "\n", "\r\n", "\r":
                    row.append(field); field = ""
                    if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                    row = []
                default: field.append(char)
                }
            }
        }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }

        guard let header = rows.first?.map({ $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}"))).lowercased() }),
              let titleColumn = header.firstIndex(of: "title")
        else { return [] }
        let runtimeColumn = header.firstIndex(of: "runtime_min")
        let directorColumn = header.firstIndex(of: "director")
        let genreColumn = header.firstIndex(of: "genre")

        func value(_ row: [String], _ column: Int?) -> String? {
            guard let column, column < row.count else { return nil }
            let text = row[column].trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : text
        }

        var seen = Set<String>()
        return rows.dropFirst().compactMap { row in
            guard let title = value(row, titleColumn) else { return nil }
            let film = AppleOwnedFilm(
                title: title,
                runtimeMinutes: value(row, runtimeColumn).flatMap(Int.init),
                director: value(row, directorColumn),
                genre: value(row, genreColumn)
            )
            return seen.insert(film.id).inserted ? film : nil
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
