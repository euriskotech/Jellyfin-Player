import SwiftUI

/// Settings > Customise > Streaming: the TMDB key, country, and which services to show.
struct StreamingSettingsView: View {
    @Environment(LibraryModel.self) private var library
    @State private var testResult: String?
    @State private var isTesting = false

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
