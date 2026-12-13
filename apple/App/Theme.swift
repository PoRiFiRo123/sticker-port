import SwiftUI

/// The look shared with Room Lights, Frame and Paisa Pulse: light and dark follow the system (Settings can force one),
/// content on solid grouped surfaces, Liquid Glass only for floating controls, one accent colour (Settings › Accent).
enum Theme {
    static var bg: Color { Color(.systemGroupedBackground) }
    static var surface: Color { Color(.secondarySystemGroupedBackground) }
    static var on: Color { Accent.color }
    static var text2: Color { Color(.secondaryLabel) }
    static var text3: Color { Color(.tertiaryLabel) }
    static var fill: Color { Color(.tertiarySystemFill) }
    static let radius: CGFloat = 22
}

/// Accent presets (same list as Room Lights); WhatsApp-ish green by default.
enum Accent {
    static let presets: [(key: String, name: String, hex: String)] = [
        ("green", "Green", "#30D158"), ("teal", "Teal", "#40C8E0"), ("blue", "Blue", "#0A84FF"), ("indigo", "Indigo", "#7D7AFF"),
        ("purple", "Purple", "#BF5AF2"), ("pink", "Pink", "#FF375F"), ("orange", "Orange", "#FF9F0A"), ("yellow", "Yellow", "#FFD60A"),
    ]
    static var key: String { UserDefaults.standard.string(forKey: "stickers.accent") ?? "green" }
    static var hex: String { (presets.first { $0.key == key } ?? presets[0]).hex }
    static var color: Color { Color(hex: hex) }
    static var name: String { (presets.first { $0.key == key } ?? presets[0]).name }
    /// Dark text on bright accents, white on deep ones.
    static var onAccent: Color { luminance(hex) > 0.4 ? Color(red: 0.07, green: 0.07, blue: 0.07) : .white }
    static func luminance(_ hex: String) -> Double {
        let c = rgb(hex)
        func f(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.0) + 0.7152 * f(c.1) + 0.0722 * f(c.2)
    }
    static func rgb(_ hex: String) -> (Double, Double, Double) {
        var v: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&v)
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}

extension Color {
    init(hex: String) { let c = Accent.rgb(hex); self.init(red: c.0, green: c.1, blue: c.2) }
}

// MARK: - Liquid Glass (iOS 26) with a material fallback on iOS 18

extension View {
    @ViewBuilder
    func glass(_ radius: CGFloat = 26, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            let g: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
            self.glassEffect(interactive ? g.interactive() : g, in: .rect(cornerRadius: radius))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.14)))
        }
    }

    @ViewBuilder
    func glassCapsule(tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            let g: Glass = tint.map { Glass.regular.tint($0).interactive() } ?? Glass.regular.interactive()
            self.glassEffect(g, in: .capsule)
        } else {
            self.background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.14)))
        }
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent).foregroundStyle(Accent.onAccent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent).foregroundStyle(Accent.onAccent) } else { self.buttonStyle(.bordered) }
        }
    }

    /// A solid content card (grouped surface), like the tiles in Room Lights.
    func card(_ padding: CGFloat = 16) -> some View {
        self.padding(padding).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

/// A soft accent glow behind the content (Room Lights' ambient background with no bulbs on).
struct AmbientBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Theme.bg
            RadialGradient(colors: [Theme.on.opacity(scheme == .dark ? 0.22 : 0.12), .clear], center: .top, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

/// The coloured rounded-square icon used in Settings rows (iOS Settings style).
struct SettingsLabel: View {
    var title: String
    var symbol: String
    var color: Color
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 29, height: 29).background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title).foregroundStyle(Color.primary)
        }
    }
}
