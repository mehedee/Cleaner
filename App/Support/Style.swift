import AppKit
import CleanerCore
import SwiftUI

enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var move: Animation? { reduced ? nil : .spring(duration: 0.42, bounce: 0.08) }
    static var sheet: Animation? { reduced ? nil : .spring(duration: 0.46, bounce: 0.16) }
    static var number: Animation? { reduced ? nil : .spring(duration: 0.85, bounce: 0) }
    static var zoom: Animation? { reduced ? nil : .spring(duration: 0.55, bounce: 0.04) }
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
    static let mint1 = Color(red: 0.06, green: 0.76, blue: 0.61)
    static let sky = Color(red: 0.16, green: 0.63, blue: 0.99)
    static let indigo1 = Color(red: 0.41, green: 0.38, blue: 0.99)
    static let amber = Color(red: 1.00, green: 0.66, blue: 0.11)
    static let coral = Color(red: 1.00, green: 0.35, blue: 0.43)
    static let slate = Color(red: 0.50, green: 0.56, blue: 0.64)
    static let action = Color(red: 0.12, green: 0.40, blue: 0.94)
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
        case .simulators: .coral; case .nodeModules: .mint1; case .trash: .slate; case .docker: .sky
        }
    }
    var symbol: String {
        switch self {
        case .appCaches: "macwindow"; case .xcode: "hammer.fill"; case .packages: "shippingbox.fill"; case .logs: "doc.text.fill"
        case .editors: "curlybraces"; case .simulators: "iphone"; case .nodeModules: "folder.fill"; case .trash: "trash.fill"; case .docker: "lock.fill"
        }
    }
}

/// Lit from above, like the glass storage bar.
struct Lit: ViewModifier {
    let color: Color
    let radius: CGFloat
    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(color)
                .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.2), .clear, .black.opacity(0.12)], startPoint: .top, endPoint: .bottom)) }
                .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.white.opacity(0.26), lineWidth: 0.75) }
        }
    }
}

struct IconTile: View {
    let symbol: String, color: Color
    var size: CGFloat = 34
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).modifier(Lit(color: color, radius: size * 0.28)).accessibilityHidden(true)
    }
}

/// Quiet translucent card for content. Real glass is kept for controls that float above it.
struct Card: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    var radius: CGFloat = 14
    var raised = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), dark = scheme == .dark
        content
            .background(solid ? AnyShapeStyle(.background) : AnyShapeStyle(dark ? Color.black.opacity(raised ? 0.42 : 0.3) : .white.opacity(raised ? 0.82 : 0.58)), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(dark ? 0.12 : 0.65), lineWidth: 0.75) }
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
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 15 : 13, weight: .semibold)).lineLimit(1).fixedSize()
            .foregroundStyle(primary ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, large ? 22 : 16).frame(height: large ? 44 : 34)
            .background {
                if primary { Capsule().fill(Color.action).overlay { Capsule().fill(.white.opacity(hover ? 0.12 : 0)) }
                    .overlay { Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.75) } }
                else { Capsule().fill(.primary.opacity(hover ? 0.17 : 0.1)) }
            }
            .opacity(enabled ? 1 : 0.4).scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.move, value: configuration.isPressed).animation(.easeOut(duration: 0.15), value: hover)
            .contentShape(Capsule()).onHover { hover = $0 && enabled }
    }
}

/// Still colour behind the glass, drawn once by the GPU.
struct Backdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> BackdropView { BackdropView() }
    func updateNSView(_ view: BackdropView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BackdropView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }

    final class BackdropView: NSVisualEffectView {
        private let base = CALayer(), glows = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()], paint = NSView()
        override init(frame: NSRect) {
            super.init(frame: frame)
            material = .underWindowBackground; blendingMode = .behindWindow; state = .active
            paint.wantsLayer = true
            paint.autoresizingMask = [.width, .height]
            addSubview(paint)
            paint.layer?.addSublayer(base)
            for glow in glows { glow.type = .radial; paint.layer?.addSublayer(glow) }
        }
        required init?(coder: NSCoder) { fatalError("Not used") }
        override var isFlipped: Bool { true }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            paint.frame = bounds
            base.frame = bounds
            // Centre and reach of each glow, as a share of the window.
            let place: [(CGFloat, CGFloat, CGFloat)] = [(0.12, 1.05, 0.62), (-0.05, 0.38, 0.5), (0.78, -0.16, 0.55)]
            for (glow, p) in zip(glows, place) {
                glow.frame = bounds
                glow.startPoint = CGPoint(x: p.0, y: p.1)
                glow.endPoint = CGPoint(x: p.0 + p.2, y: p.1 + p.2)
            }
            CATransaction.commit()
            tint()
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); tint() }

        private func tint() {
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
            let hues = [color(0.07, 0.42, 0.96, dark ? 0.72 : 0.62), color(0, 0.7, 0.66, dark ? 0.5 : 0.45), color(1, 0.38, 0.34, dark ? 0.38 : 0.4)]
            CATransaction.begin(); CATransaction.setDisableActions(true)
            base.backgroundColor = (dark ? color(0.06, 0.11, 0.17, 0.86) : color(0.84, 0.91, 1, 0.8)).cgColor
            for (glow, hue) in zip(glows, hues) {
                // Eased stops, so the edge of each glow never shows as a ring.
                glow.colors = [1, 0.74, 0.41, 0.14, 0].map { hue.withAlphaComponent(hue.alphaComponent * $0).cgColor }
                glow.locations = [0, 0.25, 0.5, 0.77, 1]
            }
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
            Circle().fill(Color.action).scaleEffect(state == .off ? 0.3 : 1).opacity(state == .off ? 0 : 1)
            Image(systemName: state == .some ? "minus" : "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white).opacity(state == .off ? 0 : 1)
        }
        .frame(width: 20, height: 20).animation(Motion.move, value: state)
    }
}
