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
    static var good: Color { Look.now.safe }
    static var ask: Color { Look.now.review }
    static var alert: Color { Look.now.alert }
    /// A neutral shade, 0 the strongest.
    static func shade(_ i: Int) -> Color { Look.now.tiles[i % 4] }
}

extension Safety {
    var fill: Color { switch self { case .safe: Look.now.safeFill; case .review: Look.now.reviewFill; case .locked: .shade(2) } }
    var ink: Color { switch self { case .safe: .good; case .review: .ask; case .locked: Look.now.dim } }
    var word: String { switch self { case .safe: "Safe"; case .review: "Review"; case .locked: "Never touched" } }
}

extension Segment {
    var color: Color {
        switch self { case .safe: Safety.safe.fill; case .review: Safety.review.fill; case .apps: Look.now.hues.blue; case .projects: Look.now.hues.violet; case .library: Look.now.hues.cyan; case .personal: Look.now.hues.pink; case .system: Look.now.hues.slate }
    }
}

extension CategoryID {
    /// One symbol for one meaning, here and in the sidebar.
    var symbol: String {
        switch self {
        case .appCaches: "macwindow"; case .hidden: "square.3.layers.3d"; case .compiler: "gearshape.2"; case .xcode: "hammer"; case .packages: "shippingbox"; case .offline: "globe"; case .logs: "doc.text"
        case .editors: "curlybraces"; case .oldSettings: "slider.horizontal.3"; case .simulators: "iphone"; case .nodeModules: "folder"; case .temporary: "clock"; case .trash: "trash"; case .docker: "lock"
        }
    }
    /// Its colour wherever its symbol or size is drawn. Green and orange stay with Safe and Review.
    var color: Color {
        let hues = Look.now.hues
        return switch self {
        case .appCaches, .xcode, .simulators: hues.blue
        case .editors, .oldSettings, .compiler: hues.violet
        case .offline, .docker: hues.cyan
        case .hidden: hues.pink
        case .packages, .nodeModules: hues.yellow
        case .logs, .temporary, .trash: hues.slate
        }
    }
    /// The part of Reclaim it is listed under.
    var part: Reclaim {
        switch self {
        case .appCaches: .apps
        case .hidden, .offline, .logs: .hidden
        case .trash: .all
        default: .developer
        }
    }
}

/// The small square behind a symbol. With a colour, the symbol sits on a soft tint of it.
struct IconTile: View {
    let symbol: String
    var color: Color?
    @Environment(\.colorSchemeContrast) private var contrast
    var size: CGFloat = 34
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous), strong = contrast == .increased
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(strong ? Look.now.ink : color ?? Look.now.ink).frame(width: size, height: size)
            .background(color?.opacity(Look.now.dark ? 0.18 : 0.12) ?? Look.now.raised, in: shape).overlay { shape.strokeBorder(strong ? color ?? Look.now.ink : Look.now.line, lineWidth: strong ? 1.5 : 0.75) }.accessibilityHidden(true)
    }
}

/// A size next to the largest one in the same list.
struct SizeBar: View {
    let bytes: Int64, top: Int64, color: Color
    var body: some View {
        GeometryReader { space in
            Capsule().fill(.primary.opacity(0.08)).overlay(alignment: .leading) { Capsule().fill(color).frame(width: max(4, space.size.width * CGFloat(bytes) / CGFloat(max(1, top)))) }
        }
        .frame(height: 4).accessibilityHidden(true)
    }
}

/// A hairline between rows.
struct Rule: View { var body: some View { Rectangle().fill(Look.now.line).frame(height: 1) } }

/// Quiet card for content. Real glass is kept for controls that float above it.
struct Card: ViewModifier {
    var radius: CGFloat = 14
    var raised = false
    func body(content: Content) -> some View { content.background { Plate.card(radius, raised: raised) } }
}

/// Floats above the page. The tint under the glass keeps its text readable over anything that scrolls by.
struct Glass<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    let shape: S
    func body(content: Content) -> some View {
        let look = Look.now
        if solid {
            content.background(look.sheet, in: shape).background(look.solid, in: shape).overlay { shape.strokeBorder(look.line) }
        } else if #available(macOS 26, *) {
            content.background(look.sheet, in: shape).glassEffect(.regular, in: shape)
        } else {
            content.background(look.sheet, in: shape).background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.75) }
                .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
        }
    }
}

extension View {
    func card(_ radius: CGFloat = 14, raised: Bool = false) -> some View { modifier(Card(radius: radius, raised: raised)) }
    /// Makes `.primary` the theme's own text colour.
    func themed() -> some View { foregroundStyle(Look.now.ink) }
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
                .overlay { if focused { Capsule().strokeBorder(look.focus, lineWidth: 2.5).padding(-3) } }
                .opacity(enabled ? 1 : 0.4).scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(Motion.move, value: configuration.isPressed).animation(.easeOut(duration: 0.15), value: hover)
                .contentShape(Capsule()).onHover { hover = $0 && enabled }
        }
    }
}

/// The window's surface: the desktop, blurred by macOS, under the theme's tint. The page gets a second, denser layer.
struct Backdrop: NSViewRepresentable {
    @Environment(\.accessibilityReduceTransparency) private var solid
    let look: Look
    /// Where the page starts, to the right of the sidebar.
    static let edge: CGFloat = 206
    func makeNSView(context: Context) -> BackdropView { BackdropView() }
    func updateNSView(_ view: BackdropView, context: Context) { view.paint(look, solid: solid) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BackdropView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }

    final class BackdropView: NSView {
        private let blur = NSVisualEffectView(), tint = NSView()
        private let glass = CAGradientLayer(), page = CALayer()
        private var shown: (Look, Bool)?
        override init(frame: NSRect) {
            super.init(frame: frame)
            blur.material = .fullScreenUI; blur.blendingMode = .behindWindow; blur.state = .active
            tint.wantsLayer = true
            for part in [glass, page] { tint.layer?.addSublayer(part) }
            for view in [blur, tint] { view.autoresizingMask = [.width, .height]; view.frame = bounds; addSubview(view) }
        }
        required init?(coder: NSCoder) { fatalError("Not used") }
        override var isFlipped: Bool { true }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            glass.frame = bounds
            page.frame = CGRect(x: Backdrop.edge, y: 0, width: max(0, bounds.width - Backdrop.edge), height: bounds.height)
            CATransaction.commit()
        }
        func paint(_ look: Look, solid: Bool) {
            guard shown == nil || shown! != (look, solid) else { return }
            let first = shown == nil
            shown = (look, solid)
            func cg(_ color: Color) -> CGColor { NSColor(color).cgColor }
            CATransaction.begin(); CATransaction.setDisableActions(first || Motion.reduced); CATransaction.setAnimationDuration(0.35)
            blur.isHidden = solid
            // AppKit's layers count up from the bottom.
            glass.colors = solid ? [cg(look.solid), cg(look.solid)] : look.glass.reversed().map(cg)
            page.backgroundColor = solid ? nil : cg(look.page)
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
