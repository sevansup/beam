// Renders Resources/AppIcon.icns — gradient squircle with an ultrawide + laptop glyph.
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(colors: [NSColor(red: 0.16, green: 0.20, blue: 0.42, alpha: 1),
                        NSColor(red: 0.06, green: 0.07, blue: 0.16, alpha: 1)])!.draw(in: bg, angle: -90)
    let glow = NSGradient(colors: [NSColor(red: 0.36, green: 0.58, blue: 1, alpha: 1),
                                   NSColor(red: 0.66, green: 0.42, blue: 1, alpha: 1)])!
    // ultrawide
    let w = rect.width * 0.66, h = rect.width * 0.17
    let ext = NSRect(x: rect.midX - w / 2, y: rect.midY + rect.height * 0.04, width: w, height: h)
    glow.draw(in: NSBezierPath(roundedRect: ext, xRadius: h * 0.16, yRadius: h * 0.16), angle: 0)
    // laptop
    let lw = rect.width * 0.3, lh = rect.width * 0.19
    let lap = NSRect(x: rect.midX - lw / 2, y: ext.minY - rect.height * 0.06 - lh, width: lw, height: lh)
    glow.draw(in: NSBezierPath(roundedRect: lap, xRadius: lh * 0.12, yRadius: lh * 0.12), angle: 0)
    NSColor.white.withAlphaComponent(0.85).setFill()
    NSBezierPath(roundedRect: NSRect(x: rect.midX - lw * 0.68, y: lap.minY - lh * 0.13, width: lw * 1.36, height: lh * 0.13),
                 xRadius: lh * 0.06, yRadius: lh * 0.06).fill()
    // beam rays between
    NSColor.white.withAlphaComponent(0.9).setStroke()
    for dx in [-0.09, 0.0, 0.09] {
        let p = NSBezierPath(); p.lineWidth = max(1, s * 0.018); p.lineCapStyle = .round
        p.move(to: NSPoint(x: rect.midX + rect.width * dx * 0.5, y: lap.maxY + rect.height * 0.012))
        p.line(to: NSPoint(x: rect.midX + rect.width * dx, y: ext.minY - rect.height * 0.012))
        p.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)@2x.png"))
}
