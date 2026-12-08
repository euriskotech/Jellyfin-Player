import SwiftUI

/// Settings > Customise > Streaming: the TMDB key, country, and whether to show Netflix at all.
struct StreamingSettingsView: View {
    @Environment(LibraryModel.self) private var library
    @State private var testResult: String?
    @State private var isTesting = false

    var body: some View {
        @Bindable var settings = library.streaming.settings

        Form {
            Section {
                Toggle("Show Netflix availability", isOn: $settings.isEnabled)
                Picker("Country", selection: $settings.region) {
                    ForEach(settings.regionChoices, id: \.self) { code in
                        Text(StreamingSettings.regionName(code)).tag(code)
                    }
                }
            } footer: {
                Text("Adds an \u{201C}Also on Netflix\u{201D} badge and an Open in Netflix button to film, show and person pages, a Jellyfin | Netflix switch in Movies and TV Shows, and a home row of Netflix titles you don't have. Netflix plays in its own app.")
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
        }
        .navigationTitle("Streaming")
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
