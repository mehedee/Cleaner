import AppKit
import CleanerCore
import SwiftUI

extension DevItem.Kind {
    var title: String {
        switch self {
        case .modules: "node_modules"; case .swift: "Swift build"; case .rust: "Rust build"; case .python: "Python environment"; case .composer: "Composer packages"; case .pods: "CocoaPods"; case .web: "Web build"
        case .archives: "Xcode archives"; case .android: "Android SDK"; case .emulators: "Android emulators"; case .models: "Local AI models"; case .machines: "Containers and virtual machines"; case .languages: "Language versions"; case .editorData: "VS Code data, may hold chats and edit history"
        }
    }
    var symbol: String {
        switch self {
        case .modules, .composer, .pods: "shippingbox"; case .swift, .rust, .web: "hammer"; case .python, .languages: "chevron.left.forwardslash.chevron.right"
        case .archives: "archivebox"; case .android, .emulators: "candybarphone"; case .models: "brain"; case .machines: "server.rack"; case .editorData: "curlybraces"
        }
    }
}

extension DevItem.Kind {
    /// Matches the clean-up category the same tool belongs to, where there is one.
    var color: Color {
        let hues = Look.now.hues
        return switch self {
        case .modules, .composer, .pods: hues.yellow
        case .swift, .rust, .web, .archives, .android, .emulators: hues.blue
        case .python, .languages, .editorData: hues.violet
        case .machines: hues.cyan
        case .models: hues.pink
        }
    }
}

/// What projects and tools take up, to look at. Nothing here can be deleted from Cleaner.
struct DeveloperList: View {
    private struct Project: Identifiable { let id: String; let items: [DevItem]; var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } } }

    @Environment(AppModel.self) private var model
    @State private var open: Set<String> = []

    private var projects: [Project] {
        Dictionary(grouping: model.projects) { $0.project ?? $0.path }.map { Project(id: $0.key, items: $0.value.sorted { $0.bytes > $1.bytes }) }.sorted { $0.bytes > $1.bytes }
    }
    private var tools: [(kind: DevItem.Kind, items: [DevItem])] {
        Dictionary(grouping: model.tools, by: \.kind).map { ($0.key, $0.value) }.sorted { sum($0.items) > sum($1.items) }
    }
    private func sum(_ items: [DevItem]) -> Int64 { items.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        if !model.commands.isEmpty {
            title("Let the tool clean itself", "Copy a command and run it in Terminal. Cleaner never runs these.")
            VStack(spacing: 8) { ForEach(model.commands) { CommandRow(command: $0) } }.padding(12).card()
        }
        title("Projects", "\(Format.bytes(sum(model.projects))) in packages and build output. To look at, not to delete here.")
        ForEach(projects) { project in
            group(project.id, (project.id as NSString).lastPathComponent, short((project.id as NSString).deletingLastPathComponent), project.items, changed: project.items.first?.changed)
        }
        if projects.isEmpty { empty("No packages or build output over 5 MB found.") }
        title("Tools", "\(Format.bytes(sum(model.tools))) kept by developer tools. To look at, not to delete here.")
        ForEach(tools, id: \.kind) { group($0.kind.rawValue, $0.kind.title, "\($0.items.count) \($0.items.count == 1 ? "item" : "items")", $0.items, changed: nil) }
        if tools.isEmpty { empty("No developer tools found.") }
    }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(text).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader); Text(detail).font(.system(size: 12)).foregroundStyle(Look.now.dim) }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4).padding(.top, 14)
    }
    private func empty(_ text: String) -> some View { Text(model.scanning ? "Looking through your projects…" : model.hasScanned ? text : "Run a scan first.").foregroundStyle(Look.now.dim).padding(.vertical, 18) }
    private func short(_ path: String) -> String { path.replacingOccurrences(of: model.home, with: "~") }

    private func group(_ id: String, _ title: String, _ detail: String, _ items: [DevItem], changed: Date?) -> some View {
        let expanded = open.contains(id), first = items[0].kind
        return VStack(spacing: 0) {
            Button { FrameRate.boost(); withAnimation(Motion.move) { if expanded { open.remove(id) } else { open.insert(id) } } } label: {
                HStack(spacing: 13) {
                    IconTile(symbol: first.symbol, color: first.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(changed.map { "\(detail) · changed \($0.formatted(.relative(presentation: .named)))" } ?? detail).font(.system(size: 13)).foregroundStyle(Look.now.dim).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    ByteText(sum(items)).font(.system(size: 14, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Look.now.dim).rotationEffect(.degrees(expanded ? 90 : 0))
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
                                Text(item.project == nil ? short(item.path) : item.name).font(.system(size: 12)).foregroundStyle(Look.now.dim).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if item.project == nil, let date = item.changed { Text(date.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 12)).foregroundStyle(Look.now.dim) }
                            Text(Format.bytes(item.bytes)).monospacedDigit().foregroundStyle(Look.now.dim).frame(minWidth: 62, alignment: .trailing)
                            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) } label: { Image(systemName: "folder") }.buttonStyle(.plain).foregroundStyle(Look.now.dim).help("Show in Finder").accessibilityLabel("Show \(item.name) in Finder")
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
