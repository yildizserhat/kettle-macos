import SwiftUI

/// A subtle, static starfield: ~40 tiny dots at 20–60% opacity, positioned from a fixed seed
/// so they never jump between renders. Optionally twinkles very slowly; never when Reduce Motion is on.
struct Starfield: View {
    var twinkle: Bool = true
    private let stars: [Star]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(twinkle: Bool = true, count: Int = Theme.Starfield.starCount, seed: UInt64 = Theme.Starfield.seed) {
        self.twinkle = twinkle
        self.stars = Star.generate(count: count, seed: seed)
    }

    var body: some View {
        Group {
            if twinkle && !reduceMotion {
                TimelineView(.periodic(from: .now, by: Theme.Starfield.twinkleFrameInterval)) { context in
                    canvas(time: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                canvas(time: nil)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func canvas(time: TimeInterval?) -> some View {
        Canvas { context, size in
            for star in stars {
                var opacity = star.opacity
                if let time {
                    let wave = (sin(time * star.twinkleSpeed + star.phase) + 1) / 2   // 0…1
                    opacity *= 1 - Theme.Starfield.twinkleDepth * wave
                }
                let rect = CGRect(
                    x: star.x * size.width - star.radius,
                    y: star.y * size.height - star.radius,
                    width: star.radius * 2,
                    height: star.radius * 2
                )
                context.fill(Path(ellipseIn: rect), with: .color(Theme.Colors.star.opacity(opacity)))
            }
        }
    }
}

/// One star; coordinates are normalized (0…1) so the field scales with its container.
struct Star: Equatable, Sendable {
    let x: Double
    let y: Double
    let radius: Double
    let opacity: Double
    let phase: Double
    let twinkleSpeed: Double

    static func generate(count: Int, seed: UInt64) -> [Star] {
        var rng = SeededGenerator(seed: seed)
        let s = Theme.Starfield.self
        return (0..<count).map { _ in
            Star(
                x: Double.random(in: 0...1, using: &rng),
                y: Double.random(in: 0...1, using: &rng),
                radius: Double.random(in: s.minRadius...s.maxRadius, using: &rng),
                opacity: Double.random(in: s.minOpacity...s.maxOpacity, using: &rng),
                phase: Double.random(in: 0...(2 * .pi), using: &rng),
                twinkleSpeed: Double.random(in: s.twinkleSpeed, using: &rng)
            )
        }
    }
}

/// SplitMix64: tiny, deterministic PRNG so the starfield is identical on every render and launch.
struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
