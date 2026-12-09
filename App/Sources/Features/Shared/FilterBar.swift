import SwiftUI

/// A row of sort and filter menus above a grid. Scrolls sideways when it doesn't fit (iPhone).
struct FilterBar<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                content()
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        #if os(tvOS)
        .scrollClipDisabled()
        #endif
    }
}
