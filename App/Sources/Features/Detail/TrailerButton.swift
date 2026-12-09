import JellyfinAPI
import SwiftUI
#if os(iOS)
import WebKit
#endif

/// A Trailer button beside Play. Library trailer files play in the app's own player. YouTube trailers
/// play in the app on iPhone and iPad, and open in the YouTube app on Apple TV, which has no web views.
struct TrailerButton: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.openURL) private var openURL
    let trailer: Trailer

    @State private var isStarting = false
    @State private var errorMessage: String?
    #if os(iOS)
    @State private var youTubeID: YouTubeID?
    #endif

    var body: some View {
        Button {
            Task { await play() }
        } label: {
            Label("Trailer", systemImage: "film")
        }
        .buttonStyle(.bordered)
        .disabled(isStarting)
        .alert("Couldn't play the trailer", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        #if os(iOS)
        .fullScreenCover(item: $youTubeID) { video in
            YouTubeTrailerPlayer(videoID: video.id)
        }
        #endif
    }

    private func play() async {
        isStarting = true
        defer { isStarting = false }
        switch trailer {
        case let .local(item):
            let session = PlaybackSession(item: item, selection: TrackSelection(), fromBeginning: true, library: library)
            do {
                try await PlayerPresenter.shared.play(session) {}
            } catch {
                errorMessage = error.localizedDescription
            }
        case let .youTube(id):
            #if os(iOS)
            youTubeID = YouTubeID(id: id)
            #else
            for url in YouTubeLinks.appURLs(videoID: id) {
                if await tryOpen(url) { return }
            }
            errorMessage = "Install the YouTube app from the App Store to watch trailers."
            #endif
        case let .web(url):
            if !(await tryOpen(url)) {
                errorMessage = "This trailer's link couldn't be opened on this device."
            }
        }
    }

    private func tryOpen(_ url: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            openURL(url) { accepted in continuation.resume(returning: accepted) }
        }
    }
}

/// Loads a title's trailer and shows the button once there is one.
struct TrailerButtonLoader: View {
    let load: @MainActor () async -> Trailer?
    /// Changes when the title changes, so the trailer is looked up again.
    let id: String

    @State private var trailer: Trailer?

    var body: some View {
        Group {
            if let trailer {
                TrailerButton(trailer: trailer)
            }
        }
        .task(id: id) { trailer = await load() }
    }
}

enum YouTubeLinks {
    /// Links that open the YouTube app at a video, most specific first. The web link is last,
    /// as it also opens the app when it's installed.
    static func appURLs(videoID: String) -> [URL] {
        [
            "youtube://watch/\(videoID)",
            "youtube://www.youtube.com/watch?v=\(videoID)",
            "https://www.youtube.com/watch?v=\(videoID)",
        ]
        .compactMap(URL.init(string:))
    }
}

#if os(iOS)
private struct YouTubeID: Identifiable {
    let id: String
}

/// Full-screen YouTube player for a trailer, with a way out to the YouTube app for videos
/// whose owners don't allow them to be played in other apps.
private struct YouTubeTrailerPlayer: View {
    let videoID: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            YouTubeWebView(videoID: videoID)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close")
                Spacer()
                Button {
                    if let url = YouTubeLinks.appURLs(videoID: videoID).last { openURL(url) }
                } label: {
                    Label("Open in YouTube", systemImage: "arrow.up.forward.app")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
            .foregroundStyle(.white)
            .padding()
        }
        .preferredColorScheme(.dark)
    }
}

/// YouTube's embedded player. It's loaded from a page with an https origin, as YouTube refuses
/// to play embeds that don't say where they're shown.
private struct YouTubeWebView: UIViewRepresentable {
    let videoID: String

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        let origin = "https://\(Bundle.main.bundleIdentifier ?? "jellyfinplayer.app")"
        let html = """
        <!DOCTYPE html>
        <html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body{margin:0;height:100%;background:#000}iframe{position:absolute;inset:0;width:100%;height:100%;border:0}</style>
        </head><body>
        <iframe src="https://www.youtube.com/embed/\(videoID)?autoplay=1&playsinline=1&rel=0&origin=\(origin)"
          allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen
          referrerpolicy="strict-origin-when-cross-origin"></iframe>
        </body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: origin))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}
#endif
