import SwiftUI

/// The Jellyfin mark, drawn from the official icon (jellyfin-ux, icon-transparent.svg).
/// Jellyfin branding is © the Jellyfin contributors, licensed CC BY-SA 4.0.
struct JellyfinMark: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 512
        let origin = CGPoint(x: rect.midX - 256 * scale, y: rect.midY - 256 * scale)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }

        var p = Path()
        // Inner triangle.
        p.move(to: pt(256, 201.6))
        p.addCurve(to: pt(179.8, 341), control1: pt(235.6, 201.6), control2: pt(169.8, 320.9))
        p.addCurve(to: pt(332.2, 341), control1: pt(189.8, 361.1), control2: pt(322.3, 360.9))
        p.addCurve(to: pt(256, 201.6), control1: pt(342.1, 321.1), control2: pt(276.5, 201.6))
        p.closeSubpath()
        // Outer triangle...
        p.move(to: pt(256, 23.3))
        p.addCurve(to: pt(26.4, 443.4), control1: pt(194.4, 23.3), control2: pt(-3.8, 382.7))
        p.addCurve(to: pt(485.6, 443.4), control1: pt(56.6, 504.1), control2: pt(455.7, 503.4))
        p.addCurve(to: pt(256, 23.3), control1: pt(515.5, 383.4), control2: pt(317.6, 23.3))
        p.closeSubpath()
        // ...with its middle cut out (filled even-odd).
        p.move(to: pt(406.5, 390.8))
        p.addCurve(to: pt(105.6, 390.8), control1: pt(386.9, 430.1), control2: pt(125.4, 430.6))
        p.addCurve(to: pt(256, 115.5), control1: pt(85.8, 351), control2: pt(215.7, 115.5))
        p.addCurve(to: pt(406.5, 390.8), control1: pt(296.3, 115.5), control2: pt(426.1, 351.4))
        p.closeSubpath()
        return p
    }
}

/// Jellyfin's logo as a rounded tile, the same shape and size as the streaming service logos.
struct JellyfinLogo: View {
    var size: CGFloat

    static let gradient = LinearGradient(
        colors: [Color(red: 0.667, green: 0.361, blue: 0.765), Color(red: 0, green: 0.643, blue: 0.863)],
        startPoint: UnitPoint(x: 0.215, y: 0.417),
        endPoint: UnitPoint(x: 0.969, y: 0.852)
    )

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(Color(red: 0.063, green: 0.067, blue: 0.098))
            .overlay {
                JellyfinMark()
                    .fill(Self.gradient, style: FillStyle(eoFill: true))
                    .padding(size * 0.16)
            }
            .frame(width: size, height: size)
            .accessibilityLabel("Jellyfin")
    }
}
