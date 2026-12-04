#!/usr/bin/env swift
// Renders the app icon into an .appiconset folder.
//
//   swift Scripts/make-icon.swift Sources/Resources/Assets.xcassets/AppIcon.appiconset
//   (or: make icon)
//
// The artwork is a SwiftUI view drawn on a 1024×1024 canvas and rasterized with `ImageRenderer` at each
// required pixel size (vector at every size, so small icons stay crisp instead of being downscaled).
// It writes the 10 PNGs macOS needs (16…512 pt at 1x and 2x) and a matching Contents.json.
//
// Colors are hard-coded here on purpose: this is a build tool, not app UI, and can't import Theme.
// They mirror Theme.Palette (Sources/UI/Theme/Theme.swift); keep them in sync by hand.

import AppKit
import SwiftUI

// MARK: Palette (mirrors Theme.Palette)

enum IconPalette {
    static let midnight = Color(red: 0x0B / 255, green: 0x10 / 255, blue: 0x26 / 255)    // Theme.Palette.midnight
    static let deepIndigo = Color(red: 0x1B / 255, green: 0x1F / 255, blue: 0x3B / 255)  // Theme.Palette.deepIndigo
    static let moonGold = Color(red: 0xF5 / 255, green: 0xD9 / 255, blue: 0x8B / 255)    // Theme.Palette.highlight
    static let moonGoldShade = Color(red: 0xD9 / 255, green: 0xBB / 255, blue: 0x6E / 255) // darker moon gold (icon only)
    static let lavender = Color(red: 0xA7 / 255, green: 0xB4 / 255, blue: 0xFF / 255)    // Theme.Palette.accent
}

// MARK: Artwork

/// The macOS icon grid (Big Sur and later): a 1024 canvas with an 824×824 rounded-rect "plate" centered in it,
/// corner radius ≈ 185, and room around it for the drop shadow.
struct IconView: View {
    static let canvas: CGFloat = 1024
    static let plate: CGFloat = 824
    static let cornerRadius: CGFloat = 185

    var body: some View {
        ZStack {
            plate
                .shadow(color: .black.opacity(0.35), radius: 14, x: 0, y: 10)
        }
        .frame(width: Self.canvas, height: Self.canvas)
    }

    private var plate: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(colors: [IconPalette.midnight, IconPalette.deepIndigo],
                                      startPoint: .top, endPoint: .bottom))
            // A faint lavender glow behind the kettle gives the dark plate some depth.
            RadialGradient(colors: [IconPalette.lavender.opacity(0.16), .clear],
                           center: UnitPoint(x: 0.42, y: 0.52), startRadius: 0, endRadius: 420)
            stars
            kettle
                .offset(y: 40)
            // Subtle rim so the plate reads against dark Dock/desktop backgrounds.
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom),
                lineWidth: 3
            )
        }
        .frame(width: Self.plate, height: Self.plate)
        .clipShape(shape)
    }

    /// The kettle: the same silhouette as the menu bar glyph (Sources/UI/MenuBar/KettleGlyph.swift), drawn
    /// on an 18-unit grid and scaled up, in moon gold with lavender steam.
    private var kettle: some View {
        let side: CGFloat = 600
        // Opaque colors only: the parts overlap, so any transparency would show seams.
        let gold = LinearGradient(colors: [IconPalette.moonGold, IconPalette.moonGoldShade],
                                  startPoint: .top, endPoint: .bottom)
        let stroke = StrokeStyle(lineWidth: side / 18 * 1.5, lineCap: .round)
        return ZStack {
            KettleBody().fill(gold)
            KettleSpout().stroke(gold, style: stroke)
            KettleHandle().stroke(gold, style: StrokeStyle(lineWidth: side / 18 * 1.4, lineCap: .round))
            KettleSteam(x: 7.2).stroke(IconPalette.lavender.opacity(0.9), style: StrokeStyle(lineWidth: side / 18 * 1.1, lineCap: .round))
            KettleSteam(x: 10.8, lift: 0.9).stroke(IconPalette.lavender.opacity(0.55), style: StrokeStyle(lineWidth: side / 18 * 1.1, lineCap: .round))
        }
        .frame(width: side, height: side)
        .compositingGroup()
        .shadow(color: IconPalette.moonGold.opacity(0.3), radius: 36)
    }

    /// A few fixed stars (deterministic, so the icon is reproducible).
    private var stars: some View {
        let points: [(x: CGFloat, y: CGFloat, r: CGFloat, o: Double)] = [
            (-290, -280, 7, 0.75), (-170, -330, 4, 0.5), (-320, -60, 4, 0.45),
            (90, -300, 5, 0.55), (300, 40, 6, 0.6), (240, 250, 4, 0.45),
            (-250, 260, 5, 0.5), (40, 320, 3.5, 0.4),
        ]
        return ZStack {
            ForEach(points.indices, id: \.self) { i in
                let p = points[i]
                Circle()
                    .fill(Color.white.opacity(p.o))
                    .frame(width: p.r * 2, height: p.r * 2)
                    .offset(x: p.x, y: p.y)
            }
        }
    }
}

/// Maps the glyph's 18 × 18 grid (y down) into `rect`.
private func grid(_ rect: CGRect) -> (CGFloat, CGFloat) -> CGPoint {
    let u = rect.width / 18
    return { x, y in CGPoint(x: rect.minX + x * u, y: rect.minY + y * u) }
}

struct KettleBody: Shape {
    func path(in rect: CGRect) -> Path {
        let p = grid(rect), u = rect.width / 18
        var path = Path()
        path.move(to: p(5.2, 9.2))
        path.addLine(to: p(12.8, 9.2))
        path.addCurve(to: p(15, 15.2), control1: p(14.2, 9.6), control2: p(15, 12.6))
        path.addCurve(to: p(13.6, 16.6), control1: p(15, 16.1), control2: p(14.5, 16.6))
        path.addLine(to: p(4.4, 16.6))
        path.addCurve(to: p(3, 15.2), control1: p(3.5, 16.6), control2: p(3, 16.1))
        path.addCurve(to: p(5.2, 9.2), control1: p(3, 12.6), control2: p(3.8, 9.6))
        path.closeSubpath()
        path.addRoundedRect(in: CGRect(origin: p(6, 7.6), size: CGSize(width: 6 * u, height: 1.2 * u)),
                            cornerSize: CGSize(width: 0.6 * u, height: 0.6 * u))
        path.addEllipse(in: CGRect(origin: p(8.1, 6.2), size: CGSize(width: 1.8 * u, height: 1.6 * u)))
        return path
    }
}

struct KettleSpout: Shape {
    func path(in rect: CGRect) -> Path {
        let p = grid(rect)
        var path = Path()
        path.move(to: p(3.9, 12.4))
        path.addCurve(to: p(0.9, 9.6), control1: p(2.4, 12.2), control2: p(1.6, 10.8))
        return path
    }
}

struct KettleHandle: Shape {
    func path(in rect: CGRect) -> Path {
        let p = grid(rect)
        var path = Path()
        path.move(to: p(13.6, 10.4))
        path.addCurve(to: p(14.8, 14), control1: p(17.4, 10.2), control2: p(17.4, 13.6))
        return path
    }
}

/// One S-shaped wisp above the lid; `lift` raises it (in grid units).
struct KettleSteam: Shape {
    var x: CGFloat
    var lift: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let p = grid(rect)
        let bottom = 5.2 - lift
        var path = Path()
        path.move(to: p(x, bottom))
        path.addCurve(to: p(x, bottom - 3.4), control1: p(x - 1.3, bottom - 1.1), control2: p(x + 1.3, bottom - 2.3))
        return path
    }
}

// MARK: Rendering

struct IconSlot {
    let points: Int
    let scale: Int
    var pixels: Int { points * scale }
    var filename: String { "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png" }
}

let slots: [IconSlot] = [16, 32, 128, 256, 512].flatMap { [IconSlot(points: $0, scale: 1), IconSlot(points: $0, scale: 2)] }

@MainActor
func writePNG(pixels: Int, to url: URL) throws {
    let renderer = ImageRenderer(content: IconView())
    renderer.scale = CGFloat(pixels) / IconView.canvas
    renderer.isOpaque = false
    guard let cgImage = renderer.cgImage else {
        throw NSError(domain: "make-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "ImageRenderer returned no image"])
    }
    guard cgImage.width == pixels, cgImage.height == pixels else {
        throw NSError(domain: "make-icon", code: 2, userInfo: [NSLocalizedDescriptionKey:
            "Expected \(pixels)px, got \(cgImage.width)×\(cgImage.height)"])
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: pixels, height: pixels)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make-icon", code: 3, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
    }
    try data.write(to: url, options: .atomic)
}

func contentsJSON() throws -> Data {
    let images: [[String: String]] = slots.map {
        ["idiom": "mac", "size": "\($0.points)x\($0.points)", "scale": "\($0.scale)x", "filename": $0.filename]
    }
    let root: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
    return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
}

let arguments = CommandLine.arguments.dropFirst()
guard let outputPath = arguments.first else {
    FileHandle.standardError.write(Data("usage: swift Scripts/make-icon.swift <AppIcon.appiconset directory>\n".utf8))
    exit(64)
}
let outputDirectory = URL(fileURLWithPath: outputPath, isDirectory: true)

// ImageRenderer is main-actor isolated; top-level script code runs on the main thread.
MainActor.assumeIsolated {
    do {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        for slot in slots {
            try writePNG(pixels: slot.pixels, to: outputDirectory.appending(path: slot.filename))
            print("wrote \(slot.filename) (\(slot.pixels)px)")
        }
        try contentsJSON().write(to: outputDirectory.appending(path: "Contents.json"), options: .atomic)
        print("wrote Contents.json")
    } catch {
        FileHandle.standardError.write(Data("make-icon: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}
