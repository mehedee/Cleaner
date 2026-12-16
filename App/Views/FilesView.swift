import AppKit
import CleanerCore
import QuickLook
import SwiftUI

struct FilesView: View {
    enum Order { case size, age }
    @Environment(AppModel.self) private var model
    @State private var order = Order.size
    @State private var preview: URL?
    @State private var hover: String?

    private var list: [LargeFile] {
        let files = model.files.filter { $0.bytes >= Settings.shared.largeMinimum }
        return order == .size ? files : files.sorted { $0.modified < $1.modified }
    }

    static func title(_ size: Int) -> String { size >= 1_000_000_000 ? "Over 1 GB" : "Over \(size / 1_000_000) MB" }

    var body: some View {
        @Bindable var settings = Settings.shared
        let picked = model.files.filter { model.fileSelection.contains($0.id) }, shown = Set(list.map(\.id))
        VStack(spacing: 0) {
            Header(title: "Large Files") {
                Menu { Picker("Minimum size", selection: $settings.largeMinimum.animation(Motion.move)) { ForEach(Settings.sizes, id: \.self) { Text(Self.title($0)).tag($0) } }.pickerStyle(.inline).labelsHidden() }
                    label: { Text(Self.title(settings.largeMinimum)) }
                    .menuStyle(.borderlessButton).fixedSize()
                Choice(value: $order, options: [(.size, "Largest"), (.age, "Oldest")])
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(list) { row($0).transition(.opacity.combined(with: .offset(x: -40))) }
                    if list.isEmpty { empty }
                }
                .padding(.horizontal, 24).padding(.bottom, 48)
            }
            .padding(.bottom, 44) // The list ends behind the middle of the floating bar.
            .overlay(alignment: .bottom) {
                FloatingBar(bytes: picked.reduce(0) { $0 + $1.bytes }, count: picked.count, hidden: picked.filter { !shown.contains($0.id) }.count,
                            show: { withAnimation(Motion.move) { settings.largeMinimum = Settings.sizes[0] } }, clear: { withAnimation(Motion.number) { model.fileSelection = [] } }) {
                    Button("Move to Trash") { model.trashSelectedFiles() }.buttonStyle(PillButton(primary: true)).disabled(model.fileSelection.isEmpty || model.scanning)
                }
            }
        }
        .quickLookPreview($preview)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Text(model.scanning ? "Looking for large files…" : "No large files found.").foregroundStyle(.secondary)
            if !model.fullAccess, !model.scanning {
                Text("Documents, Downloads, Movies and Pictures are not scanned yet.").foregroundStyle(.secondary)
                Button("Turn on access") { model.present(.access) }.buttonStyle(PillButton())
            }
        }
        .padding(.top, 90)
    }

    private func row(_ file: LargeFile) -> some View {
        let kind = kind(file.name), url = URL(fileURLWithPath: file.path), on = model.fileSelection.contains(file.id)
        return HStack(spacing: 13) {
            Button { if model.fileSelection.remove(file.id) == nil { model.fileSelection.insert(file.id) } } label: {
                HStack(spacing: 13) {
                    CheckMark(state: on ? .on : .off)
                    IconTile(symbol: kind.0, color: kind.1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text("\(folder(file)) · changed \(file.modified.formatted(.relative(presentation: .named)))").font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityValue(on ? "selected" : "not selected")
            HStack(spacing: 12) {
                Button { preview = url } label: { Image(systemName: "eye") }.help("Quick Look").accessibilityLabel("Quick Look \(file.name)")
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }.help("Show in Finder").accessibilityLabel("Show \(file.name) in Finder")
            }
            .buttonStyle(.plain).foregroundStyle(.secondary).opacity(hover == file.id ? 1 : 0.6)
            Text(Format.bytes(file.bytes)).font(.system(size: 14, weight: .semibold)).monospacedDigit().frame(minWidth: 66, alignment: .trailing)
        }
        .padding(.horizontal, 15).frame(height: 62).card(raised: hover == file.id)
        .onHover { hover = $0 ? file.id : (hover == file.id ? nil : hover) }
        .contextMenu { Button("Quick Look") { preview = url }; Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
    }

    private func folder(_ file: LargeFile) -> String {
        let folder = (file.path as NSString).deletingLastPathComponent
        return folder == model.home ? "Home" : String(folder.dropFirst(model.home.count + 1))
    }
    private func kind(_ name: String) -> (String, Color) {
        switch (name as NSString).pathExtension.lowercased() {
        case "mov", "mp4", "mkv", "avi", "m4v", "webm": ("film.fill", .coral)
        case "iso", "dmg", "img", "qcow2", "vmdk", "vdi", "raw": ("opticaldisc.fill", .sky)
        case "sql", "db", "sqlite", "dump", "json", "csv", "log", "pack": ("cylinder.split.1x2.fill", .indigo1)
        case "zip", "gz", "tgz", "tar", "xip", "7z", "rar", "bz2", "xz", "pkg", "zst": ("doc.zipper", .amber)
        case "wav", "mp3", "aif", "aiff", "flac", "m4a": ("waveform", .mint1)
        default: ("doc.fill", .slate)
        }
    }
}
