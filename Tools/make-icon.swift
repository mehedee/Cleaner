// Draws the app icon. Usage: swift Tools/make-icon.swift
import AppKit
let folder = "App/Assets.xcassets/AppIcon.appiconset/"
let colors: [(CGFloat, NSColor)] = [(0.17, NSColor(red: 0.10, green: 0.85, blue: 0.68, alpha: 1)), (0.26, NSColor(red: 0.45, green: 0.78, blue: 1, alpha: 1)), (0.15, NSColor(red: 1, green: 0.70, blue: 0.18, alpha: 1))]
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: NSRect(x: x * s, y: y * s, width: w * s, height: h * s), xRadius: r * s, yRadius: r * s) }
    let body = box(100, 100, 824, 824, 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = .black.withAlphaComponent(0.3); shadow.shadowBlurRadius = 24 * s; shadow.shadowOffset = NSSize(width: 0, height: -10 * s); shadow.set()
    NSColor.blue.setFill(); body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [NSColor(red: 0.16, green: 0.55, blue: 1, alpha: 1), NSColor(red: 0.04, green: 0.25, blue: 0.72, alpha: 1)])!.draw(in: body, angle: -70)
    // Three glass storage bars, emptying from top to bottom.
    for (i, fill) in [CGFloat(0.94), 0.62, 0.26].enumerated() {
        let y = 640 - CGFloat(i) * 178
        let track = box(212, y, 600, 136, 48)
        NSColor.white.withAlphaComponent(0.2).setFill(); track.fill()
        NSColor.white.withAlphaComponent(0.45).setStroke(); track.lineWidth = 4 * s; track.stroke()
        let bar = box(230, y + 18, 564 * fill, 100, 34)
        let c = colors[[2, 1, 0][i]].1
        NSGradient(colors: [c.blended(withFraction: 0.35, of: .white)!, c])!.draw(in: bar, angle: -90)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] { for scale in [1, 2] {
    let name = "icon_\(size)@\(scale)x.png"
    try! draw(size * scale).write(to: URL(fileURLWithPath: folder + name))
    images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
} }
try! JSONSerialization.data(withJSONObject: ["images": images, "info": ["author": "xcode", "version": 1]], options: .prettyPrinted).write(to: URL(fileURLWithPath: folder + "Contents.json"))
