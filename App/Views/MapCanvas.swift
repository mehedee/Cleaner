import AppKit
import CleanerCore
import SwiftUI

struct Tile {
    let path: [String], bytes: Int64, color: NSColor, opens: Bool
    /// What Cleaner can free inside: safe to remove, and worth a look first.
    var clean: Int64 = 0, review: Int64 = 0
    var mark: String { clean > 0 ? "✦" : review > 0 ? "◇" : "" }
    var rect = CGRect.zero // 0...1 in both directions
    var inner: [Tile] = []
    var name: String { AppModel.label(path.last ?? "") }
}

enum Treemap {
    /// Squarified layout: keeps blocks close to square so their sizes are easy to compare.
    static func layout(_ tiles: [Tile], aspect: CGFloat) -> [Tile] {
        let total = tiles.reduce(0.0) { $0 + Double($1.bytes) }
        guard total > 0 else { return [] }
        var free = CGRect(x: 0, y: 0, width: aspect, height: 1), out: [Tile] = [], i = 0
        let areas = tiles.map { CGFloat(Double($0.bytes) / total) * aspect }
        while i < tiles.count {
            let side = min(free.width, free.height)
            var sum = areas[i], low = areas[i], high = areas[i], end = i + 1
            func worst(_ s: CGFloat, _ l: CGFloat, _ h: CGFloat) -> CGFloat { max(side * side * h / (s * s), s * s / (side * side * l)) }
            while end < tiles.count {
                let s = sum + areas[end], l = min(low, areas[end]), h = max(high, areas[end])
                if worst(s, l, h) > worst(sum, low, high) { break }
                sum = s; low = l; high = h; end += 1
            }
            let depth = sum / side
            var offset: CGFloat = 0
            for j in i..<end {
                var tile = tiles[j]
                let length = areas[j] / depth
                tile.rect = free.width >= free.height ? CGRect(x: free.minX, y: free.minY + offset, width: depth, height: length)
                    : CGRect(x: free.minX + offset, y: free.minY, width: length, height: depth)
                tile.rect = CGRect(x: tile.rect.minX / aspect, y: tile.rect.minY, width: tile.rect.width / aspect, height: tile.rect.height)
                offset += length
                out.append(tile)
            }
            if free.width >= free.height { free.origin.x += depth; free.size.width -= depth } else { free.origin.y += depth; free.size.height -= depth }
            i = end
        }
        return out
    }
}

private extension CGRect {
    /// `insetBy` turns a rectangle that is too small into an infinite one. This leaves it tiny instead.
    func shrunk(_ by: CGFloat) -> CGRect { insetBy(dx: min(by, width / 3), dy: min(by, height / 3)) }
}

/// One folder's worth of blocks. Built only when the canvas needs it.
struct MapLevel {
    let path: [String], version: Int, items: Int, busy: Int, look: Look.ID
    let build: (CGFloat) -> [Tile]
    func matches(_ other: MapLevel) -> Bool { path == other.path && version == other.version && items == other.items && busy == other.busy && look == other.look }

    static func tiles(_ model: AppModel, _ path: [String], aspect: CGFloat) -> [Tile] {
        guard let node = model.mapNode(path) else { return [] }
        // Neutral, so the only colour on the map is what can go.
        func color(_ index: Int) -> NSColor { NSColor(.shade(min(3, index + 1))) }
        let marks = model.mapCleanable(path), limit = path.last == AppModel.small ? 80 : AppModel.shownTiles
        var list = node.children.prefix(limit).enumerated().map { i, child in
            var tile = Tile(path: path + [child.name], bytes: child.bytes, color: color(i), opens: !child.children.isEmpty, clean: marks.safe[[child.name]] ?? 0, review: marks.review[[child.name]] ?? 0)
            tile.inner = child.children.prefix(14).filter { $0.bytes > child.bytes / 60 }.map { Tile(path: path + [child.name, $0.name], bytes: $0.bytes, color: tile.color, opens: !$0.children.isEmpty, clean: marks.safe[[child.name, $0.name]] ?? 0, review: marks.review[[child.name, $0.name]] ?? 0) }
            return tile
        }
        let rest = node.bytes - list.reduce(0) { $0 + $1.bytes }
        if rest > node.bytes / 500, path.last != AppModel.small { list.append(Tile(path: path + [AppModel.small], bytes: rest, color: color(3), opens: model.mapFile(path) != nil)) }
        return Treemap.layout(list.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }, aspect: aspect)
    }
}

/// Draws the map with Core Animation layers, so a zoom is moved by the GPU and a new one can start before the last has settled.
struct MapCanvas: NSViewRepresentable {
    enum Action { case hover([String]?), select([String]?), open([String]), up, trash([String]), clean([String]), menu([String], NSMenu) }
    let level: MapLevel, selection: [String]?
    let act: (Action) -> Void

    func makeNSView(context: Context) -> Canvas { Canvas() }
    func updateNSView(_ view: Canvas, context: Context) { view.act = act; view.show(level, selection) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Canvas, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }

    final class Canvas: NSView {
        var act: (Action) -> Void = { _ in }
        private var level: MapLevel?
        private(set) var tiles: [Tile] = []
        private var root = CALayer(), selection: [String]?, hovered: [String]?
        private let glow = CALayer(), ring = CALayer()
        private var drawn = CGSize.zero

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = 16; layer?.cornerCurve = .continuous; layer?.masksToBounds = true
            ring.borderWidth = 2.5; glow.zPosition = 10; ring.zPosition = 11
            for mark in [glow, ring] { mark.cornerCurve = .continuous; mark.isHidden = true; layer?.addSublayer(mark) }
            setAccessibilityRole(.group); setAccessibilityLabel("Disk map")
        }
        required init?(coder: NSCoder) { fatalError("Not used") }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var focusRingType: NSFocusRingType { get { .none } set {} }

        // MARK: Showing a folder

        func show(_ next: MapLevel, _ picked: [String]?) {
            let old = level
            level = next
            if old == nil || !next.matches(old!) {
                if let old, old.path != next.path, !bounds.isEmpty { zoom(from: old.path, to: next.path) } else { rebuild() }
            }
            selection = picked
            place(ring, on: picked)
        }

        override func layout() {
            super.layout()
            if bounds.size != drawn { rebuild(); place(ring, on: selection); place(glow, on: nil) }
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); rebuild() }
        override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); rebuild() }

        private func rebuild() {
            guard let level, bounds.width > 1, bounds.height > 1 else { return }
            drawn = bounds.size
            tiles = level.build(bounds.width / bounds.height)
            let new = draw()
            quietly { for old in (layer?.sublayers ?? []) where old !== glow && old !== ring { old.removeFromSuperlayer() }; layer?.insertSublayer(new, at: 0) }
            root = new
            place(glow, on: nil); hovered = nil
            refreshAccessibility()
        }

        private func zoom(from old: [String], to new: [String]) {
            let deeper = new.count > old.count && new.starts(with: old), higher = old.count > new.count && old.starts(with: new)
            // The block on the larger map that the smaller map grows out of.
            let before = deeper ? rect(leadingTo: new) : nil, leaving = root
            let start = leaving.presentation()?.transform ?? leaving.transform, shown = leaving.presentation()?.opacity ?? 1
            for stale in (layer?.sublayers ?? []) where stale !== leaving && stale !== glow && stale !== ring { stale.removeFromSuperlayer() }
            drawn = bounds.size
            tiles = level!.build(bounds.width / bounds.height)
            let arriving = draw()
            root = arriving
            quietly { layer?.insertSublayer(arriving, above: leaving) }
            hovered = nil; place(glow, on: nil)
            refreshAccessibility()
            let block = deeper ? before : higher ? rect(leadingTo: old) : nil
            guard !Motion.reduced else { leaving.removeFromSuperlayer(); return }
            FrameRate.boost(0.6)
            let size = bounds.size
            func into(_ r: CGRect) -> CATransform3D { CATransform3DScale(CATransform3DMakeTranslation(r.minX, r.minY, 0), r.width / size.width, r.height / size.height, 1) }
            func outOf(_ r: CGRect) -> CATransform3D {
                let x = size.width / r.width, y = size.height / r.height
                return CATransform3DScale(CATransform3DMakeTranslation(-r.minX * x, -r.minY * y, 0), x, y, 1)
            }
            CATransaction.begin()
            CATransaction.setCompletionBlock { leaving.removeFromSuperlayer() }
            if let block, block.width > 1, block.height > 1 {
                move(leaving, from: start, to: deeper ? outOf(block) : into(block))
                move(arriving, from: deeper ? into(block) : outOf(block), to: CATransform3DIdentity)
            }
            fade(leaving, from: shown, to: 0); fade(arriving, from: 0, to: 1)
            CATransaction.commit()
        }

        private static let rate = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        private func move(_ layer: CALayer, from: CATransform3D, to: CATransform3D) {
            let spring = CASpringAnimation(perceptualDuration: 0.3, bounce: 0)
            spring.keyPath = "transform"; spring.fromValue = from; spring.toValue = to
            spring.duration = spring.settlingDuration; spring.preferredFrameRateRange = Self.rate
            quietly { layer.transform = to }
            layer.add(spring, forKey: "zoom")
        }
        private func fade(_ layer: CALayer, from: Float, to: Float) {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from; fade.toValue = to; fade.duration = 0.2; fade.preferredFrameRateRange = Self.rate
            quietly { layer.opacity = to }
            layer.add(fade, forKey: "fade")
        }
        private func quietly(_ work: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); work(); CATransaction.commit() }

        // MARK: Drawing

        private func frame(_ tile: Tile) -> CGRect { CGRect(x: tile.rect.minX * bounds.width, y: tile.rect.minY * bounds.height, width: tile.rect.width * bounds.width, height: tile.rect.height * bounds.height).shrunk(2) }

        /// Where the second level goes: below the title.
        private func inside(_ frame: CGRect) -> CGRect? {
            let area = CGRect(x: frame.minX + 6, y: frame.minY + 48, width: frame.width - 12, height: frame.height - 54)
            return area.width > 90 && area.height > 44 ? area : nil
        }
        private func frame(_ inner: Tile, in area: CGRect) -> CGRect { CGRect(x: area.minX + inner.rect.minX * area.width, y: area.minY + inner.rect.minY * area.height, width: inner.rect.width * area.width, height: inner.rect.height * area.height).shrunk(1.5) }

        private func draw() -> CALayer {
            let holder = CALayer(), scale = window?.backingScaleFactor ?? 2
            let look = Look.now, plain = NSColor(look.dark ? .white : look.ink), onGreen = NSColor(srgbRed: 0.031, green: 0.129, blue: 0.059, alpha: 1), green = NSColor(look.safeFill).cgColor
            func text(_ value: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ frame: CGRect, right: Bool = false) -> CATextLayer {
                let layer = CATextLayer()
                let style: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: color]
                // The layer's own truncation can drop the whole line, so long names are cut here.
                func fits(_ s: String) -> Bool { (s as NSString).size(withAttributes: style).width <= frame.width }
                var shown = value
                if !fits(value) {
                    var low = 0, high = value.count
                    while low < high { let mid = (low + high + 1) / 2; if fits(value.prefix(mid) + "…") { low = mid } else { high = mid - 1 } }
                    shown = low > 0 ? value.prefix(low) + "…" : ""
                }
                layer.string = NSAttributedString(string: shown, attributes: style)
                layer.contentsScale = scale; layer.frame = frame; layer.alignmentMode = right ? .right : .left
                return layer
            }
            CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
            holder.anchorPoint = .zero; holder.frame = bounds
            /// Fills the share that is safe to clean from the bottom up, but never behind the title. Returns the title's colour.
            func fill(_ block: CALayer, _ tile: Tile, title: CGFloat) -> NSColor {
                let share = CGFloat(tile.clean) / CGFloat(max(1, tile.bytes)), size = block.bounds.size
                if share > 0.9 { block.backgroundColor = green; return onGreen }
                if share > 0 {
                    let part = CALayer(), height = min(max(3, size.height * share), max(3, size.height - title))
                    part.backgroundColor = green; part.frame = CGRect(x: 0, y: size.height - height, width: size.width, height: height)
                    block.addSublayer(part)
                }
                return plain
            }
            for i in tiles.indices {
                let tile = tiles[i], f = frame(tile)
                guard f.width > 0.5, f.height > 0.5 else { continue }
                let block = CALayer()
                block.frame = f
                block.backgroundColor = tile.color.cgColor; block.masksToBounds = true
                block.cornerRadius = min(12, f.width / 4, f.height / 4); block.cornerCurve = .continuous
                block.borderWidth = 0.75; block.borderColor = NSColor(look.line).cgColor
                let free = tile.clean > 0 ? tile.clean : tile.review, split = !tile.inner.isEmpty && inside(f) != nil
                // With a second level on show, its own blocks carry the green.
                let ink = split && tile.clean * 10 <= tile.bytes * 9 ? plain : fill(block, tile, title: f.height > 46 ? 44 : 26), tone = ink
                holder.addSublayer(block)
                if f.width > 44, f.height > 28 {
                    block.addSublayer(text(tile.name, f.width > 80 ? 13.5 : 11.5, .semibold, ink, CGRect(x: 10, y: 6, width: f.width - 18, height: 18)))
                    if f.height > 46 {
                        let size = Format.bytes(tile.bytes), mark = free > 0 && f.width > 150
                        block.addSublayer(text(size, 12.5, .regular, ink.withAlphaComponent(0.9), CGRect(x: 10, y: 24, width: f.width - 18, height: 17)))
                        if mark { block.addSublayer(text("\(tile.mark) \(Format.bytes(free))", 12.5, .semibold, tone, CGRect(x: 76, y: 24, width: f.width - 84, height: 17), right: true)) }
                        else if free > 0, f.width > 84 { block.addSublayer(text(tile.mark, 12.5, .semibold, tone, CGRect(x: f.width - 22, y: 24, width: 14, height: 17))) }
                    } else if free > 0, f.width > 90 { block.addSublayer(text(tile.mark, 12, .semibold, tone, CGRect(x: f.width - 20, y: 7, width: 14, height: 16))) }
                } else if free > 0, f.width > 16, f.height > 16 { block.addSublayer(text(tile.mark, 11, .semibold, tone, CGRect(x: f.width / 2 - 6, y: f.height / 2 - 8, width: 13, height: 15))) }

                guard let area = inside(f), !tile.inner.isEmpty else { tiles[i].inner = []; continue }
                // Leaves room for what the second level does not show.
                let shown = tile.inner.reduce(0) { $0 + $1.bytes }
                var list = tile.inner
                if tile.bytes > shown { list.append(Tile(path: [], bytes: tile.bytes - shown, color: tile.color, opens: false)) }
                list = Treemap.layout(list.sorted { $0.bytes > $1.bytes }, aspect: area.width / area.height).filter { !$0.path.isEmpty }
                tiles[i].inner = list
                for child in list {
                    let g = frame(child, in: area)
                    guard g.width > 3, g.height > 3 else { continue }
                    let cell = CALayer()
                    cell.frame = g.offsetBy(dx: -f.minX, dy: -f.minY)
                    cell.backgroundColor = (look.dark ? NSColor.black.withAlphaComponent(0.2) : NSColor.white.withAlphaComponent(0.34)).cgColor; cell.masksToBounds = true
                    let ink = tile.clean * 10 > tile.bytes * 9 ? onGreen : fill(cell, child, title: g.height > 36 ? 33 : 20)
                    cell.cornerRadius = min(6, g.width / 4, g.height / 4); cell.cornerCurve = .continuous
                    block.addSublayer(cell)
                    if g.width > 54, g.height > 20 {
                        cell.addSublayer(text((child.mark.isEmpty ? "" : child.mark + " ") + child.name, 11, .medium, ink, CGRect(x: 6, y: 3, width: g.width - 10, height: 14)))
                        if g.height > 36 { cell.addSublayer(text(Format.bytes(child.bytes), 10.5, .regular, ink.withAlphaComponent(0.88), CGRect(x: 6, y: 17, width: g.width - 10, height: 14))) }
                    } else if !child.mark.isEmpty, g.width > 13, g.height > 13 { cell.addSublayer(text(child.mark, 9.5, .medium, ink, CGRect(x: g.width / 2 - 5, y: g.height / 2 - 6, width: 11, height: 12))) }
                }
            }
            return holder
        }

        // MARK: Finding blocks

        private func rect(of path: [String]) -> CGRect? {
            for tile in tiles {
                let f = frame(tile)
                if tile.path == path { return f }
                if let area = inside(f), let child = tile.inner.first(where: { $0.path == path }) { return frame(child, in: area) }
            }
            return nil
        }
        private func rect(leadingTo path: [String]) -> CGRect? { rect(of: path) ?? tiles.first { path.starts(with: $0.path) }.map(frame) }

        private func tile(at point: CGPoint) -> Tile? {
            guard let tile = tiles.first(where: { frame($0).insetBy(dx: -2, dy: -2).contains(point) }) else { return nil }
            if let area = inside(frame(tile)), let child = tile.inner.first(where: { let g = frame($0, in: area); return g.width > 16 && g.height > 14 && g.contains(point) }) { return child }
            return tile
        }
        private func tile(_ path: [String]?) -> Tile? {
            guard let path else { return nil }
            return tiles.first { $0.path == path } ?? tiles.lazy.flatMap(\.inner).first { $0.path == path }
        }

        private func place(_ mark: CALayer, on path: [String]?) {
            let f = path.flatMap(rect(of:)), dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            quietly {
                mark.isHidden = f == nil
                guard let f else { return }
                mark.frame = f
                mark.cornerRadius = min(path?.count == (level?.path.count ?? 0) + 1 ? 12 : 6, f.width / 4, f.height / 4)
                if mark === glow { glow.backgroundColor = NSColor.white.withAlphaComponent(dark ? 0.13 : 0.22).cgColor }
                else { ring.borderColor = NSColor(Look.now.ink).cgColor }
            }
        }

        // MARK: Pointer and keyboard

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with event: NSEvent) { point(at: tile(at: convert(event.locationInWindow, from: nil))?.path) }
        override func mouseExited(with event: NSEvent) { point(at: nil) }
        private func point(at path: [String]?) {
            guard path != hovered else { return }
            hovered = path; place(glow, on: path); act(.hover(path))
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            let hit = tile(at: convert(event.locationInWindow, from: nil))
            if event.clickCount == 2 { open(hit) } else if event.clickCount == 1 { act(.select(hit?.path)) }
        }
        private func open(_ hit: Tile?) {
            guard let hit else { return }
            if hit.opens { act(.open(hit.path)) } else if hit.path.count > (level?.path.count ?? 0) + 1 { act(.open(Array(hit.path.dropLast()))) }
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            guard let hit = tile(at: convert(event.locationInWindow, from: nil)) else { return nil }
            act(.select(hit.path))
            let menu = NSMenu()
            act(.menu(hit.path, menu))
            return menu.items.isEmpty ? nil : menu
        }

        override func keyDown(with event: NSEvent) {
            let command = event.modifierFlags.contains(.command)
            switch event.specialKey {
            case .leftArrow: step(-1, 0)
            case .rightArrow: step(1, 0)
            case .downArrow: command ? open(tile(selection)) : step(0, 1)
            case .upArrow: command ? act(.up) : step(0, -1)
            case .carriageReturn, .enter: open(tile(selection))
            case .delete where command: if let selection { act(.trash(selection)) }
            default:
                if event.keyCode == 53, selection != nil { act(.select(nil)) } else { super.keyDown(with: event) }
            }
        }

        /// Moves the selection to the nearest block in a direction.
        private func step(_ dx: CGFloat, _ dy: CGFloat) {
            guard let from = selection.flatMap({ path in tiles.first { path.starts(with: $0.path) } }) else { act(.select(tiles.first?.path)); return }
            let a = frame(from)
            let next = tiles.filter { $0.path != from.path }.compactMap { tile -> (Tile, CGFloat)? in
                let b = frame(tile), gap = dx != 0 ? (dx > 0 ? b.minX - a.maxX : a.minX - b.maxX) : (dy > 0 ? b.minY - a.maxY : a.minY - b.maxY)
                guard gap > -3 else { return nil }
                let side = dx != 0 ? max(0, b.minY - a.midY, a.midY - b.maxY) : max(0, b.minX - a.midX, a.midX - b.maxX)
                return (tile, gap + side * 2)
            }.min { $0.1 < $1.1 }
            if let next { act(.select(next.0.path)) }
        }

        // MARK: VoiceOver

        private nonisolated final class Block: NSAccessibilityElement {
            nonisolated(unsafe) var press: @MainActor () -> Void = {}
            override func accessibilityPerformPress() -> Bool { let press = press; MainActor.assumeIsolated { press() }; return true }
        }
        private func refreshAccessibility() {
            setAccessibilityChildren(tiles.map { tile in
                let block = Block()
                block.setAccessibilityRole(.button); block.setAccessibilityParent(self)
                block.setAccessibilityLabel("\(tile.name), \(Format.bytes(tile.bytes))" + (tile.clean > 0 ? ", \(Format.bytes(tile.clean)) safe to clean" : "") + (tile.review > 0 ? ", \(Format.bytes(tile.review)) to review" : ""))
                let f = frame(tile)
                block.setAccessibilityFrameInParentSpace(CGRect(x: f.minX, y: bounds.height - f.maxY, width: f.width, height: f.height))
                block.press = { [weak self] in self?.act(.select(tile.path)) }
                return block
            })
        }
    }
}
