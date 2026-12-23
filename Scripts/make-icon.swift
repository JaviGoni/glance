// Draws the Glance app icon into an .iconset folder: `swift Scripts/make-icon.swift <out.iconset>`
// Two concentric gauges (5 h and weekly) on a night-blue squircle.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Gauge spans 240°, from lower-left (210°) clockwise to lower-right (-30°).
func arc(center: NSPoint, radius: CGFloat, fraction: CGFloat, width: CGFloat, color: NSColor) {
    let path = NSBezierPath()
    path.appendArc(withCenter: center, radius: radius, startAngle: 210, endAngle: 210 - 240 * fraction, clockwise: true)
    path.lineWidth = width
    path.lineCapStyle = .round
    color.setStroke()
    path.stroke()
}

func drawIcon(_ size: CGFloat) {
    let s = size / 1024
    let tile = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let squircle = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.shadowBlurRadius = 24 * s
    shadow.set()
    color(0x1B2350).setFill()
    squircle.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(starting: color(0x34479E), ending: color(0x111734))!.draw(in: squircle, angle: -90)

    let center = NSPoint(x: 512 * s, y: 480 * s)
    let track = color(0xFFFFFF, 0.13)
    arc(center: center, radius: 270 * s, fraction: 1, width: 64 * s, color: track)
    arc(center: center, radius: 270 * s, fraction: 0.68, width: 64 * s, color: color(0xFF8A4C))
    arc(center: center, radius: 170 * s, fraction: 1, width: 52 * s, color: track)
    arc(center: center, radius: 170 * s, fraction: 0.36, width: 52 * s, color: color(0x4FD1C5))

    let dot = NSBezierPath(ovalIn: NSRect(x: center.x - 34 * s, y: center.y - 34 * s, width: 68 * s, height: 68 * s))
    color(0xFFFFFF, 0.92).setFill()
    dot.fill()
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        drawIcon(CGFloat(px))
        NSGraphicsContext.restoreGraphicsState()
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
print("Wrote \(out.path)")
