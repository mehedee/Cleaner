import AppKit
import SwiftUI

/// Glossy surfaces, painted once and then stretched by the GPU. Painting these gradients again for every frame
/// of a movement took more than half of the main thread's time.
enum Plate {
    private struct Key: Hashable { let look: Look.ID, name: String, radius: CGFloat, height: CGFloat }
    private static var made: [Key: NSImage] = [:]

    static func card(_ radius: CGFloat, raised: Bool) -> some View {
        surface(raised ? "raised" : "card", radius, 62) { look, shape in shape.fill(raised ? look.cardRaised : look.card).overlay { shape.strokeBorder(look.rim, lineWidth: 0.75) } }
    }
    static func rim(_ radius: CGFloat) -> some View { surface("rim", radius, max(62, radius * 3)) { look, shape in shape.strokeBorder(look.rim, lineWidth: 0.75) } }
    static func tab() -> some View {
        surface("tab", 10, 36) { look, shape in
            let ink = look.dark ? Color.white : .black
            return shape.fill(LinearGradient(colors: [ink.opacity(0.19), ink.opacity(0.09)], startPoint: .top, endPoint: .bottom)).overlay { shape.strokeBorder(look.rim, lineWidth: 0.75) }
        }
    }
    static func button(_ height: CGFloat) -> some View {
        surface("button", height / 2, height, style: .circular) { look, shape in shape.fill(look.accentFill).overlay { shape.strokeBorder(.white.opacity(look.dark ? 0.7 : 0.22), lineWidth: 0.75) } }
    }

    private static func surface<V: View>(_ name: String, _ radius: CGFloat, _ height: CGFloat, style: RoundedCornerStyle = .continuous, @ViewBuilder _ draw: (Look, RoundedRectangle) -> V) -> some View {
        let look = Look.now, key = Key(look: look.id, name: name, radius: radius, height: height)
        // Continuous corners reach further along the edge than their radius.
        let side = style == .circular ? radius : min(radius * 1.6, height / 2 - 1), end = min(side, height / 2 - 1)
        let image = made[key] ?? render(draw(look, RoundedRectangle(cornerRadius: radius, style: style)).frame(width: side * 2 + 4, height: height))
        made[key] = image
        return Image(nsImage: image).resizable(capInsets: EdgeInsets(top: end, leading: side, bottom: end, trailing: side), resizingMode: .stretch).allowsHitTesting(false).accessibilityHidden(true)
    }

    static func render<V: View>(_ view: V) -> NSImage {
        let painter = ImageRenderer(content: view)
        painter.scale = 2
        return painter.nsImage ?? NSImage()
    }
}
