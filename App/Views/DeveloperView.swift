import AppKit
import CleanerCore
import SwiftUI

extension DevItem.Kind {
    var title: String {
        switch self {
        case .modules: "node_modules"; case .swift: "Swift build"; case .rust: "Rust build"; case .python: "Python environment"; case .composer: "Composer packages"; case .pods: "CocoaPods"; case .web: "Web build"
        case .archives: "Xcode archives"; case .android: "Android SDK"; case .emulators: "Android emulators"; case .models: "Local AI models"; case .machines: "Containers and virtual machines"; case .languages: "Language versions"
        }
    }
    var symbol: String {
        switch self {
        case .modules, .composer, .pods: "shippingbox.fill"; case .swift, .rust, .web: "hammer.fill"; case .python, .languages: "chevron.left.forwardslash.chevron.right"
        case .archives: "archivebox.fill"; case .android, .emulators: "candybarphone"; case .models: "brain"; case .machines: "server.rack"
        }
    }
    var color: Color {
        switch self { case .modules, .models: .mint1; case .swift, .archives: .sky; case .rust, .android: .amber; case .python, .languages: .indigo1; case .composer, .emulators: .coral; case .pods, .web, .machines: .slate }
    }
}

/// Shows what projects and tools take up. Nothing here can be deleted from Cleaner.
struct DeveloperView: View {
    private enum Part { case projects, tools }
    private struct Project: Identifiable { let id: String; let items: [DevItem]; var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } } }

    @Environment(AppModel.self) private var model
    @State private var part = Part.projects
    @State private var open: Set<String> = []

    private var projects: [Project] {
        Dictionary(grouping: model.projects) { $0.project ?? $0.path }.map { Project(id: $0.key, items: $0.value.sorted { $0.bytes > $1.bytes }) }.sorted { $0.bytes > $1.bytes }
    }
    private var tools: [(kind: DevItem.Kind, items: [DevItem])] {
        Dictionary(grouping: model.tools, by: \.kind).map { ($0.key, $0.value) }.sorted { sum($0.items) > sum($1.items) }
    }
    private func sum(_ items: [DevItem]) -> Int64 { items.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Developer") { Choice(value: $part, options: [(.projects, "Projects"), (.tools, "Tools")]) }
            HStack(spacing: 6) {
                ByteText(sum(part == .projects ? model.projects : model.tools)).font(.system(size: 17, weight: .bold))
                Text(part == .projects ? "in packages and build output" : "kept by developer tools").foregroundStyle(.secondary)
                Spacer()
                if part == .projects, model.items.contains(where: { $0.category == .nodeModules }) { Button("Unused node_modules") { model.cleanLevel = .review; model.show(.clean) }.buttonStyle(PillButton()) }
                else { Text("To look at, not to delete here").font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 28).padding(.bottom, 12).frame(height: 46)
            ScrollView {
                LazyVStack(spacing: 8) {
                    if part == .projects {
                        ForEach(projects) { project in
                            group(project.id, (project.id as NSString).lastPathComponent, short((project.id as NSString).deletingLastPathComponent), project.items, changed: project.items.first?.changed)
                        }
                        if projects.isEmpty { empty("No packages or build output over 5 MB found.") }
                    } else {
                        ForEach(tools, id: \.kind) { group($0.kind.rawValue, $0.kind.title, "\($0.items.count) \($0.items.count == 1 ? "item" : "items")", $0.items, changed: nil) }
                        if tools.isEmpty { empty("No developer tools found.") }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
    }

    private func empty(_ text: String) -> some View { Text(model.scanning ? "Looking through your projects…" : model.hasScanned ? text : "Run a scan first.").foregroundStyle(.secondary).padding(.top, 90) }
    private func short(_ path: String) -> String { path.replacingOccurrences(of: model.home, with: "~") }

    private func group(_ id: String, _ title: String, _ detail: String, _ items: [DevItem], changed: Date?) -> some View {
        let expanded = open.contains(id), first = items[0].kind
        return VStack(spacing: 0) {
            Button { FrameRate.boost(); withAnimation(Motion.move) { if expanded { open.remove(id) } else { open.insert(id) } } } label: {
                HStack(spacing: 13) {
                    IconTile(symbol: first.symbol, color: first.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(changed.map { "\(detail) · changed \($0.formatted(.relative(presentation: .named)))" } ?? detail).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    ByteText(sum(items)).font(.system(size: 14, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary).rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .frame(height: 62).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint(expanded ? "Hides items" : "Shows items")
            if expanded {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.project == nil ? item.name : item.kind.title).lineLimit(1)
                                Text(item.project == nil ? short(item.path) : item.name).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if item.project == nil, let date = item.changed { Text(date.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 12)).foregroundStyle(.secondary) }
                            Text(Format.bytes(item.bytes)).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 62, alignment: .trailing)
                            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) } label: { Image(systemName: "folder") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Show in Finder").accessibilityLabel("Show \(item.name) in Finder")
                        }
                        .padding(.leading, 47).frame(height: 44)
                    }
                }
                .padding(.bottom, 8).transition(.opacity)
            }
        }
        .padding(.horizontal, 15).clipped().card()
        .contextMenu { if items[0].project != nil { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: id)]) } } }
    }
}
