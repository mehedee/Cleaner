import AppKit
import CleanerCore
import SwiftUI

struct MapView: View {
    @Environment(AppModel.self) private var model
    @State private var hover: [String]?
    @State private var query = ""
    @State private var results: [(path: [String], bytes: Int64)] = []
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            bar.zIndex(1)
            ZStack {
                MapCanvas(level: level, selection: model.mapSelection, act: act)
                if model.tree == nil { Text(model.scanning ? "Measuring your disk…" : "Run a scan to see the map.").foregroundStyle(.secondary) }
                if model.mapLoading { ProgressView().controlSize(.large) }
            }
            .padding(.horizontal, 22)
            details.padding(.horizontal, 22).padding(.vertical, 12)
        }
        .background {
            Group {
                Button("Back") { model.mapStep(back: true) }.keyboardShortcut("[")
                Button("Forward") { model.mapStep(back: false) }.keyboardShortcut("]")
                Button("Up") { model.mapUp() }.keyboardShortcut(.upArrow)
                Button("Search") { searching = true }.keyboardShortcut("f")
            }
            .opacity(0).accessibilityHidden(true)
        }
        .onChange(of: model.mapPath) { hover = nil }
    }

    private var level: MapLevel {
        MapLevel(path: model.mapPath, version: model.treeVersion, items: model.items.count, busy: model.busyIDs.count, look: Look.now.id, build: { aspect in MapLevel.tiles(model, model.mapPath, aspect: aspect) })
    }

    // MARK: Path, history and search

    private var bar: some View {
        HStack(spacing: 4) {
            step("chevron.left", "Back", model.mapBack.isEmpty) { model.mapStep(back: true) }
            step("chevron.right", "Forward", model.mapForward.isEmpty) { model.mapStep(back: false) }
            HStack(spacing: 0) {
                let names = ["Macintosh HD"] + model.mapPath.map(AppModel.label)
                ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                    // Long paths keep the start and the last two folders.
                    if index == 0 || index >= names.count - 2 || names.count <= 4 {
                        if index > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary) }
                        Button(name) { model.mapGo(Array(model.mapPath.prefix(index))) }.buttonStyle(.plain).lineLimit(1).truncationMode(.middle)
                            .font(.system(size: 14, weight: index == names.count - 1 ? .bold : .regular)).padding(.horizontal, 6).frame(height: 30).contentShape(Rectangle())
                            .layoutPriority(index == names.count - 1 ? 1 : 0)
                    } else if index == 1 {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        Menu { ForEach(1..<(names.count - 2), id: \.self) { i in Button(names[i]) { model.mapGo(Array(model.mapPath.prefix(i))) } } } label: { Text("…") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.horizontal, 4).accessibilityLabel("Folders in between")
                    }
                }
            }
            Spacer(minLength: 8)
            SearchField(text: $query, prompt: "Find in map").frame(width: 170).focused($searching)
                .onSubmit { if let first = results.first { pick(first.path) } }
                .onExitCommand { query = ""; searching = false }
                .overlay(alignment: .topTrailing) { if !results.isEmpty { found.offset(y: 38) } }
                .task(id: "\(model.treeVersion) \(query)") {
                    try? await Task.sleep(for: .milliseconds(160))
                    if Task.isCancelled { return }
                    let version = model.treeVersion, found = await model.mapSearch(query)
                    if !Task.isCancelled, version == model.treeVersion { results = found }
                }
        }
        .padding(.horizontal, 20).frame(height: 68)
    }

    private func step(_ symbol: String, _ name: String, _ off: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).frame(width: 28, height: 30).contentShape(Rectangle()) }
            .buttonStyle(.plain).opacity(off ? 0.3 : 1).disabled(off).help(name).accessibilityLabel(name)
    }

    private var found: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(results, id: \.path) { item in
                    Button { pick(item.path) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.path.last!).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                                Text(item.path.dropLast().joined(separator: " › ")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(Format.bytes(item.bytes)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12).frame(height: 42).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
        }
        .frame(width: 340, height: min(320, CGFloat(results.count) * 42 + 12)).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator) }.shadow(color: .black.opacity(0.25), radius: 14, y: 6)
    }

    private func pick(_ path: [String]) {
        query = ""; results = []; searching = false
        model.mapGo(Array(path.dropLast()), select: path)
    }

    // MARK: Details

    @ViewBuilder private var details: some View {
        let picked = model.mapSelection.flatMap { model.mapDetail($0) }, detail = picked ?? hover.flatMap { model.mapDetail($0, checked: false) }
        HStack(spacing: 10) {
            if let detail {
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        Text("\(Format.bytes(detail.bytes)) · \(percent(detail.share)) of \(detail.parent)").lineLimit(1)
                        if let note = detail.note { Text("· " + note).lineLimit(1) }
                        else if !detail.clean.isEmpty { 
                            let safe = detail.clean.allSatisfy { $0.category.safety == .safe }
                            Text((safe ? "· ✦ " : "· ◇ ") + Format.bytes(detail.clean.reduce(0) { $0 + $1.bytes }) + (safe ? " safe to clean" : " to review")).foregroundStyle(safe ? Color.mint1 : .amber).fontWeight(.semibold).lineLimit(1)
                         }
                    }
                    .font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                }
                .help(detail.file ?? detail.name)
                Spacer(minLength: 8)
                if picked != nil {
                    if let file = detail.file {
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) } label: { Image(systemName: "folder") }.buttonStyle(PillButton()).help("Show in Finder").accessibilityLabel("Show in Finder")
                    }
                    if detail.opens { Button("Open") { model.mapGo(detail.path) }.buttonStyle(PillButton()) }
                    if case .success = detail.trash { Button("Move to Trash") { model.mapTrash(detail) }.buttonStyle(PillButton()).disabled(model.scanning || model.changing) }
                    if !detail.clean.isEmpty { Button("Clean…") { model.review(detail.clean) }.buttonStyle(PillButton(primary: true)).disabled(model.scanning) }
                }
            } else {
                Text("Click a block for details. Double-click to look inside.").font(.system(size: 13)).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 5) { Text("✦").foregroundStyle(Color.mint1); Text("Safe to clean"); Text("◇").foregroundStyle(Color.amber).padding(.leading, 8); Text("Review first") }.font(.system(size: 12)).foregroundStyle(.secondary)
                ByteText(model.mapNode(model.mapPath)?.bytes ?? 0).font(.system(size: 14, weight: .semibold)).padding(.leading, 8)
            }
        }
        .padding(.leading, 16).padding(.trailing, 10).frame(height: 54).card(16)
    }

    private func percent(_ share: Double) -> String { share < 0.01 ? "under 1%" : "\(Int((share * 100).rounded()))%" }

    private func act(_ action: MapCanvas.Action) {
        switch action {
        case .hover(let path): if hover != path { hover = path }
        case .select(let path): searching = false; if model.mapSelection != path { model.mapSelection = path }
        case .open(let path): model.mapGo(path)
        case .up: model.mapUp()
        case .trash(let path): if let detail = model.mapDetail(path) { model.mapTrash(detail) }
        case .clean(let path): if let detail = model.mapDetail(path) { model.review(detail.clean) }
        case .menu(let path, let menu): if let detail = model.mapDetail(path) { fill(menu, detail) }
        }
    }

    private func fill(_ menu: NSMenu, _ detail: MapDetail) {
        if detail.opens { menu.add("Open") { model.mapGo(detail.path) } }
        if let file = detail.file { menu.add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) } }
        guard !model.scanning else { return }
        if !detail.clean.isEmpty { menu.add("Clean \(Format.bytes(detail.clean.reduce(0) { $0 + $1.bytes }))…") { model.review(detail.clean) } }
        if case .success = detail.trash { menu.add("Move to Trash") { model.mapTrash(detail) } }
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13))
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
        }
        .padding(.horizontal, 11).frame(height: 32).background(.primary.opacity(0.08), in: Capsule())
    }
}

private final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}
private extension NSMenu {
    func add(_ title: String, _ run: @escaping () -> Void) {
        let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: ""), action = MenuAction(run)
        item.target = action; item.representedObject = action // the menu keeps its action alive
        addItem(item)
    }
}
