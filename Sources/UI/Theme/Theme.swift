import SwiftUI

/// The "sleepy night" design system. Every color, font and spacing value used by views lives here
/// (no hard-coded colors in views).
enum Theme {
    enum Colors {
        // Background gradient
        static let midnight = Color(hex: Palette.midnight)
        static let deepIndigo = Color(hex: Palette.deepIndigo)
        // Surfaces
        static let surface = Color(hex: Palette.surface)
        static let surfaceRaised = Color(hex: Palette.surfaceRaised)
        static let border = Color.white.opacity(0.06)
        static let borderStrong = Color.white.opacity(0.12)
        static let hover = Color.white.opacity(0.05)
        // Text
        static let textPrimary = Color(hex: Palette.textPrimary)
        static let textSecondary = Color(hex: Palette.textSecondary)
        static let textOnAccent = Color(hex: Palette.midnight)
        // Accents & states
        static let accent = Color(hex: Palette.accent)
        static let highlight = Color(hex: Palette.highlight)
        static let success = Color(hex: Palette.success)
        static let failure = Color(hex: Palette.failure)
        static let warning = Color(hex: Palette.warning)
        static let star = Color.white
        static let outputBackground = Color(hex: Palette.outputBackground)
    }

    /// Raw hex values, kept separate so tests can check contrast (WCAG AA) without SwiftUI.
    enum Palette {
        static let midnight: UInt32 = 0x0B1026
        static let deepIndigo: UInt32 = 0x1B1F3B
        static let surface: UInt32 = 0x161A33
        static let surfaceRaised: UInt32 = 0x1E2343
        static let textPrimary: UInt32 = 0xE6E8F5
        static let textSecondary: UInt32 = 0x8A90B8
        static let accent: UInt32 = 0xA7B4FF
        static let highlight: UInt32 = 0xF5D98B
        static let success: UInt32 = 0x7FD6B5
        static let failure: UInt32 = 0xFF8A8A
        static let warning: UInt32 = 0xF2B66D
        static let outputBackground: UInt32 = 0x0A0D20
    }

    static var backgroundGradient: LinearGradient {
        LinearGradient(colors: [Colors.midnight, Colors.deepIndigo], startPoint: .top, endPoint: .bottom)
    }

    enum Fonts {
        // Headings: SF Pro Rounded.
        static let largeTitle = Font.system(size: 22, weight: .semibold, design: .rounded)
        static let title = Font.system(size: 17, weight: .semibold, design: .rounded)
        static let headline = Font.system(size: 13, weight: .semibold, design: .rounded)
        static let sectionHeader = Font.system(size: 11, weight: .semibold, design: .rounded)
        // Body: regular SF.
        static let body = Font.system(size: 13)
        static let callout = Font.system(size: 12)
        static let caption = Font.system(size: 11)
        // Times and countdowns: monospaced digits so they don't jitter.
        static let nextRun = Font.system(size: 15, weight: .medium, design: .rounded).monospacedDigit()
        static let time = Font.system(size: 13, weight: .medium).monospacedDigit()
        static let timeSmall = Font.system(size: 11).monospacedDigit()
        // Command output: SF Mono.
        static let mono = Font.system(size: 11.5, design: .monospaced)
    }

    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Metrics {
        static let cornerRadius: CGFloat = 12
        static let smallCornerRadius: CGFloat = 8
        static let borderWidth: CGFloat = 1
        static let popoverWidth: CGFloat = 340
        static let popoverHeaderHeight: CGFloat = 92
        static let settingsWidth: CGFloat = 800
        static let settingsHeight: CGFloat = 560
        static let settingsMinWidth: CGFloat = 640
        static let settingsMinHeight: CGFloat = 440
        static let sidebarWidth: CGFloat = 180
    }

    enum Starfield {
        static let starCount = 40
        static let seed: UInt64 = 0x5EE9_7A11_0C0F_FEE5
        static let minOpacity = 0.20
        static let maxOpacity = 0.60
        static let minRadius = 0.5
        static let maxRadius = 1.3
        /// Twinkle is a very slow sine on opacity (radians per second).
        static let twinkleSpeed = 0.25...0.7
        static let twinkleDepth = 0.35
        static let twinkleFrameInterval: TimeInterval = 0.2
    }

    enum Motion {
        static let hover = Animation.easeOut(duration: 0.12)
    }
}

/// An sRGB color decoded from 0xRRGGBB. Pure value type, so it is unit-testable.
struct RGBColor: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(hex: UInt32) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    /// WCAG 2.x relative luminance.
    var relativeLuminance: Double {
        func channel(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    /// WCAG contrast ratio (1…21). AA for normal text requires ≥ 4.5.
    func contrastRatio(with other: RGBColor) -> Double {
        let (a, b) = (relativeLuminance, other.relativeLuminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let rgb = RGBColor(hex: hex)
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: opacity)
    }
}
