import SwiftUI
import UniformTypeIdentifiers

/// Settings > Customise > Streaming: the TMDB key, country, and which services to show.
struct StreamingSettingsView: View {
    @Environment(LibraryModel.self) private var library
    @State private var testResult: String?
    @State private var isTesting = false
    @State private var isImporting = false
    @State private var importMessage: String?

    var body: some View {
        @Bindable var settings = library.streaming.settings

        Form {
            Section {
                Toggle("Show streaming services", isOn: $settings.isEnabled)
                Picker("Country", selection: $settings.region) {
                    ForEach(settings.regionChoices, id: \.self) { code in
                        Text(StreamingSettings.regionName(code)).tag(code)
                    }
                }
            } footer: {
                Text("Adds service logos to film, show and person pages (tap one to open that app at the title), a switch with a logo per service in Movies and TV Shows, and home rows of titles you don't have. Each service plays in its own app.")
            }

            if settings.isEnabled {
                Section("Services") {
                    ForEach(StreamingService.allCases) { service in
                        Toggle(isOn: Binding(
                            get: { settings.isShown(service) },
                            set: { settings.setShown($0, service) }
                        )) {
                            HStack(spacing: 12) {
                                ServiceLogo(service: service, size: LogoMetrics.small * 1.2)
                                Text(service.name)
                            }
                        }
                    }
                }
            }

            Section {
                TextField("TMDB API key or read access token", text: $settings.apiKey)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .font(.footnote.monospaced())
                    #endif
                Button {
                    Task { await test() }
                } label: {
                    HStack {
                        Text("Test Key")
                        if isTesting { Spacer(); ProgressView() }
                    }
                }
                .disabled(settings.effectiveKey == nil || isTesting)
                if let testResult {
                    Text(testResult).foregroundStyle(.secondary)
                }
            } header: {
                Text("TMDB")
            } footer: {
                if settings.hasBuiltInKey && settings.apiKey.isEmpty {
                    Text("Using the key built into this copy of the app. Type one here to use a different key.")
                } else {
                    Text("Where-to-watch data comes from JustWatch through TMDB, which needs a free API key: sign up at themoviedb.org, then Settings > API. To avoid typing it on Apple TV, put it in Config/Secrets.xcconfig before building.")
                }
            }

            appleOwnedSection
        }
        .navigationTitle("Streaming")
        #if os(iOS)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            switch result {
            case let .success(url):
                do {
                    let count = try library.streaming.apple.importCSV(from: url)
                    importMessage = "Imported \(count) films."
                    Task { await library.streaming.matchAppleLibrary() }
                } catch {
                    importMessage = "Couldn't read that file. It needs a header row with a \u{201C}title\u{201D} column."
                }
            case let .failure(error):
                importMessage = error.localizedDescription
            }
        }
        #endif
    }

    private var appleOwnedSection: some View {
        let apple = library.streaming.apple
        return Section {
            HStack(spacing: 12) {
                AppleOwnedLogo(size: LogoMetrics.small * 1.2)
                if apple.films.isEmpty {
                    Text("No list loaded")
                } else {
                    Text("\(apple.films.count) films, \(apple.matchedCount) matched")
                }
                if apple.isMatching { Spacer(); ProgressView() }
            }
            #if os(iOS)
            Button("Import List (CSV)\u{2026}") { isImporting = true }
            #endif
            if apple.source == .imported {
                Button("Remove Imported List", role: .destructive) { apple.removeImported() }
            }
            if let importMessage {
                Text(importMessage).foregroundStyle(.secondary)
            }
        } header: {
            Text("Owned on Apple")
        } footer: {
            Text("Films you've bought on Apple get their own gold Apple tab in Movies and a gold Apple button that plays them in the Apple TV app. Apple doesn't let other apps read purchases, so this uses an exported list (title, runtime_min, director, genre). On Apple TV, put it at Config/AppleOwned/AppleOwnedFilms.csv before building; it's kept out of git.")
        }
    }

    private func test() async {
        guard let client = library.streaming.client else { return }
        isTesting = true
        defer { isTesting = false }
        do {
            try await client.validate()
            testResult = "Key works."
        } catch {
            testResult = error.localizedDescription
        }
    }
}
