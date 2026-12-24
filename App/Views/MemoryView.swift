import AppKit
import CleanerCore
import SwiftUI

struct MemoryView: View {
    @Environment(AppModel.self) private var model
    @State private var open: Set<String> = []
    @State private var hover: String?
    private var memory: MemoryModel { model.memory }

    private var parts: [(String, Int64, Color)] {
        guard let now = memory.now else { return [] }
        return [("Apps", now.app, .shade(0)), ("System", now.wired, .shade(1)), ("Compressed", now.compressed, .shade(2)), ("Cached files", now.cached, .shade(3)), ("Free", now.free, Look.now.raised)]
    }

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Memory") { if let now = memory.now { Text("\(Format.memory(now.total)) installed").font(.system(size: 12)).foregroundStyle(Look.now.dim) } }
            if let now = memory.now { summary(now).padding(.horizontal, 24).padding(.bottom, 12) }
            ScrollView {
                LazyVStack(spacing: 8) {
                    if let result = memory.result { outcome(result) }
                    ForEach(memory.apps) { row($0) }
                    if memory.now == nil { ProgressView().padding(.top, 90) } else { background }
                }
                .padding(.horizontal, 24).padding(.bottom, 48)
            }
            .padding(.bottom, 44)
            .overlay(alignment: .bottom) { bar }
        }
    }

    // MARK: Summary

    private func summary(_ now: MemorySample) -> some View {
        let (title, color) = now.pressure == .normal ? ("Memory is fine", Look.now.dim) : now.pressure == .warning ? ("Memory is tight", .alert) : ("Memory is very tight", .alert)
        return VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 9) { Circle().fill(color).frame(width: 10, height: 10); Text(title).font(.system(size: 21, weight: .bold)) }
                    Text(now.pressure == .normal ? "Little free memory is normal. macOS uses the rest to make things faster." : "Quitting a large app you do not need right now will help.").font(.system(size: 13)).foregroundStyle(Look.now.dim)
                }
                Spacer(minLength: 12)
                Spark(values: memory.history, color: color).frame(width: 150, height: 42).accessibilityHidden(true)
            }
            GlassBar(parts: parts.enumerated().map { .init(id: $0.offset, color: $0.element.2, fraction: Double($0.element.1) / Double(max(1, now.total))) }, radius: 12, inset: 4).frame(height: 34).accessibilityHidden(true)
            HStack(spacing: 18) {
                ForEach(parts, id: \.0) { name, bytes, color in
                    HStack(spacing: 6) { Circle().fill(color).frame(width: 7, height: 7); Text(name).foregroundStyle(Look.now.dim); Text(Format.memory(bytes)).monospacedDigit().fontWeight(.medium) }.accessibilityElement(children: .combine).fixedSize()
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 12)).lineLimit(1)
            Text(swap(now)).font(.system(size: 12)).foregroundStyle(Look.now.dim).monospacedDigit()
        }
        .padding(18).card(18)
    }

    private func swap(_ now: MemorySample) -> String {
        guard now.swapUsed > 0 else { return "Nothing has been moved to disk." }
        let rate = memory.swapRate >= 50_000 ? "writing \(Format.bytes(memory.swapRate)) a second" : "not writing now"
        return "Swap on disk \(Format.memory(now.swapUsed)), \(rate). It shrinks by itself over time."
    }

    private func outcome(_ result: MemoryModel.Result) -> some View {
        let gained = MemoryModel.free(result.after) - MemoryModel.free(result.before)
        func line(_ name: String, _ a: Int64, _ b: Int64) -> some View {
            VStack(alignment: .leading, spacing: 2) { Text(name).font(.system(size: 12)).foregroundStyle(Look.now.dim); HStack(spacing: 5) { Text(Format.memory(a)).foregroundStyle(Look.now.dim); Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Look.now.dim); Text(Format.memory(b)).fontWeight(.semibold) }.monospacedDigit() }
                .accessibilityElement(children: .combine)
        }
        return HStack(spacing: 24) {
            Text(gained > 100 << 20 ? "\(Format.memory(gained)) more available" : "Little changed. macOS had already moved most of it out of the way.").font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            line("Available", MemoryModel.free(result.before), MemoryModel.free(result.after)); line("Compressed", result.before.compressed, result.after.compressed); line("Swap", result.before.swapUsed, result.after.swapUsed)
            Button { memory.clearResult() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(Look.now.dim).accessibilityLabel("Close")
        }
        .padding(.horizontal, 18).frame(minHeight: 62).card(raised: true).transition(.opacity)
    }

    // MARK: Apps

    private func row(_ app: MemoryApp) -> some View {
        let on = memory.picked.contains(app.id), expanded = open.contains(app.group.id), top = max(1, memory.apps.first?.group.bytes ?? 1)
        return VStack(spacing: 0) {
            HStack(spacing: 13) {
                Button { if memory.picked.remove(app.id) == nil { memory.picked.insert(app.id) } } label: { CheckMark(state: on ? .on : .off).padding(8).contentShape(Circle()) }
                    .buttonStyle(.plain).padding(-8).disabled(memory.working).accessibilityLabel("Select \(app.group.name)").accessibilityValue(on ? "selected" : "not selected")
                Button { FrameRate.boost(); withAnimation(Motion.move) { if expanded { open.remove(app.group.id) } else { open.insert(app.group.id) } } } label: {
                    HStack(spacing: 13) {
                        AppIcon(path: app.group.id, size: 32)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) { Text(app.group.name).font(.system(size: 14, weight: .semibold)).lineLimit(1); Text(note(app)).font(.system(size: 12)).foregroundStyle(Look.now.dim).lineLimit(1) }
                            GeometryReader { space in Capsule().fill(.primary.opacity(0.08)).overlay(alignment: .leading) { Capsule().fill(Color.shade(0)).frame(width: max(4, space.size.width * CGFloat(app.group.bytes) / CGFloat(top))) } }.frame(height: 4)
                        }
                        Text(Format.memory(app.group.bytes)).font(.system(size: 14, weight: .semibold)).monospacedDigit().frame(minWidth: 62, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Look.now.dim).rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint(expanded ? "Hides its processes" : "Shows its processes")
            }
            .frame(height: 56)
            if expanded { details(app.group.parts.map { ($0.name, $0.bytes, $0.count) }) }
        }
        .padding(.horizontal, 15).clipped().card(raised: hover == app.id).onHover { hover = $0 ? app.id : (hover == app.id ? nil : hover) }
    }

    private func note(_ app: MemoryApp) -> String {
        switch memory.closing[app.id] {
        case .asked: return "Asked to quit…"
        case .stillOpen: return "Still open. It may be asking you to save."
        case .changed: return "Changed since you picked it, so it was left alone."
        default: return (app.group.count == 1 ? "1 process" : "\(app.group.count) processes") + (app.hosts ? ", some run commands" : "")
        }
    }

    private func details(_ parts: [(name: String, bytes: Int64, count: Int)]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(parts.prefix(12).enumerated()), id: \.offset) { _, part in
                HStack { Text(part.name).lineLimit(1).truncationMode(.middle); if part.count > 1 { Text("× \(part.count)").foregroundStyle(Look.now.dim) }; Spacer(); Text(Format.memory(part.bytes)).monospacedDigit().foregroundStyle(Look.now.dim) }
                    .font(.system(size: 13)).frame(height: 28)
            }
            if parts.count > 12 { Text("and \(parts.count - 12) more").font(.system(size: 12)).foregroundStyle(Look.now.dim).frame(maxWidth: .infinity, alignment: .leading).frame(height: 26) }
        }
        .padding(.leading, 78).padding(.trailing, 24).padding(.bottom, 10).transition(.opacity)
    }

    private var background: some View {
        let expanded = open.contains("background")
        return VStack(spacing: 0) {
            Button { FrameRate.boost(); withAnimation(Motion.move) { if expanded { open.remove("background") } else { open.insert("background") } } } label: {
                HStack(spacing: 13) {
                    IconTile(symbol: "cpu", size: 32)
                    VStack(alignment: .leading, spacing: 2) { Text("macOS and background programs").font(.system(size: 14, weight: .semibold)); Text("\(memory.others.reduce(0) { $0 + $1.count }) processes. Cleaner does not quit these.").font(.system(size: 12)).foregroundStyle(Look.now.dim) }
                    Spacer(); Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Look.now.dim).rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .frame(height: 56).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded { details(memory.others.map { ($0.name, $0.bytes, $0.count) }) }
            Text("Sizes include compressed memory, so they can add up to more than your Mac has. macOS does not let Cleaner measure \(memory.hidden) of its own processes.")
                .font(.system(size: 12)).foregroundStyle(Look.now.dim).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
        }
        .padding(.horizontal, 15).clipped().card()
    }

    private var bar: some View {
        let chosen = memory.chosen
        return HStack(spacing: 8) {
            if memory.working { ProgressView().controlSize(.small); Text("Waiting for apps to close…").foregroundStyle(Look.now.dim) }
            else {
                Text(chosen.isEmpty ? "Tick apps you do not need now" : "Up to \(Format.memory(chosen.reduce(0) { $0 + $1.group.bytes }))").font(.system(size: chosen.isEmpty ? 14 : 18, weight: chosen.isEmpty ? .regular : .bold)).foregroundStyle(chosen.isEmpty ? Look.now.dim : Look.now.ink)
                if !chosen.isEmpty { Text("\(chosen.count) selected").foregroundStyle(Look.now.dim) }
            }
            Spacer()
            if !chosen.isEmpty, !memory.working { Button("Clear") { memory.picked = [] }.buttonStyle(.plain).foregroundStyle(Look.now.dim).padding(.trailing, 8) }
            Button("Quit…") { if memory.prepare() { model.present(.quit) } }.buttonStyle(PillButton(primary: true)).disabled(chosen.isEmpty || memory.working)
        }
        .padding(.leading, 22).padding(.trailing, 10).frame(height: 54).glass(Capsule()).padding(.horizontal, 24).padding(.bottom, 18)
    }
}

/// Memory in use over the last minute or so. The whole height is all of the Mac's memory.
private struct Spark: View {
    let values: [Double], color: Color
    var body: some View {
        Canvas { context, size in
            guard values.count > 3 else { return }
            let step = size.width / CGFloat(MemoryModel.points - 1), start = size.width - step * CGFloat(values.count - 1)
            var line = Path()
            for (i, value) in values.enumerated() {
                let point = CGPoint(x: start + CGFloat(i) * step, y: 2 + (size.height - 4) * (1 - CGFloat(min(1, max(0, value)))))
                i == 0 ? line.move(to: point) : line.addLine(to: point)
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height)); area.addLine(to: CGPoint(x: start, y: size.height)); area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.32), color.opacity(0.02)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
        }
    }
}

struct QuitSheet: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let list = model.memory.quitList, hosts = list.filter(\.hosts)
        VStack(spacing: 16) {
            SheetTitle(title: list.count == 1 ? "Quit \(list[0].group.name)?" : "Quit \(list.count) apps?", detail: "This can free up to \(Format.memory(list.reduce(0) { $0 + $1.group.bytes })). Apps with unsaved work will ask you first. Cleaner never forces an app to close.")
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(list) { app in HStack(spacing: 12) { AppIcon(path: app.group.id, size: 28); Text(app.group.name); Spacer(); Text(Format.memory(app.group.bytes)).monospacedDigit().foregroundStyle(Look.now.dim) }.frame(height: 42) }
                }
                .padding(.trailing, 10)
            }
            .frame(height: min(252, CGFloat(list.count) * 42)).scrollBounceBehavior(.basedOnSize)
            if !hosts.isEmpty {
                Label("\(hosts.map(\.group.name).formatted(.list(type: .and))) \(hosts.count == 1 ? "is" : "are") running commands or servers. Those stop too.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13)).foregroundStyle(Color.alert).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { model.dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                Button("Quit") { model.dismiss(); model.memory.quit { model.log($0) } }.buttonStyle(PillButton(primary: true))
            }
        }
    }
}
