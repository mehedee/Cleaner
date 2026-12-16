import CleanerCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var hover: Segment?

    var body: some View {
        let values = model.segments
        VStack(spacing: 0) {
            Header(title: "Macintosh HD") {
                TimelineView(.everyMinute) { _ in Text(status).font(.system(size: 12)).foregroundStyle(.secondary) }.padding(.trailing, 6)
                Button(model.scanning ? "Stop" : model.hasScanned ? "Rescan" : "Scan") { model.toggleScan() }.buttonStyle(PillButton()).help("⌘R")
            }
            Spacer(minLength: 4)
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    ByteText(model.scanning ? model.scannedBytes : model.free).font(.system(size: 64, weight: .bold)).tracking(-2).foregroundStyle(Look.now.headline)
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
            HStack(spacing: 10) { safe; review }.fixedSize(horizontal: false, vertical: true).padding([.horizontal, .bottom], 24)
        }
    }

    private var status: String {
        if model.scanning { return "Scanning" }
        guard let date = model.scannedAt else { return "Not scanned yet" }
        let ago = date.timeIntervalSinceNow > -60 ? "Scanned just now" : "Scanned \(date.formatted(.relative(presentation: .named)))"
        return model.fullAccess ? ago : ago + ", some folders left out"
    }

    private func open(_ segment: Segment) {
        guard !model.scanning else { return }
        let home = model.tree?.child("Home")
        switch segment {
        case .cleanable: model.cleanLevel = nil; model.show(.clean); return
        case .system: if model.tree != nil { model.present(.system) }; return
        case .apps: model.mapPath = ["Applications"]
        case .library: model.mapPath = home?.child("Library") != nil ? ["Home", "Library"] : ["Home"]
        default: model.mapPath = ["Home"]
        }
        model.show(.map)
    }

    private var accessNote: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.secondary)
            Text("Documents, Downloads, the Trash and app data are not included yet.").foregroundStyle(.secondary)
            Spacer()
            Button("Scan more folders") { model.present(.access) }.buttonStyle(PillButton())
        }
        .font(.system(size: 13)).padding(.horizontal, 28).padding(.bottom, 12)
    }

    private var safe: some View {
        offer("Safe to clean", model.safeBytes, .mint1, model.scanning ? "Still looking. You can keep using the app." : model.hasScanned && model.safeBytes == 0 ? "All clear." : "Caches and build data. Apps rebuild them.", .safe) {
            Button("Auto Clean") { model.openAutoClean() }.buttonStyle(PillButton(primary: true)).disabled(!model.canAutoClean).help("⌘K")
        }
    }
    private var review: some View {
        offer("Needs your review", model.reviewBytes, .amber, "Logs, simulators, old projects and the Trash.", .review) {
            Button("Review") { model.cleanLevel = .review; model.show(.clean) }.buttonStyle(PillButton()).disabled(model.reviewBytes == 0)
        }
    }

    private func offer<Action: View>(_ title: String, _ bytes: Int64, _ color: Color, _ detail: String, _ level: Safety, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button { model.cleanLevel = level; model.show(.clean) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) { Circle().fill(color).frame(width: 8, height: 8); Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary) }
                    ByteText(bytes).font(.system(size: 27, weight: .bold)).tracking(-0.5)
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint("Shows these items")
            action()
        }
        .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 14).frame(maxHeight: .infinity).card(18)
    }
}

/// Where the space goes that folder sizes alone do not explain.
struct SystemSheet: View {
    @Environment(AppModel.self) private var model
    private static let names = ["/Library": "Shared app support", "/private": "System data and logs", "/opt": "Homebrew", "/usr/local": "Local tools", "/Users/Shared": "Shared files"]
    var body: some View {
        let node = model.tree?.child("System and other"), parts = (node?.children ?? []).filter { $0.bytes >= 1_000_000 }, top = parts.first?.bytes ?? 1
        VStack(spacing: 16) {
            SheetTitle(title: "What is in System and other", detail: "\(Format.bytes(node?.bytes ?? 0)) in total. Cleaner does not change any of it.")
            VStack(spacing: 11) {
                ForEach(parts) { part in
                    let odd = part.name == model.unexplained
                    VStack(spacing: 5) {
                        HStack { Text(Self.names[part.name] ?? part.name); if part.name.hasPrefix("/") { Text(part.name).font(.system(size: 12)).foregroundStyle(.secondary) }; Spacer(); Text(Format.bytes(part.bytes)).monospacedDigit().fontWeight(.semibold) }
                        GeometryReader { space in Capsule().fill(.primary.opacity(0.08)).overlay(alignment: .leading) { Capsule().fill(odd ? Color.slate.opacity(0.55) : .sky).frame(width: max(4, space.size.width * CGFloat(part.bytes) / CGFloat(top))) } }.frame(height: 5)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Text(model.fullAccess ? "The unexplained part can include local snapshots and files macOS does not let any app count." : "With Full Disk Access, Cleaner can tell your protected folders apart from the rest.")
                .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Open in Disk Map") { model.dismiss(); model.mapPath = ["System and other"]; model.show(.map) }.buttonStyle(PillButton())
                Button("Done") { model.dismiss() }.buttonStyle(PillButton(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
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
