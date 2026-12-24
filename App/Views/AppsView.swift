import AppKit
import CleanerCore
import SwiftUI

struct AppIcon: View {
    let path: String
    var size: CGFloat = 36
    private static var cache: [String: NSImage] = [:]
    var body: some View {
        Image(nsImage: Self.icon(path)).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
    }
    private static var owners: [String: String?] = [:]
    /// The app a cache belongs to, when it is installed.
    static func owner(of item: CleanItem) -> String? {
        guard item.category.part == .apps || item.category.part == .hidden else { return nil }
        if let known = owners[item.id] { return known }
        let name = String(item.name.prefix { $0 != "," && $0 != "(" }).trimmingCharacters(in: .whitespaces)
        let found = item.owners.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }.first
            ?? ["/Applications/\(name).app"].first { FileManager.default.fileExists(atPath: $0) }
        owners[item.id] = .some(found)
        return found
    }
    private static func icon(_ path: String) -> NSImage {
        if let image = cache[path] { return image }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }
}

struct AppsView: View {
    enum Order { case size, used, name }
    @Environment(AppModel.self) private var model
    @State private var order = Order.size
    @State private var query = ""
    @State private var hover: String?

    private var list: [AppRecord] {
        let found = query.isEmpty ? model.apps : model.apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
        switch order {
        case .size: return found.sorted { total($0) > total($1) }
        case .used: return found.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        case .name: return found
        }
    }

    private func total(_ app: AppRecord) -> Int64 { app.bytes + (model.related[app.path] ?? 0) }

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Apps") {
                SearchField(text: $query, prompt: "Find an app").frame(width: 160)
                Choice(value: $order, options: [(.size, "Largest"), (.used, "Least used"), (.name, "Name")])
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(list) { row($0).transition(.opacity.combined(with: .offset(x: -40))) }
                    if list.isEmpty { Text(model.apps.isEmpty ? "Looking for apps…" : "No app has that name.").foregroundStyle(Look.now.dim).padding(.top, 90) }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
    }

    private func row(_ app: AppRecord) -> some View {
        HStack(spacing: 13) {
            AppIcon(path: app.path)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(detail(app)).font(.system(size: 13)).foregroundStyle(Look.now.dim).lineLimit(1)
            }
            Spacer()
            if app.bytes > 0 { Text(Format.bytes(total(app))).font(.system(size: 14, weight: .semibold)).monospacedDigit() } else { ProgressView().controlSize(.mini) }
            Button(app.protection == nil ? "Uninstall…" : "Details…") { model.openUninstall(app) }.buttonStyle(PillButton()).accessibilityLabel("\(app.protection == nil ? "Uninstall" : "Details for") \(app.name)")
        }
        .padding(.horizontal, 15).frame(height: 62).card(raised: hover == app.id)
        .onHover { hover = $0 ? app.id : (hover == app.id ? nil : hover) }
        .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)]) } }
    }

    private func detail(_ app: AppRecord) -> String {
        var parts = app.version.isEmpty ? [] : ["Version \(app.version)"]
        if let extra = model.related[app.path], extra >= 1_000_000 { parts.append("app \(Format.bytes(app.bytes)), its files \(Format.bytes(extra))") }
        if let used = app.lastUsed { parts.append("opened \(used.formatted(.relative(presentation: .named)))") }
        if !app.path.hasPrefix("/Applications/") { parts.append((app.path as NSString).deletingLastPathComponent.replacingOccurrences(of: model.home, with: "~")) }
        return parts.joined(separator: " · ")
    }
}

struct UninstallSheet: View {
    @Environment(AppModel.self) private var model
    let state: UninstallRun
    @State private var expanded: Set<Leftover.Kind> = []
    private var app: AppRecord { state.app }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                AppIcon(path: app.path, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 21, weight: .bold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                    Text(subtitle).foregroundStyle(Look.now.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if app.protection != nil { blocked }
            else {
                switch state.stage {
                case .choose: choices
                case .working: HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Moving to the Trash…").foregroundStyle(Look.now.dim) }.frame(maxWidth: .infinity, minHeight: 60)
                case .finder: finder
                case .done: problems
                }
            }
        }
    }

    private var title: String {
        if app.protection != nil { return app.name }
        switch state.stage { case .finder: return "macOS needs your password"; case .done: return state.moved ? "Some items stayed" : "Nothing was moved"; default: return "Uninstall \(app.name)" }
    }
    private var subtitle: String {
        switch app.protection {
        case .apple: return "Apple's own apps are not removed by Cleaner."
        case .cleaner: return "To remove Cleaner, quit it and drag it to the Trash."
        case .unreadable: return "This app does not say what it is, so Cleaner cannot find its files safely."
        case .services: return "This app installed parts that run in the background. Only its own uninstaller removes those properly."
        case nil: break
        }
        switch state.stage {
        case .finder: return "Cleaner was not allowed to move \(app.name). Nothing has changed."
        case .done: return state.moved ? "Everything else is in the Trash." : state.vanished ? "\(app.name) had already left its folder. Cleaner left its files alone." : "\(app.name) and its files are where they were."
        default: return "Everything goes to the Trash, so you can undo it."
        }
    }

    // MARK: Choosing

    @ViewBuilder private var choices: some View {
        VStack(spacing: 8) {
            mode(true, "Keep my settings and data", "Pick up where you left off if you install it again.")
            mode(false, "Include settings and data", "Also its sign-ins and files in your Library.")
        }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CheckMark(state: .on).opacity(0.45)
                Text("The app").font(.system(size: 14, weight: .semibold)); Spacer()
                Text(Format.bytes(app.bytes)).monospacedDigit().foregroundStyle(Look.now.dim)
            }
            .frame(height: 40).padding(.trailing, 22)
            if let found = state.footprint {
                ScrollView {
                    VStack(spacing: 0) { ForEach(Leftover.Kind.allCases, id: \.self) { kind in group(kind, found.items.filter { $0.kind == kind }) } }
                }
                .frame(height: min(state.isOpen || app.cask != nil || !found.notes.isEmpty ? 160 : 230, height(found))).scrollBounceBehavior(.basedOnSize)
            } else { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Looking for its files…").foregroundStyle(Look.now.dim); Spacer() }.frame(height: 40) }
        }
        .padding(.horizontal, 14).padding(.vertical, 4).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        ForEach(state.footprint?.notes ?? [], id: \.self) { Label($0, systemImage: "info.circle").font(.system(size: 12)).foregroundStyle(Look.now.dim).fixedSize(horizontal: false, vertical: true) }
        if let cask = app.cask { brew(cask, "Installed with Homebrew. To tidy Homebrew's list too, run this afterwards:", "brew uninstall --cask --force \(cask)") }
        if state.isOpen {
            HStack { Label("\(app.name) is running.", systemImage: "exclamationmark.circle.fill").foregroundStyle(.primary); Spacer()
                Button(state.quitting ? "Quitting…" : "Quit \(app.name)") { model.quitApp() }.buttonStyle(PillButton()).disabled(state.quitting) }
        }
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel") { model.dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
            Button { model.startUninstall() } label: { HStack(spacing: 4) { Text("Move"); ByteText(state.bytes); Text("to Trash") } }
                .buttonStyle(PillButton(primary: true)).disabled(state.footprint == nil || state.isOpen || model.scanning)
        }
    }

    private func height(_ found: AppFootprint) -> CGFloat {
        Leftover.Kind.allCases.reduce(0) { sum, kind in
            let count = found.items.filter { $0.kind == kind }.count
            return sum + (count == 0 ? 0 : 40 + (expanded.contains(kind) ? CGFloat(count) * 38 : 0))
        }
    }

    private func mode(_ keep: Bool, _ title: String, _ detail: String) -> some View {
        let on = state.keep == keep
        return Button { model.keepData(keep) } label: {
            HStack(spacing: 12) {
                ZStack { Circle().strokeBorder(on ? Look.now.focus : .primary.opacity(0.4), lineWidth: on ? 6 : 1.5) }.frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 14, weight: .semibold)); Text(detail).font(.system(size: 12)).foregroundStyle(Look.now.dim) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 54).background(.primary.opacity(on ? 0.1 : 0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func group(_ kind: Leftover.Kind, _ items: [Leftover]) -> some View {
        if !items.isEmpty {
            let open = expanded.contains(kind), sure = items.filter(\.certain), count = items.filter { state.picked.contains($0.id) }.count, unsure = items.count - sure.count
            HStack(spacing: 12) {
                Button { model.toggle(kind) } label: { CheckMark(state: count == 0 ? .off : count >= sure.count && !sure.isEmpty ? .on : .some) }.buttonStyle(.plain)
                    .disabled(sure.isEmpty).opacity(sure.isEmpty ? 0.4 : 1).accessibilityLabel("Select \(name(kind))").accessibilityValue(count == 0 ? "off" : "on")
                Button { FrameRate.boost(); withAnimation(Motion.move) { if open { expanded.remove(kind) } else { expanded.insert(kind) } } } label: {
                    HStack(spacing: 8) {
                        Text(name(kind)).font(.system(size: 14, weight: .semibold))
                        if unsure > 0 { Text("\(unsure) not sure").font(.system(size: 12)).foregroundStyle(Look.now.dim) }
                        Spacer()
                        Text(Format.bytes(total(items))).monospacedDigit().foregroundStyle(Look.now.dim)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Look.now.dim).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 14)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint(open ? "Hides items" : "Shows items")
            }
            .frame(height: 40)
            if open {
                ForEach(items) { item in
                    Button { model.toggleLeftover(item) } label: {
                        HStack(spacing: 12) {
                            CheckMark(state: state.picked.contains(item.id) ? .on : .off)
                            VStack(alignment: .leading, spacing: 0) {
                                Text((item.path as NSString).lastPathComponent).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                                Text((item.certain ? "" : "Not sure, only the name matches · ") + (item.path as NSString).deletingLastPathComponent.replacingOccurrences(of: model.home, with: "~")).font(.system(size: 11)).foregroundStyle(Look.now.dim).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(Format.bytes(item.bytes)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Look.now.dim)
                        }
                        .padding(.leading, 18).padding(.trailing, 22).frame(height: 38).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(item.path).accessibilityValue(state.picked.contains(item.id) ? "selected" : "not selected")
                }
            }
        }
    }

    private func total(_ items: [Leftover]) -> Int64 { items.filter { item in !items.contains { item.path.hasPrefix($0.path + "/") } }.reduce(0) { $0 + $1.bytes } }
    private func name(_ kind: Leftover.Kind) -> String { switch kind { case .caches: "Caches and logs"; case .settings: "Settings"; case .data: "Data" } }

    // MARK: Other states

    @ViewBuilder private var blocked: some View {
        if app.protection == .services, !app.services.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Background parts").font(.system(size: 13, weight: .semibold))
                ForEach(app.services.prefix(6), id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(Look.now.dim).lineLimit(1).truncationMode(.middle) }
                if app.services.count > 6 { Text("and \(app.services.count - 6) more").font(.system(size: 12)).foregroundStyle(Look.now.dim) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        if app.protection == .services {
            if let cask = app.cask { brew(cask, "Homebrew installed it and can remove it, with its background parts:", "brew uninstall --cask \(cask)") }
            else { Text("Look for Uninstall in the app's menus or settings, or on the maker's website.").foregroundStyle(Look.now.dim).fixedSize(horizontal: false, vertical: true) }
        }
        HStack(spacing: 8) { Spacer(); finderButton; Button("Done") { model.dismiss() }.buttonStyle(PillButton(primary: true)).keyboardShortcut(.defaultAction) }
    }

    @ViewBuilder private var finder: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(["Choose Show in Finder below.", "Drag \(app.name) to the Trash. Enter your password if asked.", state.chosen.isEmpty ? "That's all." : "Come back here. Cleaner then moves the \(state.chosen.count) other items you picked."].enumerated()), id: \.offset) { i, text in
                HStack(spacing: 10) { Text("\(i + 1)").font(.system(size: 12, weight: .bold)).frame(width: 22, height: 22).background(.primary.opacity(0.12), in: Circle()); Text(text).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        HStack(spacing: 8) { Spacer(); Button("Cancel") { model.dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
            Button("Show in Finder") { reveal() }.buttonStyle(PillButton(primary: true)).keyboardShortcut(.defaultAction) }
    }

    @ViewBuilder private var problems: some View {
        ScrollView { VStack(alignment: .leading, spacing: 8) { ForEach(state.problems, id: \.self) { Text($0).font(.system(size: 13)).foregroundStyle(Look.now.dim).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) } } }
            .frame(height: min(180, CGFloat(state.problems.count) * 40))
        HStack(spacing: 8) { Spacer()
            if state.moved { Button("Undo") { model.undoTrash(); model.dismiss() }.buttonStyle(PillButton()) }
            Button("Done") { model.dismiss() }.buttonStyle(PillButton(primary: true)).keyboardShortcut(.defaultAction) }
    }

    private var finderButton: some View { Button("Show in Finder") { reveal() }.buttonStyle(PillButton()) }
    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)]) }

    private func brew(_ cask: String, _ text: String, _ command: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.system(size: 12)).foregroundStyle(Look.now.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle); Spacer()
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.plain).help("Copy").accessibilityLabel("Copy command")
            }
            .padding(.horizontal, 12).frame(height: 32).background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }
}
