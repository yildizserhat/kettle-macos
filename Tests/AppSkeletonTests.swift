import Foundation
import Testing
@testable import AppCore

@Suite("App skeleton")
struct AppSkeletonTests {
    @Test func appNameComesFromBuildSettings() {
        #expect(AppInfo.name == "Kettle")
        #expect(AppInfo.bundleIdentifier == "com.serhat.kettle")
        #expect(AppPaths.supportDirectory.lastPathComponent == AppInfo.name)
        #expect(AppInfo.isRunningTests)
    }

    @Test func hexColorDecoding() {
        let c = RGBColor(hex: 0xFF8000)
        #expect(c.red == 1)
        #expect(abs(c.green - 128.0 / 255) < 1e-9)
        #expect(c.blue == 0)
    }

    /// keep WCAG AA (≥ 4.5:1) for text on every background it's used on.
    @Test(arguments: [Theme.Palette.midnight, Theme.Palette.deepIndigo, Theme.Palette.surface, Theme.Palette.surfaceRaised])
    func textContrastMeetsAA(background: UInt32) {
        let bg = RGBColor(hex: background)
        for fg in [Theme.Palette.textPrimary, Theme.Palette.textSecondary, Theme.Palette.accent,
                   Theme.Palette.highlight, Theme.Palette.success, Theme.Palette.failure, Theme.Palette.warning] {
            #expect(RGBColor(hex: fg).contrastRatio(with: bg) >= 4.5, "0x\(String(fg, radix: 16)) on 0x\(String(background, radix: 16))")
        }
    }

    @Test func accentButtonTextContrast() {
        #expect(RGBColor(hex: Theme.Palette.midnight).contrastRatio(with: RGBColor(hex: Theme.Palette.accent)) >= 4.5)
    }

    @Test func starfieldIsDeterministic() {
        let a = Star.generate(count: 40, seed: Theme.Starfield.seed)
        let b = Star.generate(count: 40, seed: Theme.Starfield.seed)
        #expect(a == b)
        #expect(a.count == 40)
        #expect(a != Star.generate(count: 40, seed: 42))
        for star in a {
            #expect((0...1).contains(star.x) && (0...1).contains(star.y))
            #expect((0.2...0.6).contains(star.opacity))
        }
    }
}
