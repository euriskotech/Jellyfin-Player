import SwiftUI

struct AppearanceSettingsView: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var appearance = library.appearance

        Form {
            Section("Theme") {
                Picker("Theme", selection: $appearance.theme) {
                    ForEach(ThemeMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                #if os(iOS)
                .pickerStyle(.segmented)
                #endif
            }

            Section("Accent colour") {
                ForEach(AccentChoice.allCases) { choice in
                    Button {
                        appearance.accent = choice
                    } label: {
                        HStack(spacing: 14) {
                            Circle().fill(choice.color).frame(width: 22, height: 22)
                            Text(choice.title).foregroundStyle(.primary)
                            Spacer()
                            if appearance.accent == choice {
                                Image(systemName: "checkmark").foregroundStyle(choice.color)
                            }
                        }
                    }
                }
            }

            Section {
                Picker("Poster size", selection: $appearance.cardSize) {
                    ForEach(CardSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                #if os(iOS)
                .pickerStyle(.segmented)
                #endif
            } header: {
                Text("Poster size")
            } footer: {
                Text("Changes the size of posters and cards on the home screen, in libraries and in search.")
            }
        }
        .navigationTitle("Appearance")
    }
}
