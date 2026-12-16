import AppKit
import CleanerCore
import SwiftUI

enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var move: Animation? { reduced ? nil : .spring(duration: 0.42, bounce: 0.08) }
    static var sheet: Animation? { reduced ? nil : .spring(duration: 0.46, bounce: 0.16) }
    static var number: Animation? { reduced ? nil : .spring(duration: 0.85, bounce: 0) }
}

/// Asks ProMotion displays to run at 120 Hz while something is moving, then lets them slow down to save power.
final class FrameRate: NSObject {
    static let shared = FrameRate()
    private var link: CADisplayLink?
    private var until: CFTimeInterval = 0
    var onFrame: ((CFTimeInterval) -> Void)?

    static func boost(_ seconds: Double = 1.1) { shared.run(seconds) }

    private func run(_ seconds: Double) {
        until = max(until, CACurrentMediaTime() + seconds)
        guard link == nil, let screen = NSApp?.mainWindow?.screen ?? NSScreen.main, screen.maximumFramesPerSecond > 60 else { return }
        let link = screen.displayLink(target: self, selector: #selector(tick))
        let top = Float(screen.maximumFramesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(80, top), maximum: top, preferred: top)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        onFrame?(link.timestamp)
        if CACurrentMediaTime() > until { link.invalidate(); self.link = nil }
    }
}

enum Format {
    static func bytes(_ value: Int64) -> String { bytes(Double(value)) }
    /// Memory is counted in units of 1024, as Activity Monitor does.
    static func memory(_ value: Int64) -> String {
        let gb = Double(value) / 1_073_741_824
        return gb >= 0.95 ? String(format: "%.1f GB", gb) : "\(Int((Double(value) / 1_048_576).rounded())) MB"
    }
    static func bytes(_ value: Double) -> String {
        switch value {
        case ..<500: "0 GB"
        case ..<1_000_000: "\(Int((value / 1_000).rounded())) KB"
        case ..<999_500_000: "\(Int((value / 1_000_000).rounded())) MB"
        case ..<99_950_000_000: String(format: "%.1f GB", value / 1e9)
        case ..<1e12: "\(Int((value / 1e9).rounded())) GB"
        default: String(format: "%.2f TB", value / 1e12)
        }
    }
}

/// Counts smoothly between values, drawing a new number on every display frame.
struct ByteText: View, Animatable {
    var value: Double
    init(_ value: Int64) { self.value = Double(value) }
    var animatableData: Double { get { value } set { value = newValue } }
    var body: some View { Text(Format.bytes(max(0, value))).monospacedDigit() }
}

extension Color {
    static var mint1: Color { Look.now.emerald }
    static var sky: Color { Look.now.sapphire }
    static var indigo1: Color { Look.now.violet }
    static var amber: Color { Look.now.champagne }
    static var coral: Color { Look.now.clay }
    static var slate: Color { Look.now.steel }
    static var action: Color { Look.now.accent[1] }
}

extension Segment {
    var color: Color {
        switch self { case .cleanable: .mint1; case .apps: .sky; case .projects: .indigo1; case .library: .amber; case .personal: .coral; case .system: .slate }
    }
    var symbol: String {
        switch self {
        case .cleanable: "sparkles"; case .apps: "square.grid.2x2.fill"; case .projects: "chevron.left.forwardslash.chevron.right"
        case .library: "books.vertical.fill"; case .personal: "person.fill"; case .system: "desktopcomputer"
        }
    }
}

extension CategoryID {
    var color: Color {
        switch self {
        case .appCaches: .sky; case .xcode: .indigo1; case .packages: .amber; case .logs: .slate; case .editors: .indigo1
        case .simulators: .coral; case .nodeModules: .mint1; case .temporary: .amber; case .trash: .slate; case .docker: .sky
        }
    }
    var symbol: String {
        switch self {
        case .appCaches: "macwindow"; case .xcode: "hammer.fill"; case .packages: "shippingbox.fill"; case .logs: "doc.text.fill"
        case .editors: "curlybraces"; case .simulators: "iphone"; case .nodeModules: "folder.fill"; case .temporary: "clock.fill"; case .trash: "trash.fill"; case .docker: "lock.fill"
        }
    }
}

/// The small square behind a symbol, in the style picked in Settings.
struct IconTile: View {
    let symbol: String, color: Color
    var size: CGFloat = 34
    private struct Key: Hashable { let symbol: String, color: Color, size: CGFloat, style: Settings.IconStyle, dark: Bool }
    private static var made: [Key: NSImage] = [:]
    var body: some View { picture(Settings.shared.iconStyle) }

    /// Painted once, then reused wherever the same tile appears.
    func picture(_ style: Settings.IconStyle) -> some View {
        let key = Key(symbol: symbol, color: color, size: size, style: style, dark: Look.now.dark)
        let image = Self.made[key] ?? Plate.render(face(style).frame(width: size, height: size).environment(\.colorScheme, Look.now.dark ? .dark : .light))
        Self.made[key] = image
        return Image(nsImage: image).frame(width: size, height: size).accessibilityHidden(true)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: size * 0.28, style: .continuous) }
    private var glyph: some View { Image(systemName: symbol).font(.system(size: size * 0.42, weight: .semibold)) }

    @ViewBuilder private func face(_ style: Settings.IconStyle) -> some View {
        switch style {
        case .gloss:
            // Piano black in every theme, lit from above.
            glyph.foregroundStyle(LinearGradient(colors: Look.now.dark ? [color.mix(.white, 0.35), color.mix(.white, 0.08)] : [color.mix(.white, 0.62), color.mix(.white, 0.4)], startPoint: .top, endPoint: .bottom)).frame(width: size, height: size)
                .background {
                    shape.fill(LinearGradient(stops: [.init(color: Color(0x4A4D54), location: 0), .init(color: Color(0x24262A), location: 0.48), .init(color: Color(0x101113), location: 0.5), .init(color: Color(0x1A1B1E), location: 1)], startPoint: .top, endPoint: .bottom))
                        .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75) }
                }
        case .colour:
            glyph.foregroundStyle(.white).frame(width: size, height: size).background {
                shape.fill(LinearGradient(colors: [color.mix(.white, 0.14), color.mix(.black, 0.2)], startPoint: .top, endPoint: .bottom))
                    .overlay { shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.75) }
            }
        case .line:
            Image(systemName: symbol).font(.system(size: size * 0.5, weight: .regular)).foregroundStyle(.primary.opacity(0.85)).frame(width: size, height: size)
        }
    }
}

extension Color {
    private struct Mix: Hashable { let a: Color, b: Color, share: Double }
    private static var mixes: [Mix: Color] = [:]
    /// `Color.mix` needs macOS 15. Remembered, because icons ask for the same few again and again.
    func mix(_ other: Color, _ share: Double) -> Color {
        let key = Mix(a: self, b: other, share: share)
        if let known = Self.mixes[key] { return known }
        let made = NSColor(self).usingColorSpace(.sRGB).flatMap { a in NSColor(other).usingColorSpace(.sRGB).flatMap { a.blended(withFraction: share, of: $0) } }.map { Color($0) } ?? self
        Self.mixes[key] = made
        return made
    }
}

/// Quiet card for content. Real glass is kept for controls that float above it.
struct Card: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    var radius: CGFloat = 14
    var raised = false
    func body(content: Content) -> some View {
        content.background {
            if solid { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.background).overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.separator) } }
            else { Plate.card(radius, raised: raised) }
        }
    }
}

struct Glass<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    let shape: S
    func body(content: Content) -> some View {
        if solid {
            content.background(.background, in: shape).overlay { shape.strokeBorder(.separator) }
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.75) }
                .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
        }
    }
}

extension View {
    func card(_ radius: CGFloat = 14, raised: Bool = false) -> some View { modifier(Card(radius: radius, raised: raised)) }
    func glass<S: InsettableShape>(_ shape: S) -> some View { modifier(Glass(shape: shape)) }
}

struct PillButton: ButtonStyle {
    var primary = false
    var large = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, primary: primary, large: large) }

    private struct Face: View {
        let configuration: Configuration, primary: Bool, large: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @State private var hover = false
        var body: some View {
            let look = Look.now
            configuration.label
                .font(.system(size: large ? 15 : 13, weight: .semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(primary ? look.onAccent : .primary)
                .padding(.horizontal, large ? 22 : 16).frame(height: large ? 44 : 34)
                .background {
                    if primary { Plate.button(large ? 44 : 34).overlay { Capsule().fill(.white.opacity(hover ? (look.dark ? 0.35 : 0.14) : 0)) } }
                    else { Capsule().fill(.primary.opacity(hover ? 0.17 : 0.09)).overlay { Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 0.75) } }
                }
                .overlay { if focused { Capsule().strokeBorder(Color.sky, lineWidth: 2.5).padding(-3) } }
                .opacity(enabled ? 1 : 0.4).scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(Motion.move, value: configuration.isPressed).animation(.easeOut(duration: 0.15), value: hover)
                .contentShape(Capsule()).onHover { hover = $0 && enabled }
        }
    }
}

/// The window's surface: one shade, light from above and, on glossy finishes, a reflection with a crisp edge. Drawn once by the GPU.
struct Backdrop: NSViewRepresentable {
    let look: Look
    func makeNSView(context: Context) -> BackdropView { BackdropView() }
    func updateNSView(_ view: BackdropView, context: Context) { view.paint(look) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BackdropView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }

    final class BackdropView: NSView {
        private let base = CAGradientLayer(), light = CAGradientLayer(), sheen = CAGradientLayer()
        private var shown: Look?
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            light.type = .radial
            light.startPoint = CGPoint(x: 0.3, y: -0.1); light.endPoint = CGPoint(x: 1.15, y: 0.8)
            sheen.startPoint = CGPoint(x: 0.62, y: 0); sheen.endPoint = CGPoint(x: 0.4, y: 1)
            for part in [base, light, sheen] { layer?.addSublayer(part) }
        }
        required init?(coder: NSCoder) { fatalError("Not used") }
        override var isFlipped: Bool { true }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for part in [base, light, sheen] { part.frame = bounds }
            CATransaction.commit()
        }
        func paint(_ look: Look) {
            guard look != shown else { return }
            let first = shown == nil
            shown = look
            func cg(_ color: Color) -> CGColor { NSColor(color).cgColor }
            CATransaction.begin(); CATransaction.setDisableActions(first || Motion.reduced); CATransaction.setAnimationDuration(0.35)
            base.colors = look.base.map(cg)
            let glow = NSColor(look.light)
            light.colors = [1, 0.74, 0.41, 0.14, 0].map { glow.withAlphaComponent(glow.alphaComponent * $0).cgColor }
            light.locations = [0, 0.25, 0.5, 0.77, 1]
            sheen.colors = [look.sheen, look.sheen * 0.35, 0, 0].map { NSColor.white.withAlphaComponent($0).cgColor }
            sheen.locations = [0, 0.4, 0.402, 1]
            CATransaction.commit()
        }
    }
}

struct CheckMark: View {
    enum State { case off, some, on }
    let state: State
    var body: some View {
        ZStack {
            Circle().strokeBorder(.primary.opacity(state == .off ? 0.4 : 0), lineWidth: 1.5)
            Circle().fill(Look.now.accent[0]).scaleEffect(state == .off ? 0.3 : 1).opacity(state == .off ? 0 : 1)
            Image(systemName: state == .some ? "minus" : "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Look.now.onAccent).opacity(state == .off ? 0 : 1)
        }
        .frame(width: 20, height: 20).animation(Motion.move, value: state)
    }
}
