import SwiftUI
import AppKit

extension Color {
    init(light: UInt32, dark: UInt32) {
        func c(_ h: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark) : c(light) })
    }
    static let back = Color(light: 0xF4F3FA, dark: 0x14131B)
    static let card = Color(light: 0xFFFFFF, dark: 0x201E2A)
    static let ink = Color(light: 0x1F1B33, dark: 0xF2F0FA)
    static let soft = Color(light: 0x6E6985, dark: 0xA29DB8)
    static let track = Color(light: 0xE6E3F1, dark: 0x2E2B3B)
    static let warn = Color(light: 0xC2334D, dark: 0xFF8597)
}

/// Each person has a colour of their own, everywhere.
struct Tint: Equatable {
    let color: Color, ink: Color    // ink is the same colour, readable as text.
    static let all = [
        Tint(color: Color(light: 0xE0476B, dark: 0xE8587A), ink: Color(light: 0xBE2B50, dark: 0xFF9DB3)),
        Tint(color: Color(light: 0x3C7DD9, dark: 0x4A8BE6), ink: Color(light: 0x2462B8, dark: 0x92C0FF)),
        Tint(color: Color(light: 0x7A5FD6, dark: 0x8C72E8), ink: Color(light: 0x5B41B5, dark: 0xC2B3FF)),
    ]
}

struct Card: ViewModifier {
    var pad: CGFloat = 14
    func body(content: Content) -> some View { content.padding(pad).background(Color.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
}
extension View { func card(_ pad: CGFloat = 14) -> some View { modifier(Card(pad: pad)) } }

struct BigButton: ButtonStyle {
    var tint: Tint
    var filled = true
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 14, weight: .semibold)).foregroundStyle(filled ? Color.white : .ink)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background { Capsule().fill(filled ? tint.color : Color.track) }
            .brightness(over && enabled ? 0.04 : 0).scaleEffect(c.isPressed ? 0.98 : 1).opacity(enabled ? 1 : 0.45)
            .contentShape(Capsule()).onHover { over = $0 }
            .animation(.easeOut(duration: 0.12), value: c.isPressed)
    }
}
struct SoftButton: ButtonStyle {
    var color: Color = .soft
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 9).frame(height: 26)
            .background(Color.track.opacity(over ? 1 : 0), in: Capsule())
            .contentShape(Capsule()).opacity(c.isPressed ? 0.6 : 1).onHover { over = $0 }
    }
}
