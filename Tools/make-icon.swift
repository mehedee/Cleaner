// Draws the app icon in every finish. Usage: swift Tools/make-icon.swift
// A machined ring with an opening, and a four-pointed spark inside it.
import AppKit

struct Finish {
    let name: String
    let body: [UInt32], edge: UInt32      // the tile, top to bottom, and its lit rim
    let metal: [UInt32]                   // the ring's reflections, going once around
    let well: [UInt32]                    // the disc inside the ring, top to bottom
    let spark: [UInt32], glow: UInt32
    let gloss: CGFloat
}
let finishes = [
    Finish(name: "Obsidian", body: [0x33363C, 0x121316, 0x050506], edge: 0x9AA0AA, metal: [0xFFFFFF, 0x7E848E, 0xE9ECF0, 0x555B65, 0xD5D9DF, 0x6B717B, 0xF7F8FA, 0x8A909A], well: [0x050506, 0x1B1D21], spark: [0xFFFFFF, 0xC3C9D2], glow: 0xDCE6F5, gloss: 0.26),
    Finish(name: "Graphite", body: [0x5A5C60, 0x3A3C40, 0x27282B], edge: 0xA7A9AD, metal: [0xFFF1D6, 0x9A7B4C, 0xEBCF9C, 0x7C6139, 0xE3C48E, 0x8D6F43, 0xFBE7C3, 0xA98957], well: [0x1C1D1F, 0x37393D], spark: [0xFFF3DC, 0xDDBB80], glow: 0xE9C98F, gloss: 0.10),
    Finish(name: "Porcelain", body: [0xFFFFFF, 0xF4F3F0, 0xDCDAD5], edge: 0xFFFFFF, metal: [0x6C7078, 0x1E2024, 0x8E929A, 0x15161A, 0x73777F, 0x1B1D21, 0x969AA2, 0x2A2C31], well: [0xD2D0CB, 0xF7F6F4], spark: [0x3A3D43, 0x0E0F11], glow: 0xFFFFFF, gloss: 0.0),
    Finish(name: "Midnight", body: [0x2C4A86, 0x12224A, 0x070E24], edge: 0x8FB2F2, metal: [0xFFFFFF, 0x6F93D6, 0xD9E7FF, 0x3D5FA3, 0xB9D0FA, 0x5576B8, 0xF1F6FF, 0x7C9EDD], well: [0x050A1B, 0x16285A], spark: [0xFFFFFF, 0xA9CBFF], glow: 0x8DB8FF, gloss: 0.20),
    Finish(name: "Ember", body: [0x6E2A24, 0x35100F, 0x160606], edge: 0xE7A08C, metal: [0xFFEDE2, 0xB4604A, 0xF6C0A4, 0x7E3628, 0xEBA686, 0x97493A, 0xFFDFCB, 0xC57A60], well: [0x120404, 0x431713], spark: [0xFFF4EC, 0xF3B596], glow: 0xFF9E78, gloss: 0.20),
]

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, alpha])! }
func mix(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> CGColor {
    func part(_ shift: UInt32) -> CGFloat { (CGFloat(a >> shift & 255) * (1 - t) + CGFloat(b >> shift & 255) * t) / 255 }
    return CGColor(colorSpace: space, components: [part(16), part(8), part(0), 1])!
}
func gradient(_ colors: [CGColor]) -> CGGradient { CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)! }

func squircle(_ r: CGRect) -> CGPath {
    // Superellipse, close to the shape macOS uses.
    let path = CGMutablePath(), n: CGFloat = 5, a = r.width / 2, c = CGPoint(x: r.midX, y: r.midY)
    for i in 0..<720 {
        let t = CGFloat(i) / 720 * 2 * .pi, x = cos(t), y = sin(t)
        let p = CGPoint(x: c.x + a * copysign(pow(abs(x), 2 / n), x), y: c.y + a * copysign(pow(abs(y), 2 / n), y))
        i == 0 ? path.move(to: p) : path.addLine(to: p)
    }
    path.closeSubpath()
    return path
}

func draw(_ f: Finish, _ px: Int) -> CGImage {
    let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    g.setAllowsAntialiasing(true); g.interpolationQuality = .high
    let box = CGRect(x: 100, y: 100, width: 824, height: 824), tile = squircle(box), c = CGPoint(x: 512, y: 512)
    func clipped(_ path: CGPath, evenOdd: Bool = false, _ work: () -> Void) { g.saveGState(); g.addPath(path); g.clip(using: evenOdd ? .evenOdd : .winding); work(); g.restoreGState() }
    func linear(_ colors: [CGColor], from: CGFloat, to: CGFloat) { g.drawLinearGradient(gradient(colors), start: CGPoint(x: 512, y: from), end: CGPoint(x: 512, y: to), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }

    // Tile
    g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0.36)); g.addPath(tile); g.setFillColor(color(f.body[1])); g.fillPath(); g.restoreGState()
    clipped(tile) {
        linear(f.body.map { color($0) }, from: box.maxY, to: box.minY)
        g.drawRadialGradient(gradient([color(f.edge, 0.30), color(f.edge, 0)]), startCenter: CGPoint(x: 512, y: 960), startRadius: 0, endCenter: CGPoint(x: 512, y: 960), endRadius: 560, options: [])
    }

    // Ring
    let outer: CGFloat = 292, inner: CGFloat = 184, gap: CGFloat = 0.62, middle = (outer + inner) / 2, cap = (outer - inner) / 2
    let ring = CGMutablePath()
    ring.addArc(center: c, radius: outer, startAngle: gap, endAngle: -gap, clockwise: false)
    ring.addArc(center: CGPoint(x: c.x + cos(-gap) * middle, y: c.y + sin(-gap) * middle), radius: cap, startAngle: -gap, endAngle: -gap + .pi, clockwise: false)
    ring.addArc(center: c, radius: inner, startAngle: -gap, endAngle: gap, clockwise: true)
    ring.addArc(center: CGPoint(x: c.x + cos(gap) * middle, y: c.y + sin(gap) * middle), radius: cap, startAngle: gap + .pi, endAngle: gap, clockwise: false)
    ring.closeSubpath()
    // The sunken disc the ring sits in.
    let seat = CGPath(ellipseIn: CGRect(x: c.x - 330, y: c.y - 330, width: 660, height: 660), transform: nil)
    clipped(seat) { linear([color(f.well[0], 0.85), color(f.well[1], 0.75)], from: c.y + 330, to: c.y - 330) }
    g.addPath(seat); g.setStrokeColor(color(f.edge, 0.20)); g.setLineWidth(3); g.strokePath()

    g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -16), blur: 30, color: color(0, f.name == "Porcelain" ? 0.4 : 0.75)); g.addPath(ring); g.setFillColor(color(f.metal[1])); g.fillPath(); g.restoreGState()
    clipped(ring) {
        // Brushed metal: reflections that turn with the angle.
        let steps = 1440, count = f.metal.count
        for i in 0..<steps {
            let a = CGFloat(i) / CGFloat(steps) * 2 * .pi, at = (CGFloat(i) / CGFloat(steps) * CGFloat(count) + 0.8).truncatingRemainder(dividingBy: CGFloat(count)), k = Int(at), t = at - CGFloat(k), ease = t * t * (3 - 2 * t)
            g.move(to: c); g.addLine(to: CGPoint(x: c.x + cos(a) * 340, y: c.y + sin(a) * 340)); g.addLine(to: CGPoint(x: c.x + cos(a + 0.0066) * 340, y: c.y + sin(a + 0.0066) * 340)); g.closePath()
            g.setFillColor(mix(f.metal[k], f.metal[(k + 1) % count], ease)); g.fillPath()
        }
        // Rounded over: dark at both edges, bright along the crown.
        let shape: [(CGFloat, CGColor)] = [(0, color(0, 0.55)), (0.16, color(0, 0.10)), (0.42, color(0xFFFFFF, 0.26)), (0.62, color(0xFFFFFF, 0)), (0.86, color(0, 0.14)), (1, color(0, 0.5))]
        let round = CGGradient(colorsSpace: space, colors: shape.map(\.1) as CFArray, locations: shape.map(\.0))!
        g.drawRadialGradient(round, startCenter: c, startRadius: inner, endCenter: c, endRadius: outer, options: [])
        linear([color(0xFFFFFF, 0.28), color(0xFFFFFF, 0), color(0, 0.28)], from: c.y + outer, to: c.y - outer)
    }
    g.addPath(ring); g.setStrokeColor(color(0xFFFFFF, f.name == "Porcelain" ? 0.12 : 0.34)); g.setLineWidth(2.5); g.strokePath()

    // Spark
    let spark = CGMutablePath(), long: CGFloat = 128, waist: CGFloat = 0.13
    let tips = (0..<4).map { CGPoint(x: c.x + cos(CGFloat($0) * .pi / 2) * long, y: c.y + sin(CGFloat($0) * .pi / 2) * long) }
    spark.move(to: tips[0])
    for i in 0..<4 {
        let next = tips[(i + 1) % 4], a = tips[i]
        func toward(_ p: CGPoint) -> CGPoint { CGPoint(x: c.x + (p.x - c.x) * waist, y: c.y + (p.y - c.y) * waist) }
        spark.addCurve(to: next, control1: CGPoint(x: toward(a).x + (next.x - c.x) * 0.06, y: toward(a).y + (next.y - c.y) * 0.06), control2: CGPoint(x: toward(next).x + (a.x - c.x) * 0.06, y: toward(next).y + (a.y - c.y) * 0.06))
    }
    spark.closeSubpath()
    if f.name != "Porcelain" { g.drawRadialGradient(gradient([color(f.glow, 0.42), color(f.glow, 0.10), color(f.glow, 0)]), startCenter: c, startRadius: 0, endCenter: c, endRadius: 176, options: []) }
    clipped(spark) { linear(f.spark.map { color($0) }, from: c.y + long, to: c.y - long) }

    // Polish: a curved reflection over the top half, then a lit rim.
    if f.gloss > 0 {
        clipped(tile) {
            let shine = CGMutablePath()
            shine.move(to: CGPoint(x: 60, y: 1000)); shine.addLine(to: CGPoint(x: 1000, y: 1000)); shine.addLine(to: CGPoint(x: 1000, y: 640))
            shine.addQuadCurve(to: CGPoint(x: 60, y: 470), control: CGPoint(x: 520, y: 500)); shine.closeSubpath()
            g.addPath(shine); g.clip()
            linear([color(0xFFFFFF, f.gloss), color(0xFFFFFF, f.gloss * 0.12)], from: box.maxY, to: 500)
        }
    }
    clipped(tile) {
        g.addPath(tile); g.setLineWidth(9); g.replacePathWithStrokedPath(); g.clip()
        linear([color(f.edge, 0.95), color(f.edge, 0.22), color(f.edge, 0.10)], from: box.maxY, to: box.minY)
    }
    return g.makeImage()!
}

func write(_ image: CGImage, _ path: String) { try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path)) }
func json(_ images: [[String: String]], _ folder: String) { try! JSONSerialization.data(withJSONObject: ["images": images, "info": ["author": "xcode", "version": 1]], options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: folder + "Contents.json")) }
let assets = "App/Assets.xcassets/"
var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] { for scale in [1, 2] {
    let name = "icon_\(size)@\(scale)x.png"
    write(draw(finishes[0], size * scale), assets + "AppIcon.appiconset/" + name)
    images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
} }
json(images, assets + "AppIcon.appiconset/")
for finish in finishes {
    let folder = assets + "Icon\(finish.name).imageset/"
    try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    write(draw(finish, 512), folder + "icon.png")
    json([["idiom": "universal", "filename": "icon.png"]], folder)
}
