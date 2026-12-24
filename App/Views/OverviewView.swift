import CleanerCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Overview") {
                TimelineView(.everyMinute) { _ in Text(status).font(.system(size: 12)).foregroundStyle(Look.now.dim) }.padding(.trailing, 6)
                Button(model.scanning ? "Stop" : model.hasScanned ? "Rescan" : "Scan") { model.toggleScan() }.buttonStyle(PillButton()).help("⌘R")
            }
            ScrollView {
                VStack(spacing: 16) {
                    if !model.leftovers.isEmpty { interrupted }
                    Hero()
                    Storage()
                    if !model.fullAccess { accessNote }
                    HStack(spacing: 10) { Changes(); RecentActivity() }.fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
    }

    private var status: String {
        if model.scanning { return "Scanning" }
        guard let date = model.scannedAt else { return "Not scanned yet" }
        let ago = date.timeIntervalSinceNow > -60 ? "Scanned just now" : "Scanned \(date.formatted(.relative(presentation: .named)))"
        return model.fullAccess ? ago : ago + ", some folders left out"
    }

    // MARK: Parts

    private var interrupted: some View {
        let list = model.leftovers
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("The last clean-up was interrupted").font(.system(size: 14, weight: .semibold))
                Text("\(Format.bytes(list.reduce(0) { $0 + $1.bytes })) of \(list.count == 1 ? list[0].name : "\(list.count) items") is half removed and still takes up space.").font(.system(size: 13)).foregroundStyle(Look.now.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(list.map { URL(fileURLWithPath: $0.now) }) }.buttonStyle(PillButton())
            Button("Finish cleaning") { model.finishLeftovers() }.buttonStyle(PillButton(primary: true)).disabled(model.scanning || model.changing)
        }
        .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 13).card(18, raised: true)
    }

    private var accessNote: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock").foregroundStyle(Look.now.dim)
            Text("Documents, Downloads, the Trash and app data are not included yet.").foregroundStyle(Look.now.dim)
            Spacer()
            Button("Scan more folders") { model.present(.access) }.buttonStyle(PillButton())
        }
        .font(.system(size: 13)).padding(.horizontal, 4)
    }
}

/// The bar and its key. On its own too, because it moves all through a scan.
private struct Storage: View {
    @Environment(AppModel.self) private var model
    @State private var hover: Segment?

    var body: some View {
        let values = model.segments
        VStack(spacing: 12) {
            StorageBar(values: values, total: model.total, scanning: model.scanning, hover: $hover) { open($0) }
            legend(values)
        }
    }

    private func open(_ segment: Segment) {
        guard !model.scanning else { return }
        let home = model.tree?.child("Home")
        switch segment {
        case .safe, .review: model.reclaim = .all; model.show(.reclaim); return
        case .system: if model.tree != nil { model.present(.system) }; return
        case .apps: model.mapPath = ["Applications"]
        case .library: model.mapPath = home?.child("Library") != nil ? ["Home", "Library"] : ["Home"]
        default: model.mapPath = ["Home"]
        }
        model.show(.map)
    }

    private func legend(_ values: [Segment: Int64]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .leading), count: 4), alignment: .leading, spacing: 6) {
            ForEach(Segment.display) { segment in
                Button { open(segment) } label: { key(segment.title, values[segment] ?? 0, segment.color) }
                    .buttonStyle(.plain).opacity(hover == nil || hover == segment ? 1 : 0.55)
                    .onHover { inside in withAnimation(.easeOut(duration: 0.18)) { if inside { hover = segment } else if hover == segment { hover = nil } } }
            }
            key("Free", model.free, nil)
        }
    }
    private func key(_ name: String, _ bytes: Int64, _ color: Color?) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color ?? .clear).overlay { if color == nil { RoundedRectangle(cornerRadius: 3).strokeBorder(Look.now.dim, lineWidth: 1) } }.frame(width: 10, height: 10)
            Text(name).foregroundStyle(Look.now.dim); ByteText(bytes).fontWeight(.semibold)
        }
        .font(.system(size: 12.5)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).frame(height: 24).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

/// The big number. On its own, so counting up during a scan redraws nothing else.
private struct Hero: View {
    @Environment(AppModel.self) private var model

    /// Safe to clean, but the app it belongs to is open.
    private var inUse: Int64 { max(0, (model.segments[.safe] ?? 0) - model.safeBytes) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                ByteText(model.scanning ? model.scannedBytes : model.safeBytes).font(.system(size: 60, weight: .bold)).tracking(-2).lineLimit(1).fixedSize()
                Text(model.scanning ? "scanned · \(model.scanLabel)" : model.safeBytes > 0 ? "safe to clean now" + (inUse > 0 ? ", \(Format.bytes(inUse)) more after closing apps" : "") : model.hasScanned ? "left to clean safely. All clear." : "Scan to see what can go").font(.system(size: 16)).foregroundStyle(Look.now.dim).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button("Choose what goes") { model.reclaim = .all; model.show(.reclaim) }.buttonStyle(PillButton(large: true))
                Button("Auto Clean") { model.openAutoClean() }.buttonStyle(PillButton(primary: true, large: true)).disabled(!model.canAutoClean).help("⌘K")
            }
            .padding(.bottom, 4)
        }
    }
}

/// What grew since an earlier day.
private struct Changes: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let growth = model.growth, list = (growth?.changes ?? []).filter { abs($0.bytes) >= 50_000_000 }.prefix(5), top = list.map { abs($0.bytes) }.max() ?? 1
        return VStack(alignment: .leading, spacing: 0) {
            Text(headline(growth)).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(growth.map { "Compared with your scan \($0.since.formatted(.relative(presentation: .named)))" } ?? (Settings.shared.keepHistory ? "Scan again on another day, and this shows which folders grew." : "Turned off in Settings."))
                .font(.system(size: 12)).foregroundStyle(Look.now.dim).padding(.top, 2).padding(.bottom, 6).fixedSize(horizontal: false, vertical: true)
            ForEach(list) { change in
                let place = place(change.key)
                Button { model.mapPath = place.path; model.show(.map) } label: {
                    HStack(spacing: 10) {
                        Text(place.name).lineLimit(1).truncationMode(.middle).frame(width: 126, alignment: .leading)
                        GeometryReader { space in
                            // Filled for growth, an outline for what shrank, so it does not take colour to tell.
                            Group { if change.bytes > 0 { Capsule().fill(Look.now.hues.pink) } else { Capsule().strokeBorder(Look.now.hues.cyan, lineWidth: 1.5) } }.frame(width: max(6, space.size.width * CGFloat(abs(change.bytes)) / CGFloat(top)))
                        }
                        .frame(height: 6)
                        Text((change.bytes > 0 ? "+" : "−") + Format.bytes(abs(change.bytes))).monospacedDigit().fontWeight(.semibold).fixedSize()
                    }
                    .font(.system(size: 13)).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(model.mapNode(place.path) == nil).accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(18).card(18)
    }
    private func headline(_ growth: Growth?) -> String {
        guard let growth else { return "What changed" }
        let day = growth.since.formatted(.dateTime.day().month(.wide))
        return abs(growth.net) < 50_000_000 ? "About the same as on \(day)" : "Your disk \(growth.net > 0 ? "grew" : "shrank") \(Format.bytes(abs(growth.net))) since \(day)"
    }
    private func place(_ key: String) -> (name: String, path: [String]) {
        guard key.hasPrefix("Home/") else { return (key, [key]) }
        let name = String(key.dropFirst(5))
        return name == AppModel.small ? ("Other in Home", ["Home"]) : (name, ["Home", name])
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
                        HStack { Text(Self.names[part.name] ?? part.name); if part.name.hasPrefix("/") { Text(part.name).font(.system(size: 12)).foregroundStyle(Look.now.dim) }; Spacer(); Text(Format.bytes(part.bytes)).monospacedDigit().fontWeight(.semibold) }
                        SizeBar(bytes: part.bytes, top: top, color: odd ? .shade(1) : Look.now.hues.slate)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Text(model.fullAccess ? "The unexplained part can include local snapshots and files macOS does not let any app count." : "With Full Disk Access, Cleaner can tell your protected folders apart from the rest.")
                .font(.system(size: 12)).foregroundStyle(Look.now.dim).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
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
