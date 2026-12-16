import AppKit
import CleanerCore
import SwiftUI

struct Tile: Identifiable {
    let id: String, bytes: Int64, node: DiskNode?, color: Color
    var rect = CGRect.zero // 0...1 in both directions
    var opens: Bool { !(node?.children.isEmpty ?? true) }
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

struct MapView: View {
    private struct Layer: Identifiable { let id = UUID(); let tiles: [Tile]; let path: [String]; var frame: CGRect; var opacity: Double }
    @Environment(AppModel.self) private var model
    @State private var layers: [Layer] = []
    @State private var path: [String] = []
    @State private var aspect: CGFloat = 1.4
    private let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(Array((["Macintosh HD"] + path).enumerated()), id: \.offset) { index, name in
                    if index > 0 { Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary) }
                    Button(name) { zoom(to: Array(path.prefix(index))) }.buttonStyle(.plain).lineLimit(1)
                        .font(.system(size: 15, weight: index == path.count ? .bold : .regular)).padding(.horizontal, 6).frame(height: 30).contentShape(Rectangle())
                }
                Spacer()
                ByteText(node(path)?.bytes ?? 0).font(.system(size: 15, weight: .semibold)).animation(Motion.number, value: path)
            }
            .padding(.horizontal, 20).frame(height: 68)
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    ForEach(layers) { layer in
                        TileLayer(tiles: layer.tiles, size: geo.size) { tile in if tile.opens { zoom(to: layer.path + [tile.id]) } } reveal: { reveal(layer.path + [$0.id]) }
                            .scaleEffect(x: layer.frame.width, y: layer.frame.height, anchor: .topLeading)
                            .offset(x: layer.frame.minX * geo.size.width, y: layer.frame.minY * geo.size.height)
                            .opacity(layer.opacity)
                    }
                    if model.tree == nil { Text(model.scanning ? "Measuring your disk…" : "Run a scan to see the map.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onAppear { aspect = geo.size.width / max(1, geo.size.height); path = model.mapPath; reset() }
                .onChange(of: geo.size) { _, size in aspect = size.width / max(1, size.height); reset() }
            }
            .padding(.horizontal, 22)
            Text("Click a block to zoom in. Use the path above to go back.").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).frame(height: 46)
        }
        .onChange(of: model.treeVersion) { path = []; reset() }
        .onChange(of: model.mapPath) { _, new in if !new.isEmpty || model.tab != .map { path = new; reset() } }
        .background { Button("Up") { if !path.isEmpty { zoom(to: path.dropLast()) } }.keyboardShortcut(.upArrow, modifiers: .command).opacity(0).accessibilityHidden(true) }
    }

    private func node(_ path: [String]) -> DiskNode? { path.reduce(model.tree) { $0?.child($1) } }

    private func tiles(_ path: [String]) -> [Tile] {
        guard let node = node(path) else { return [] }
        let hues: [Color] = [.indigo1, .sky, .amber, .coral, .mint1, .slate]
        func color(_ name: String, _ index: Int) -> Color {
            if path.isEmpty { return ["Home": .coral, "Applications": .sky][name] ?? .slate }
            if path == ["Home"] { return name == "Library" ? .amber : name.hasPrefix(".") ? .slate : AppModel.projectFolders.contains(name) ? .indigo1 : name == "Applications" ? .sky : .coral }
            return hues[index % hues.count]
        }
        var list = node.children.prefix(36).enumerated().map { Tile(id: $1.name, bytes: $1.bytes, node: $1, color: color($1.name, $0)) }
        let rest = node.bytes - list.reduce(0) { $0 + $1.bytes }
        if rest > node.bytes / 500 { list.append(Tile(id: "Smaller items", bytes: rest, node: nil, color: .slate)) }
        return Treemap.layout(list.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }, aspect: aspect)
    }

    private func reset() { layers = [Layer(tiles: tiles(path), path: path, frame: unit, opacity: 1)] }

    private func zoom(to target: [String]) {
        guard target != path, let current = layers.last, node(target) != nil else { return }
        let deeper = target.count > path.count, next = tiles(target)
        let via = deeper ? current.tiles.first { $0.id == target.last } : next.first { $0.id == path[target.count] }
        path = target
        guard !Motion.reduced, let r = via?.rect, r.width > 0, r.height > 0 else { reset(); return }
        let outside = CGRect(x: -r.minX / r.width, y: -r.minY / r.height, width: 1 / r.width, height: 1 / r.height)
        let new = Layer(tiles: next, path: target, frame: deeper ? r : outside, opacity: 0)
        layers = [current, new]
        FrameRate.boost()
        DispatchQueue.main.async {
            withAnimation(Motion.zoom) {
                for i in layers.indices {
                    let incoming = layers[i].id == new.id
                    layers[i].frame = incoming ? unit : (deeper ? outside : r)
                    layers[i].opacity = incoming ? 1 : 0
                }
            } completion: { layers.removeAll { $0.id == current.id && layers.count > 1 } }
        }
    }

    private func reveal(_ path: [String]) {
        guard let first = path.first else { return }
        let rest = path.dropFirst()
        let full: String
        switch first {
        case "Home": full = ([model.home] + rest).joined(separator: "/")
        case "Applications": full = (["/Applications"] + rest).joined(separator: "/")
        default: full = rest.joined(separator: "/")
        }
        if full.hasPrefix("/") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: full)]) }
    }
}

private struct TileLayer: View {
    let tiles: [Tile], size: CGSize
    let open: (Tile) -> Void
    let reveal: (Tile) -> Void
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(tiles) { tile in
                TileView(tile: tile, size: CGSize(width: tile.rect.width * size.width, height: tile.rect.height * size.height), open: { open(tile) })
                    .offset(x: tile.rect.minX * size.width, y: tile.rect.minY * size.height)
                    .contextMenu { if tile.node != nil { Button("Show in Finder") { reveal(tile) } } }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

private struct TileView: View {
    let tile: Tile, size: CGSize
    let open: () -> Void
    @State private var hover = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(12, size.width / 4, size.height / 4), style: .continuous), strong = scheme == .dark ? 0.6 : 0.52
        Button(action: open) {
            ZStack(alignment: .topLeading) {
                shape.fill(LinearGradient(colors: [tile.color.opacity(strong + (hover ? 0.16 : 0)), tile.color.opacity(strong - 0.18 + (hover ? 0.16 : 0))], startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
                if size.width > 70, size.height > 34 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tile.id).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        if size.height > 56 { Text(Format.bytes(tile.bytes)).font(.system(size: 13)).monospacedDigit().opacity(0.85) }
                    }
                    .padding(.horizontal, 11).padding(.vertical, 8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(2).frame(width: size.width, height: size.height)
        .help("\(tile.id), \(Format.bytes(tile.bytes))").accessibilityLabel("\(tile.id), \(Format.bytes(tile.bytes))")
        .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { hover = inside && tile.opens } }
    }
}
