import SwiftUI

/// Page up / page down for a long grid. The page header owns one and shows the buttons;
/// whichever grid is on screen picks it up from the environment and does the scrolling.
@Observable
final class PageScroller {
    /// Bumped on each press, with the direction: -1 up, 1 down.
    fileprivate(set) var request: (id: Int, direction: Int) = (0, 0)
    fileprivate(set) var canPageUp = false
    fileprivate(set) var canPageDown = false
    /// False until a grid that can scroll by page is on screen (iOS 18 and later).
    fileprivate(set) var isAvailable = false

    func page(_ direction: Int) {
        request = (request.id &+ 1, direction)
    }
}

extension View {
    /// Lets the page's PageScroller move this scroll view a screen at a time.
    @ViewBuilder func pageScrolling(_ scroller: PageScroller?) -> some View {
        #if os(iOS)
        if let scroller, #available(iOS 18, *) {
            modifier(PageScrollingModifier(scroller: scroller))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
@available(iOS 18, *)
private struct PageScrollingModifier: ViewModifier {
    let scroller: PageScroller
    @State private var position = ScrollPosition(edge: .top)
    @State private var geometry: ScrollGeometry?

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, new in
                geometry = new
                let top = -new.contentInsets.top
                scroller.canPageUp = new.contentOffset.y > top + 1
                scroller.canPageDown = new.contentOffset.y < maxOffset(new) - 1
            }
            .onChange(of: scroller.request.id) {
                guard let geometry else { return }
                // Most of a screen, so the last row of the old page stays in view for context.
                let step = (geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom) * 0.9
                let target = geometry.contentOffset.y + step * CGFloat(scroller.request.direction)
                let clamped = min(max(target, -geometry.contentInsets.top), maxOffset(geometry))
                withAnimation(.easeInOut(duration: 0.35)) {
                    position.scrollTo(y: clamped)
                }
            }
            .onAppear { scroller.isAvailable = true }
    }

    private func maxOffset(_ geometry: ScrollGeometry) -> CGFloat {
        max(geometry.contentSize.height - geometry.containerSize.height + geometry.contentInsets.bottom, -geometry.contentInsets.top)
    }
}
#endif

#if os(iOS)
/// The page up and page down buttons.
struct PageButtons: View {
    let scroller: PageScroller

    var body: some View {
        if scroller.isAvailable {
            HStack(spacing: 10) {
                button("Page Up", systemImage: "chevron.up", direction: -1, enabled: scroller.canPageUp)
                button("Page Down", systemImage: "chevron.down", direction: 1, enabled: scroller.canPageDown)
            }
        }
    }

    private func button(_ title: String, systemImage: String, direction: Int, enabled: Bool) -> some View {
        Button {
            scroller.page(direction)
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(.thinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.secondary.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .keyboardShortcut(direction < 0 ? .upArrow : .downArrow, modifiers: .command)
        .accessibilityLabel(title)
    }
}
#endif
