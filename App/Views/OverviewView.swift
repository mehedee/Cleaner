import CleanerCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var hover: Segment?

    var body: some View {
        let values = model.segments
        VStack(spacing: 0) {
            Header(title: "Macintosh HD") {
                Button(model.scanning ? "Stop" : "Rescan") { model.toggleScan() }.buttonStyle(PillButton())
            }
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    ByteText(model.scanning ? model.scannedBytes : model.free).font(.system(size: 64, weight: .bold)).tracking(-2)
                    Text(model.scanning ? "scanned · \(model.scanLabel)" : "free of \(Format.bytes(model.total))").font(.system(size: 17)).foregroundStyle(.secondary).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                StorageBar(values: values, total: model.total, scanning: model.scanning, hover: $hover) { open($0) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(Segment.display) { segment in SegmentTile(segment: segment, bytes: values[segment] ?? 0, hover: $hover) { open(segment) } }
                }
            }
            .padding(.horizontal, 24)
            Spacer(minLength: 8)
            if !model.fullAccess { accessNote }
            hero
        }
    }

    private func open(_ segment: Segment) {
        guard !model.scanning else { return }
        if segment == .cleanable { model.show(.clean) } else {
            let home = model.tree?.child("Home")
            switch segment {
            case .apps: model.mapPath = ["Applications"]
            case .library: model.mapPath = home?.child("Library") != nil ? ["Home", "Library"] : ["Home"]
            case .system: model.mapPath = ["System and other"]
            default: model.mapPath = ["Home"]
            }
            model.show(.map)
        }
    }

    private var accessNote: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.secondary)
            Text("Documents, Downloads, Trash and app data are not scanned yet.").foregroundStyle(.secondary)
            Spacer()
            Button("Turn on access") { model.present(.access) }.buttonStyle(PillButton())
        }
        .font(.system(size: 13)).padding(.horizontal, 28).padding(.bottom, 12)
    }

    private var hero: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if model.scanning { Text("Looking for space") }
                    else if model.safeBytes > 0 { HStack(spacing: 6) { ByteText(model.safeBytes); Text("is safe to clean") } }
                    else { Text("All clear") }
                }
                .font(.system(size: 21, weight: .bold))
                Text(model.scanning ? "You can keep using the app while this runs." : model.safeBytes > 0 ? "Caches, build data and logs. Your files stay put." : "Nothing safe left to remove. You can still review the rest.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Choose Items") { model.show(.clean) }.buttonStyle(PillButton(large: true))
            Button("Auto Clean") { model.openAutoClean() }.buttonStyle(PillButton(primary: true, large: true)).disabled(!model.canAutoClean)
        }
        .padding(20).card(18).padding([.horizontal, .bottom], 24)
    }
}

struct StorageBar: View {
    let values: [Segment: Int64]
    let total: Int64
    let scanning: Bool
    @Binding var hover: Segment?
    let open: (Segment) -> Void

    var body: some View {
        GlassBar(parts: Segment.display.map { .init(id: $0.rawValue, color: $0.color, fraction: Double(values[$0] ?? 0) / Double(max(1, total))) },
                 highlighted: hover?.rawValue, scanning: scanning, onHover: { hover = $0.flatMap(Segment.init) }, onTap: { if let s = Segment(rawValue: $0) { open(s) } })
        .frame(height: 66)
        .accessibilityElement(children: .ignore).accessibilityLabel("Storage")
        .accessibilityValue(Segment.display.map { "\($0.title) \(Format.bytes(values[$0] ?? 0))" }.joined(separator: ", "))
    }
}

private struct SegmentTile: View {
    let segment: Segment, bytes: Int64
    @Binding var hover: Segment?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconTile(symbol: segment.symbol, color: segment.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(segment.title).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    ByteText(bytes).font(.system(size: 16, weight: .semibold))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 66).card(raised: hover == segment).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(.easeOut(duration: 0.18)) { if inside { hover = segment } else if hover == segment { hover = nil } } }
    }
}
