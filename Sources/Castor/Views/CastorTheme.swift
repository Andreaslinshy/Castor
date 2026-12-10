import AppKit
import SwiftUI

enum CastorTheme {
    private static func dynamicColor(
        name: String,
        light: NSColor,
        dark: NSColor
    ) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }

    private static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    static let canvasNSColor = dynamicColor(
        name: "CastorCanvas",
        light: hex(0xFFFFFF),
        dark: hex(0x131314)
    )

    static let canvas = Color(nsColor: canvasNSColor)

    static let surface = Color(nsColor: dynamicColor(
        name: "CastorSurface",
        light: hex(0xF0F4F9),
        dark: hex(0x1E1F20)
    ))

    static let surfaceElevated = Color(nsColor: dynamicColor(
        name: "CastorSurfaceElevated",
        light: hex(0xE4E9F2),
        dark: hex(0x282A2C)
    ))

    static let surfaceHover = Color(nsColor: dynamicColor(
        name: "CastorSurfaceHover",
        light: hex(0xDCE3EE),
        dark: hex(0x333537)
    ))

    static let border = Color(nsColor: dynamicColor(
        name: "CastorBorder",
        light: NSColor.black.withAlphaComponent(0.07),
        dark: NSColor.white.withAlphaComponent(0.08)
    ))

    static let accent = Color(nsColor: dynamicColor(
        name: "CastorAccent",
        light: hex(0x1A73E8),
        dark: hex(0xA8C7FA)
    ))

    static let accentSurface = Color(nsColor: dynamicColor(
        name: "CastorAccentSurface",
        light: hex(0x1A73E8, alpha: 0.11),
        dark: hex(0xA8C7FA, alpha: 0.16)
    ))

    static let sparkleGradient = AngularGradient(
        stops: [
            .init(color: Color(red: 0.259, green: 0.522, blue: 0.957), location: 0.00), // Blue #4285F4 (Right)
            .init(color: Color(red: 0.204, green: 0.659, blue: 0.325), location: 0.25), // Green #34A853 (Bottom)
            .init(color: Color(red: 0.984, green: 0.737, blue: 0.020), location: 0.50), // Yellow #FBBC05 (Left)
            .init(color: Color(red: 0.918, green: 0.263, blue: 0.208), location: 0.75), // Red #EA4335 (Top)
            .init(color: Color(red: 0.259, green: 0.522, blue: 0.957), location: 1.00)  // Blue #4285F4 (Right)
        ],
        center: .center,
        startAngle: .degrees(0),
        endAngle: .degrees(360)
    )

    static let textPrimary = Color(nsColor: dynamicColor(
        name: "CastorTextPrimary",
        light: hex(0x1F1F1F),
        dark: hex(0xE3E3E3)
    ))

    static let textSecondary = Color(nsColor: dynamicColor(
        name: "CastorTextSecondary",
        light: hex(0x5F6368),
        dark: hex(0x9AA0A6)
    ))

    static let textTertiary = Color(nsColor: dynamicColor(
        name: "CastorTextTertiary",
        light: hex(0x8E918F),
        dark: hex(0x6E7379)
    ))

    static let danger = Color(nsColor: dynamicColor(
        name: "CastorDanger",
        light: hex(0xD93025),
        dark: hex(0xF28B82)
    ))

    static let dangerSurface = Color(nsColor: dynamicColor(
        name: "CastorDangerSurface",
        light: hex(0xD93025, alpha: 0.10),
        dark: hex(0xF28B82, alpha: 0.14)
    ))

    static let warning = Color(nsColor: dynamicColor(
        name: "CastorWarning",
        light: hex(0xE37400),
        dark: hex(0xFDD663)
    ))

    static let success = Color(nsColor: dynamicColor(
        name: "CastorSuccess",
        light: hex(0x1E8E3E),
        dark: hex(0x81C995)
    ))
}

struct TagFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var maxLineWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                maxLineWidth = max(maxLineWidth, currentX - spacing)
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }

        maxLineWidth = max(maxLineWidth, max(0, currentX - spacing))
        return CGSize(width: proposal.width ?? maxLineWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

struct GeminiSparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }

        var path = Path()
        path.move(to: pt(0.486, 0.050))
        // Top rounded tip
        path.addQuadCurve(to: pt(0.514, 0.050), control: pt(0.500, 0.000))
        // Top-right concave waist
        path.addCurve(to: pt(0.950, 0.486), control1: pt(0.595, 0.339), control2: pt(0.661, 0.405))
        // Right rounded tip
        path.addQuadCurve(to: pt(0.950, 0.514), control: pt(1.000, 0.500))
        // Bottom-right concave waist
        path.addCurve(to: pt(0.514, 0.950), control1: pt(0.661, 0.595), control2: pt(0.595, 0.661))
        // Bottom rounded tip
        path.addQuadCurve(to: pt(0.486, 0.950), control: pt(0.500, 1.000))
        // Bottom-left concave waist
        path.addCurve(to: pt(0.050, 0.514), control1: pt(0.405, 0.661), control2: pt(0.339, 0.595))
        // Left rounded tip
        path.addQuadCurve(to: pt(0.050, 0.486), control: pt(0.000, 0.500))
        // Top-left concave waist
        path.addCurve(to: pt(0.486, 0.050), control1: pt(0.339, 0.405), control2: pt(0.405, 0.339))
        path.closeSubpath()
        return path
    }
}

struct GeminiSparkleIcon: View {
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            // Base vibrant Gemini blue
            Color(red: 0.259, green: 0.522, blue: 0.957)

            // Soft top red glow
            RadialGradient(
                stops: [
                    .init(color: Color(red: 0.918, green: 0.263, blue: 0.208), location: 0.0),
                    .init(color: Color(red: 0.918, green: 0.263, blue: 0.208).opacity(0.85), location: 0.32),
                    .init(color: .clear, location: 0.72)
                ],
                center: UnitPoint(x: 0.48, y: 0.12),
                startRadius: 0,
                endRadius: size * 0.68
            )

            // Soft left yellow glow
            RadialGradient(
                stops: [
                    .init(color: Color(red: 0.984, green: 0.737, blue: 0.020), location: 0.0),
                    .init(color: Color(red: 0.984, green: 0.737, blue: 0.020).opacity(0.85), location: 0.30),
                    .init(color: .clear, location: 0.70)
                ],
                center: UnitPoint(x: 0.10, y: 0.50),
                startRadius: 0,
                endRadius: size * 0.62
            )

            // Soft bottom green glow
            RadialGradient(
                stops: [
                    .init(color: Color(red: 0.204, green: 0.659, blue: 0.325), location: 0.0),
                    .init(color: Color(red: 0.204, green: 0.659, blue: 0.325).opacity(0.85), location: 0.30),
                    .init(color: .clear, location: 0.70)
                ],
                center: UnitPoint(x: 0.48, y: 0.88),
                startRadius: 0,
                endRadius: size * 0.64
            )

            // Soft right blue reinforcement
            RadialGradient(
                stops: [
                    .init(color: Color(red: 0.192, green: 0.525, blue: 1.000).opacity(0.95), location: 0.0),
                    .init(color: .clear, location: 0.62)
                ],
                center: UnitPoint(x: 0.90, y: 0.50),
                startRadius: 0,
                endRadius: size * 0.60
            )
        }
        .frame(width: size, height: size)
        .mask(GeminiSparkleShape())
    }
}
