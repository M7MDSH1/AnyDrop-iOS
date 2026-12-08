import SwiftUI
import UIKit

// AnyDrop's look, the same as the Android app's: graphite surfaces, one tangerine accent, pill-shaped
// buttons and rounded cards. Every color has a dark and a light value; iOS picks one by the system setting.

extension ShapeStyle where Self == Color {
    /// Behind everything.
    static var page: Color { Color(dark: 0x0D0F12, light: 0xF3F5F8) }
    static var surface: Color { Color(dark: 0x15181D, light: 0xFCFDFE) }
    /// Fields, option rows and the small squares inside cards.
    static var field: Color { Color(dark: 0x1C2027, light: 0xEEF1F5) }
    static var hairline: Color { Color(dark: 0x2A3039, light: 0xDDE2E9) }
    /// The brand color, for filled buttons and progress.
    static var tangerine: Color { Color(rgb: 0xFF6B35) }
    /// Text and icons on tangerine.
    static var onTangerine: Color { Color(rgb: 0x1A0C05) }
    /// Tangerine that reads as text on a card. The app's tint (AccentColor in the asset catalog) is the same.
    static var tangerineText: Color { Color(dark: 0xFF8A5C, light: 0xA8340B) }
    /// Behind chosen rows and tonal buttons.
    static var tangerineSoft: Color { Color(dark: 0x2D1B13, light: 0xFFE4D9) }
    static var muted: Color { Color(dark: 0xA5ADB9, light: 0x4A5361) }
    static var faint: Color { Color(dark: 0x8A93A1, light: 0x565F6E) }
    static var statusRed: Color { Color(dark: 0xF87171, light: 0xC0262D) }
}

extension Color {
    /// Colors as 0xRRGGBB, one for dark mode and one for light mode.
    init(dark: UInt32, light: UInt32) {
        self.init(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        })
    }

    init(rgb: UInt32) {
        self.init(dark: rgb, light: rgb)
    }
}

extension View {
    /// A card on the page: rounded, with a hairline edge.
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.surface, in: .rect(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.hairline) }
    }
}

extension Text {
    /// The small heading over a group, like "Quality" and "Downloads".
    func sectionLabel() -> some View {
        font(.subheadline.weight(.semibold)).foregroundStyle(.muted)
    }
}

/// The Android app's buttons: primary (tangerine), tonal (soft tangerine) and ghost (outlined).
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, tonal, ghost }
    let kind: Kind
    let small: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(small ? Font.subheadline.weight(.semibold) : Font.headline)
            .lineLimit(1)
            .padding(.horizontal, small ? 14 : 22)
            .frame(maxWidth: small ? nil : .infinity, minHeight: small ? 36 : 50)
            .foregroundStyle(textColor)
            .background(fillColor, in: .capsule)
            .overlay {
                if kind == .ghost { Capsule().strokeBorder(.hairline) }
            }
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }

    private var textColor: Color {
        switch kind {
        case .primary: Color.onTangerine
        case .tonal: Color.tangerineText
        case .ghost: Color.primary
        }
    }

    private var fillColor: Color {
        switch kind {
        case .primary: Color.tangerine
        case .tonal: Color.tangerineSoft
        case .ghost: Color.clear
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static func pill(_ kind: PillButtonStyle.Kind = .primary, small: Bool = false) -> PillButtonStyle {
        PillButtonStyle(kind: kind, small: small)
    }
}

/// AnyDrop's mark, drawn like the app icon: a tangerine ring around a disc with a down arrow.
struct AppMark: View {
    var size: CGFloat = 72

    var body: some View {
        MarkShape()
            .fill(.tangerine, style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .background(Color(rgb: 0x111419), in: .rect(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

/// The Android icon's 108-unit drawing, less its margin: the 72 units around the center fill the rect.
private struct MarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 72
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + (x - 54) * unit, y: rect.midY + (y - 54) * unit)
        }
        var path = Path()
        // Filled even-odd: the ring between the first two circles, the disc inside the third, the arrow cut out.
        let radii: [CGFloat] = [30.5, 27.5, 21]
        for radius in radii {
            path.addEllipse(in: CGRect(x: rect.midX - radius * unit, y: rect.midY - radius * unit,
                                       width: 2 * radius * unit, height: 2 * radius * unit))
        }
        let arrow: [(CGFloat, CGFloat)] = [(51.5, 44), (56.5, 44), (56.5, 55.2), (60.2, 51.5), (63.7, 55),
                                           (54, 64.7), (44.3, 55), (47.8, 51.5), (51.5, 55.2)]
        path.addLines(arrow.map { point($0.0, $0.1) })
        path.closeSubpath()
        return path
    }
}
