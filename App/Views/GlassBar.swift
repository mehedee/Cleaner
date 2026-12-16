import AppKit
import SwiftUI

/// The segmented storage bar, built from GPU layers. Core Animation resizes the segments,
/// so they glide at 120 Hz without redrawing anything on the main thread.
struct GlassBar: NSViewRepresentable {
    struct Part: Equatable { let id: Int; let color: Color; let fraction: Double }
    let parts: [Part]
    var radius: CGFloat = 19
    var inset: CGFloat = 6
    var highlighted: Int?
    var scanning = false
    var onHover: ((Int?) -> Void)?
    var onTap: ((Int) -> Void)?

    func makeNSView(context: Context) -> BarView { BarView() }
    func updateNSView(_ view: BarView, context: Context) { view.apply(self) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BarView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }

    final class BarView: NSView {
        private var model: GlassBar?
        private let track = CALayer(), sweepClip = CALayer(), sweep = CAGradientLayer()
        private var segments: [Int: CALayer] = [:]
        private var hover: Int?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(track)
            track.cornerCurve = .continuous
            track.borderWidth = 1
            sweepClip.masksToBounds = true
            sweepClip.cornerCurve = .continuous
            sweep.colors = [NSColor.clear.cgColor, NSColor.white.withAlphaComponent(0.32).cgColor, NSColor.clear.cgColor]
            sweep.startPoint = CGPoint(x: 0, y: 0.5); sweep.endPoint = CGPoint(x: 1, y: 0.5)
            sweepClip.addSublayer(sweep)
            sweepClip.opacity = 0
            layer?.addSublayer(sweepClip)
        }
        required init?(coder: NSCoder) { fatalError("Not used") }
        override var isFlipped: Bool { true }

        func apply(_ new: GlassBar) {
            let old = model
            model = new
            for part in new.parts {
                let color = (NSColor(part.color).usingColorSpace(.displayP3) ?? NSColor(part.color)).cgColor
                if let made = segments[part.id] {
                    if made.backgroundColor != color { CATransaction.begin(); CATransaction.setDisableActions(true); made.backgroundColor = color; CATransaction.commit() }
                    continue
                }
                let made = makeSegment(color, radius: max(4, new.radius - new.inset - 6))
                segments[part.id] = made
                layer?.insertSublayer(made, above: track)
            }
            let gone = Set(segments.keys).subtracting(new.parts.map(\.id))
            for id in gone { segments.removeValue(forKey: id)?.removeFromSuperlayer() }
            if old?.parts != new.parts || old?.highlighted != new.highlighted {
                place(animated: old != nil && !Motion.reduced, seconds: new.scanning ? 0.28 : 0.75)
            }
            if old?.scanning != new.scanning { updateSweep() }
        }

        private func makeSegment(_ color: CGColor, radius: CGFloat) -> CALayer {
            let base = CALayer(), shade = CAGradientLayer()
            base.backgroundColor = color
            base.cornerRadius = radius
            base.cornerCurve = .continuous
            base.masksToBounds = true
            base.borderWidth = 0.75
            base.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
            // Polished: a clear highlight that ends at the middle, then a soft shadow.
            shade.colors = [0.36, 0.12, 0.0].map { NSColor.white.withAlphaComponent($0).cgColor } + [0.0, 0.22].map { NSColor.black.withAlphaComponent($0).cgColor }
            shade.locations = [0, 0.48, 0.5, 0.52, 1]
            shade.frame = CGRect(x: 0, y: 0, width: 4000, height: 100)
            base.addSublayer(shade)
            return base
        }

        private func place(animated: Bool, seconds: Double) {
            guard let model, bounds.width > 0 else { return }
            let width = bounds.width - model.inset * 2, height = bounds.height - model.inset * 2
            CATransaction.begin()
            CATransaction.setDisableActions(!animated)
            CATransaction.setAnimationDuration(seconds)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1))
            var x = model.inset
            for part in model.parts {
                guard let segment = segments[part.id] else { continue }
                let w = max(0, width * part.fraction - 2)
                segment.frame = CGRect(x: x, y: model.inset, width: w, height: height)
                segment.sublayers?.first?.frame = CGRect(x: 0, y: 0, width: max(1, bounds.width), height: height)
                segment.opacity = w < 0.5 ? 0 : (model.highlighted == nil || model.highlighted == part.id ? 1 : 0.3)
                if w >= 0.5 { x += w + 2 }
            }
            CATransaction.commit()
        }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            track.frame = bounds; sweepClip.frame = bounds
            track.cornerRadius = model?.radius ?? 0; sweepClip.cornerRadius = model?.radius ?? 0
            sweep.frame = CGRect(x: -bounds.width * 0.34, y: 0, width: bounds.width * 0.34, height: bounds.height)
            CATransaction.commit()
            paintTrack()
            place(animated: false, seconds: 0)
            updateSweep()
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paintTrack() }

        private func paintTrack() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                track.backgroundColor = NSColor.labelColor.withAlphaComponent(0.09).cgColor
                track.borderColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
            }
        }

        private func updateSweep() {
            sweep.removeAnimation(forKey: "sweep")
            let on = model?.scanning == true && !Motion.reduced && bounds.width > 0
            sweepClip.opacity = on ? 1 : 0
            guard on else { return }
            let move = CABasicAnimation(keyPath: "transform.translation.x")
            move.fromValue = 0; move.toValue = bounds.width * 1.34
            move.duration = 1.3; move.repeatCount = .infinity
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            move.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            sweep.add(move, forKey: "sweep")
        }

        // MARK: Pointer

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
        }
        private func part(at event: NSEvent) -> Int? {
            let point = convert(event.locationInWindow, from: nil)
            return segments.first { $0.value.opacity > 0 && $0.value.frame.insetBy(dx: -1, dy: -4).contains(point) }?.key
        }
        override func mouseMoved(with event: NSEvent) { set(part(at: event)) }
        override func mouseExited(with event: NSEvent) { set(nil) }
        override func mouseUp(with event: NSEvent) { if let id = part(at: event) { model?.onTap?(id) } }
        private func set(_ id: Int?) { if id != hover { hover = id; model?.onHover?(id) } }
    }
}
