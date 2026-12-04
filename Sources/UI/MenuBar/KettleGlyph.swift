import AppKit

/// The menu bar kettle, drawn in code (SF Symbols has no kettle). A template image, so macOS tints it like the
/// system icons in light and dark menu bars.
enum KettleGlyph {
    static let size = NSSize(width: 18, height: 18)

    /// The kettle; with `steam` (0..<1, one puff cycle) two wisps rise from the lid and fade.
    static func image(steam: Double? = nil) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            draw(steam: steam)
            return true
        }
        image.isTemplate = true
        return image
    }

    // Coordinates are in points, y pointing down, on the 18 × 18 canvas.
    private static func draw(steam: Double?) {
        NSColor.black.set()

        // Body: a squat rounded shape, wider at the base.
        let body = NSBezierPath()
        body.move(to: NSPoint(x: 5.2, y: 9.2))
        body.line(to: NSPoint(x: 12.8, y: 9.2))
        body.curve(to: NSPoint(x: 15, y: 15.2), controlPoint1: NSPoint(x: 14.2, y: 9.6), controlPoint2: NSPoint(x: 15, y: 12.6))
        body.curve(to: NSPoint(x: 13.6, y: 16.6), controlPoint1: NSPoint(x: 15, y: 16.1), controlPoint2: NSPoint(x: 14.5, y: 16.6))
        body.line(to: NSPoint(x: 4.4, y: 16.6))
        body.curve(to: NSPoint(x: 3, y: 15.2), controlPoint1: NSPoint(x: 3.5, y: 16.6), controlPoint2: NSPoint(x: 3, y: 16.1))
        body.curve(to: NSPoint(x: 5.2, y: 9.2), controlPoint1: NSPoint(x: 3, y: 12.6), controlPoint2: NSPoint(x: 3.8, y: 9.6))
        body.close()
        body.fill()

        // Lid and knob.
        NSBezierPath(roundedRect: NSRect(x: 6, y: 7.6, width: 6, height: 1.2), xRadius: 0.6, yRadius: 0.6).fill()
        NSBezierPath(ovalIn: NSRect(x: 8.1, y: 6.2, width: 1.8, height: 1.6)).fill()

        // Spout (left) and handle (right).
        let spout = NSBezierPath()
        spout.move(to: NSPoint(x: 3.9, y: 12.4))
        spout.curve(to: NSPoint(x: 0.9, y: 9.6), controlPoint1: NSPoint(x: 2.4, y: 12.2), controlPoint2: NSPoint(x: 1.6, y: 10.8))
        spout.lineWidth = 1.5
        spout.lineCapStyle = .round
        spout.stroke()

        let handle = NSBezierPath()
        handle.move(to: NSPoint(x: 13.6, y: 10.4))
        handle.curve(to: NSPoint(x: 14.8, y: 14), controlPoint1: NSPoint(x: 17.4, y: 10.2), controlPoint2: NSPoint(x: 17.4, y: 13.6))
        handle.lineWidth = 1.4
        handle.lineCapStyle = .round
        handle.stroke()

        if let steam {
            wisp(x: 7.2, phase: steam)
            wisp(x: 10.8, phase: (steam + 0.5).truncatingRemainder(dividingBy: 1))
        }
    }

    /// A small S-shaped wisp that rises about 1.6 pt over one cycle, fading in and out (stays inside the canvas).
    private static func wisp(x: Double, phase: Double) {
        let alpha = sin(.pi * phase)
        guard alpha > 0.05 else { return }
        let bottom = 5.4 - 1.6 * phase
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: bottom))
        path.curve(to: NSPoint(x: x, y: bottom - 3.4),
                   controlPoint1: NSPoint(x: x - 1.3, y: bottom - 1.1),
                   controlPoint2: NSPoint(x: x + 1.3, y: bottom - 2.3))
        path.lineWidth = 1.1
        path.lineCapStyle = .round
        NSColor.black.withAlphaComponent(alpha).set()
        path.stroke()
        NSColor.black.set()
    }
}
