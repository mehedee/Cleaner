import AppKit
import CleanerCore
import SwiftUI

struct Choice<T: Hashable>: View {
    @Binding var value: T
    let options: [(T, String)]
    @Namespace private var space
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { option in
                let on = option.0 == value
                Button { FrameRate.boost(); withAnimation(Motion.move) { value = option.0 } } label: {
                    Text(option.1).font(.system(size: 13, weight: on ? .semibold : .regular)).padding(.horizontal, 14).frame(height: 28)
                        .background { if on { Capsule().fill(.primary.opacity(0.16)).matchedGeometryEffect(id: "on", in: space) } }.contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3).background(.primary.opacity(0.07), in: Capsule())
    }
}

/// Glass bar that floats over the bottom of a list.
struct FloatingBar<Action: View>: View {
    let bytes: Int64, count: Int
    /// Ticked items the current filter does not show.
    var hidden = 0
    var show: () -> Void = {}
    let clear: () -> Void
    @ViewBuilder let action: Action
    var body: some View {
        HStack(spacing: 8) {
            if count > 0 { ByteText(bytes).font(.system(size: 18, weight: .bold)) }
            Text(count == 0 ? "Nothing selected" : "\(count) selected").foregroundStyle(Look.now.dim).monospacedDigit()
            if hidden > 0 { Button("\(hidden) not shown") { show() }.buttonStyle(.plain).underline().help("Show every selected item") }
            Spacer()
            if count > 0 { Button("Clear") { clear() }.buttonStyle(.plain).foregroundStyle(Look.now.dim).padding(.trailing, 8) }
            action
        }
        .padding(.leading, 22).padding(.trailing, 10).frame(height: 54).glass(Capsule()).padding(.horizontal, 24).padding(.bottom, 18)
    }
}

/// Everything that can give space back, in one place.
struct ReclaimView: View {
    @Environment(AppModel.self) private var model
    #if DEMO
    @State private var open = Set((ProcessInfo.processInfo.environment["CLEANER_OPEN"] ?? "").split(separator: ",").compactMap { CategoryID(rawValue: String($0)) })
    #else
    @State private var open: Set<CategoryID> = []
    #endif
    /// In whole GB. Nil until the slider is moved.
    @State private var goal: Double?

    private var shown: [CategoryID] { CategoryID.allCases.filter { c in (model.reclaim == .all || c.part == model.reclaim) && model.items.contains { $0.category == c } } }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Header(title: "Reclaim") {}
            if model.reclaim != .files { need }
            HStack { Choice(value: $model.reclaim, options: Reclaim.allCases.map { ($0, $0.title) }); Spacer(minLength: 0) }.padding(.horizontal, 24).padding(.bottom, 12)
            if model.reclaim == .files { FilesView() } else { list }
        }
    }

    // MARK: I need this much

    @ViewBuilder private var need: some View {
        let most = (model.cleanable.filter { $0.category != .trash && !model.isBusy($0) }.reduce(0) { $0 + $1.bytes } / 1_000_000_000)
        if most >= 2 {
            let value = min(goal ?? 20, Double(most))
            HStack(spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("I need").foregroundStyle(Look.now.dim)
                    Text("\(Int(value)) GB").font(.system(size: 26, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                }
                .frame(width: 148, alignment: .leading).accessibilityHidden(true)
                Slider(value: Binding { value } set: { goal = $0.rounded() }, in: 1...Double(most)).tint(Look.now.accent[1])
                    .accessibilityLabel("Space needed").accessibilityValue("\(Int(value)) gigabytes")
                Button("Pick the safest first") { model.pick(goal: Int64(value) * 1_000_000_000) }.buttonStyle(PillButton()).disabled(model.scanning)
            }
            .padding(.leading, 18).padding(.trailing, 14).frame(height: 62).card(16).padding(.horizontal, 24).padding(.bottom, 12)
        }
    }

    private var list: some View {
        let chosen = model.chosen
        return ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(shown) { category in group(category).transition(.opacity.combined(with: .scale(scale: 0.97))) }
                if model.reclaim == .all, !model.files.isEmpty { filesLink }
                if model.reclaim == .developer { DeveloperList() }
                else if shown.isEmpty, model.files.isEmpty || model.reclaim != .all { Text(model.scanning ? "Looking for space…" : "Nothing left here.").foregroundStyle(Look.now.dim).padding(.top, 90) }
            }
            .padding(.horizontal, 24).padding(.bottom, 48)
        }
        .padding(.bottom, 44) // The list ends behind the middle of the floating bar.
        .overlay(alignment: .bottom) {
            FloatingBar(bytes: chosen.reduce(0) { $0 + $1.bytes }, count: chosen.count, hidden: chosen.filter { !shown.contains($0.category) }.count,
                        show: { withAnimation(Motion.move) { model.reclaim = .all } }, clear: { withAnimation(Motion.number) { model.selection = [] } }) {
                Button("Review and Clean") { model.review(chosen) }.buttonStyle(PillButton(primary: true)).disabled(chosen.isEmpty || model.scanning)
            }
        }
    }

    /// Own files are never mixed in with the rest, because they go to the Trash instead.
    private var filesLink: some View {
        Button { withAnimation(Motion.move) { model.reclaim = .files } } label: {
            HStack(spacing: 13) {
                Color.clear.frame(width: 20, height: 20)
                IconTile(symbol: "doc", color: Look.now.hues.pink)
                VStack(alignment: .leading, spacing: 2) { Text("Large files").font(.system(size: 14, weight: .semibold)); Text("Your own files. They go to the Trash, with Undo.").font(.system(size: 13)).foregroundStyle(Look.now.dim) }
                Spacer()
                ByteText(model.files.reduce(0) { $0 + $1.bytes }).font(.system(size: 14, weight: .semibold))
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Look.now.dim)
            }
            .padding(.horizontal, 15).frame(height: 62).contentShape(Rectangle())
        }
        .buttonStyle(.plain).card()
    }

    /// The largest category on show, which every size bar is measured against.
    private var top: Int64 { shown.map { model.items(in: $0).reduce(0) { $0 + $1.bytes } }.max() ?? 1 }

    private func group(_ category: CategoryID) -> some View {
        let items = model.items(in: category), expanded = open.contains(category), locked = !items.contains(where: \.isCleanable), bytes = items.reduce(0) { $0 + $1.bytes }
        return VStack(spacing: 0) {
            HStack(spacing: 13) {
                if locked { Color.clear.frame(width: 20, height: 20) } else {
                    Button { model.toggle(category) } label: { CheckMark(state: state(items)).padding(8).contentShape(Circle()) }
                        .buttonStyle(.plain).padding(-8).disabled(items.allSatisfy(model.isBusy))
                        .accessibilityLabel("Select \(category.title)").accessibilityValue(state(items) == .on ? "on" : state(items) == .some ? "mixed" : "off")
                }
                Button { FrameRate.boost(); withAnimation(Motion.move) { if expanded { open.remove(category) } else { open.insert(category) } } } label: {
                    HStack(spacing: 13) {
                        IconTile(symbol: category.symbol, color: category.color)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 10) {
                                Text(category.title).font(.system(size: 14, weight: .semibold))
                                Text(category.safety.word).font(.system(size: 12, weight: .medium)).foregroundStyle(category.safety.ink)
                            }
                            Text(category.explanation).font(.system(size: 13)).foregroundStyle(Look.now.dim).lineLimit(1).truncationMode(.tail).help(category.explanation)
                            SizeBar(bytes: bytes, top: top, color: category.color).padding(.top, 3)
                        }
                        ByteText(bytes).font(.system(size: 14, weight: .semibold)).frame(minWidth: 62, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Look.now.dim).rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint(expanded ? "Hides items" : "Shows items")
            }
            .frame(height: 62)
            if category == .docker, let command = model.commands.first(where: { $0.tool == "Docker" }) { CommandRow(command: command).padding(.leading, 33).padding(.bottom, 12) }
            if expanded {
                LazyVStack(spacing: 0) { ForEach(items) { if $0.removal == .trash { trashRow($0) } else { row($0, locked: locked) } } }.padding(.bottom, 8).transition(.opacity)
            }
        }
        .padding(.horizontal, 15).clipped().card()
    }

    private func row(_ item: CleanItem, locked: Bool) -> some View {
        let busy = model.isBusy(item)
        return Button { model.toggle(item) } label: {
            HStack(spacing: 12) {
                if !locked { CheckMark(state: model.selection.contains(item.id) ? .on : .off).opacity(busy ? 0.35 : 1) }
                if let app = AppIcon.owner(of: item) { AppIcon(path: app, size: 26) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).lineLimit(1)
                    Text(busy ? "Open now. Quit the app to clean this." : detail(item)).font(.system(size: 12)).foregroundStyle(Look.now.dim).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text(Format.bytes(item.bytes)).monospacedDigit().foregroundStyle(Look.now.dim)
            }
            .padding(.leading, 33).padding(.trailing, 24).frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(busy || locked)
        .accessibilityValue(model.selection.contains(item.id) ? "selected" : "not selected")
        .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) } }
    }

    /// Goes to the Trash on its own, so it has a button instead of a tick.
    private func trashRow(_ item: CleanItem) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1)
                Text(model.isBusy(item) ? "Open now. Quit the app to move this." : detail(item)).font(.system(size: 12)).foregroundStyle(Look.now.dim).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(Format.bytes(item.bytes)).monospacedDigit().foregroundStyle(Look.now.dim)
            Button("Move to Trash") { model.trashOldSettings(item) }.buttonStyle(PillButton()).disabled(model.isBusy(item) || model.changing || model.scanning).accessibilityLabel("Move \(item.name) to the Trash")
        }
        .padding(.leading, 33).frame(height: 50)
        .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) } }
    }

    private func detail(_ item: CleanItem) -> String { [item.note, item.path.replacingOccurrences(of: model.home, with: "~")].compactMap { $0 }.joined(separator: " · ") }

    private func state(_ items: [CleanItem]) -> CheckMark.State {
        let free = items.filter { !model.isBusy($0) }, count = free.filter { model.selection.contains($0.id) }.count
        return count == 0 ? .off : count == free.count ? .on : .some
    }
}

/// A command to copy. Cleaner never runs it.
struct CommandRow: View {
    let command: DevCommand
    @State private var copied = false
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(command.command).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                Text(command.loses).font(.system(size: 12)).foregroundStyle(Look.now.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command.command, forType: .string)
                copied = true
                Task { try? await Task.sleep(for: .seconds(2)); copied = false }
            }
            .buttonStyle(PillButton()).accessibilityLabel("Copy the \(command.tool) command")
        }
        .padding(.leading, 13).padding(.trailing, 9).padding(.vertical, 9).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
