import JellyfinAPI
import SwiftUI

/// Searches Jellyfin, films owned on Apple, and every streaming service shown, in one go.
struct SearchView: View {
    @Environment(LibraryModel.self) private var library
    @State private var query = ""
    @State private var results: [BaseItemDto] = []
    @State private var appleResults: [AppleOwnedFilm] = []
    @State private var streamingResults: [StreamingService: [TMDBTitle]] = [:]
    @State private var isSearching = false
    @State private var isSearchingStreaming = false

    private var hasResults: Bool {
        !results.isEmpty || !appleResults.isEmpty || streamingResults.values.contains { !$0.isEmpty }
    }

    #if os(iOS)
    @FocusState private var fieldFocused: Bool
    #endif

    var body: some View {
        ScrollView {
            #if os(iOS)
            searchField
                .padding(.horizontal)
                .padding(.top, query.isEmpty ? 40 : 12)
                .animation(.easeInOut(duration: 0.2), value: query.isEmpty)
            #endif
            if isSearching && !hasResults {
                ProgressView().padding(.top, 60)
            } else if !hasResults && !isSearchingStreaming {
                Text(query.isEmpty ? "Search Jellyfin, your Apple purchases and your streaming services." : "No results for \u{201C}\(query)\u{201D}.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 60)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 28) {
                    if !results.isEmpty {
                        SearchSection(title: "Jellyfin") { JellyfinLogo(size: LogoMetrics.small * 1.3) } content: {
                            ItemRowContent(items: results)
                        }
                    }
                    if !appleResults.isEmpty {
                        SearchSection(title: "Owned on Apple") { AppleOwnedLogo(size: LogoMetrics.small * 1.3) } content: {
                            AppleOwnedRowContent(films: appleResults)
                        }
                    }
                    ForEach(library.streaming.services.filter { streamingResults[$0]?.isEmpty == false }) { service in
                        StreamingTitleRow(service: service, title: service.name, titles: streamingResults[service] ?? [])
                    }
                    if isSearchingStreaming {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Checking streaming services\u{2026}").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal)
                    } else if streamingResults.values.contains(where: { !$0.isEmpty }) {
                        JustWatchCredit().padding(.horizontal)
                    }
                }
                .padding(.vertical)
            }
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
        }
        .onAppear { if query.isEmpty { fieldFocused = true } }
        #else
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Films, shows and more")
        #endif
        .task(id: query) { await search() }
    }

    #if os(iOS)
    /// A big search box in the middle of the page, rather than the small one in the corner of the bar.
    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("Films, shows and more", text: $query)
                .font(.title2)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($fieldFocused)
            if !query.isEmpty {
                Button {
                    query = ""
                    fieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 60)
        .background(.thinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(fieldFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary.opacity(0.3)), lineWidth: fieldFocused ? 2 : 1))
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
    }
    #endif

    /// Runs shortly after typing stops; cancelled automatically when the text changes.
    private func search() async {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard term.count >= 2 else {
            results = []
            appleResults = []
            streamingResults = [:]
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }

        isSearching = true
        defer { isSearching = false }
        appleResults = library.streaming.apple.search(term)
        let found = (try? await library.service.search(term)) ?? []
        guard !Task.isCancelled else { return }
        results = (try? await library.removingHidden(found)) ?? found

        // Streaming is slower (a where-to-watch check per title), so it fills in afterwards.
        guard library.streaming.isEnabled else {
            streamingResults = [:]
            return
        }
        isSearchingStreaming = true
        defer { isSearchingStreaming = false }
        await library.streaming.loadLogos()
        await library.loadTMDBIndex(.movie)
        await library.loadTMDBIndex(.tv)
        let streaming = await library.streaming.search(term)
        guard !Task.isCancelled else { return }
        streamingResults = streaming
    }
}

/// A search result group: logo and title, then a horizontal row.
private struct SearchSection<Logo: View, Content: View>: View {
    let title: String
    @ViewBuilder var logo: () -> Logo
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                logo()
                Text(title).font(.title3.bold())
            }
            .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                content()
                    .padding(.horizontal)
                    #if os(tvOS)
                    .padding(.vertical, 30)
                    #endif
            }
            #if os(tvOS)
            .scrollClipDisabled()
            #endif
        }
    }
}

private struct ItemRowContent: View {
    let items: [BaseItemDto]

    var body: some View {
        LazyHStack(alignment: .top, spacing: CardMetrics.rowSpacing) {
            ForEach(items) { item in
                NavigationLink(value: item) { PosterCard(item: item) }
                    .cardButtonStyle()
            }
        }
    }
}

private struct AppleOwnedRowContent: View {
    @Environment(LibraryModel.self) private var library
    let films: [AppleOwnedFilm]

    var body: some View {
        LazyHStack(alignment: .top, spacing: CardMetrics.rowSpacing) {
            ForEach(films) { film in
                if let match = library.streaming.apple.match(for: film) {
                    StreamingTitleLink(title: match)
                } else {
                    UnmatchedAppleFilmButton(film: film, width: CardMetrics.posterWidth)
                }
            }
        }
    }
}
