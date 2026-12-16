import CleanerCore
import SwiftUI

private struct SheetTitle: View {
    let title: String, detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 21, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AutoSheet: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let safe = model.safeItems, picked = safe.filter { model.autoCategories.contains($0.category) }, bytes = picked.reduce(0) { $0 + $1.bytes }
        VStack(spacing: 16) {
            SheetTitle(title: "Auto Clean", detail: "Only items that apps can rebuild. They are removed right away and skip the Trash.")
            VStack(spacing: 0) {
                ForEach(CategoryID.allCases.filter { c in safe.contains { $0.category == c } }) { category in
                    HStack(spacing: 13) {
                        IconTile(symbol: category.symbol, color: category.color)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(category.title).font(.system(size: 14, weight: .semibold))
                            Text(Format.bytes(safe.filter { $0.category == category }.reduce(0) { $0 + $1.bytes })).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        Toggle(category.title, isOn: Binding { model.autoCategories.contains(category) } set: { on in
                            withAnimation(Motion.number) { if on { model.autoCategories.insert(category) } else { model.autoCategories.remove(category) } }
                        }).toggleStyle(.switch).labelsHidden().tint(.action)
                    }
                    .frame(height: 56)
                    Divider().opacity(0.5)
                }
            }
            if model.items.contains(where: { $0.category.safety == .safe && model.isBusy($0) }) {
                Label("Data from apps that are open now is left alone.", systemImage: "info.circle").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { model.dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                Button { model.clean(picked) } label: { HStack(spacing: 4) { Text("Clean"); ByteText(bytes) } }
                    .buttonStyle(PillButton(primary: true)).keyboardShortcut(.defaultAction).disabled(picked.isEmpty)
            }
        }
    }
}

struct ConfirmSheet: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let list = model.confirmList, review = list.contains { $0.category.safety == .review }
        VStack(spacing: 16) {
            SheetTitle(title: "Clean \(list.count) \(list.count == 1 ? "item" : "items")?",
                       detail: review ? "This includes items marked Review. Removing them is permanent." : "Apps can rebuild all of these. They skip the Trash.")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list) { item in
                        HStack(spacing: 13) {
                            IconTile(symbol: item.category.symbol, color: item.category.color, size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).lineLimit(1).truncationMode(.middle)
                                Text(item.category.title + (item.category.safety == .review ? ", review" : "")).font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(Format.bytes(item.bytes)).monospacedDigit()
                        }
                        .frame(height: 46).help(item.path)
                    }
                }
                .padding(.trailing, 10)
            }
            .frame(height: min(290, CGFloat(list.count) * 46))
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { model.dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                let go = Button("Clean \(Format.bytes(list.reduce(0) { $0 + $1.bytes }))") { model.clean(list) }.buttonStyle(PillButton(primary: true)).disabled(list.isEmpty)
                // Return never triggers a permanent removal of reviewed items by accident.
                if review { go } else { go.keyboardShortcut(.defaultAction) }
            }
        }
    }
}

struct RunSheet: View {
    @Environment(AppModel.self) private var model
    let run: CleanRun
    @State private var stopping = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(run.finished ? (run.removed > 0 ? "Removed" : "Nothing was removed") : "Cleaning").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                ByteText(run.removed).font(.system(size: 52, weight: .bold)).tracking(-1.5)
            }
            GlassBar(parts: run.groups.map { .init(id: CategoryID.allCases.firstIndex(of: $0.id)!, color: $0.id.color, fraction: Double(max(0, $0.left)) / Double(max(1, run.total))) }, radius: 14, inset: 5)
            .frame(height: 44).accessibilityHidden(true)
            VStack(spacing: 0) {
                ForEach(run.groups) { group in
                    HStack(spacing: 13) {
                        IconTile(symbol: group.id.symbol, color: group.id.color, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(group.id.title).font(.system(size: 14, weight: .semibold))
                            Text(group.note).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        switch group.status {
                        case .waiting: Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 2).frame(width: 20, height: 20)
                        case .working: ProgressView().controlSize(.small)
                        case .done: Image(systemName: group.left > 0 ? "exclamationmark.circle.fill" : "checkmark.circle.fill").font(.system(size: 19)).foregroundStyle(group.left > 0 ? Color.amber : .mint1).transition(.scale.combined(with: .opacity))
                        }
                    }
                    .frame(height: 50)
                }
            }
            if run.finished, !run.problems.isEmpty {
                Text("\(run.problems.count) \(run.problems.count == 1 ? "item was" : "items were") left in place. \(run.problems[0]).").font(.system(size: 13)).foregroundStyle(.secondary).help(run.problems.joined(separator: "\n"))
            }
            HStack {
                if run.finished { HStack(spacing: 4) { if run.stopped { Text("Stopped early.") }; ByteText(model.free); Text("free now.") }.foregroundStyle(.secondary) }
                Spacer()
                if run.finished { Button("Done") { model.dismiss(); if model.tab != .map { model.show(.overview) } }.buttonStyle(PillButton(primary: true)).keyboardShortcut(.defaultAction) }
                else { Button(stopping ? "Stopping" : "Stop") { stopping = true; model.stopCleaning() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction).disabled(stopping) }
            }
        }
    }
}

struct AccessSheet: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 18) {
            IconTile(symbol: "lock.open.fill", color: .action, size: 52)
            VStack(spacing: 8) {
                Text(model.fullAccess ? "Full Disk Access is on" : "See your whole disk").font(.system(size: 21, weight: .bold))
                Text(model.fullAccess ? "Cleaner can measure every folder in your account." : "macOS protects Documents, Downloads, the Trash and app data. Turn on Full Disk Access so Cleaner can measure them. Nothing leaves your Mac.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if !model.fullAccess {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(["Choose Open Settings below.", "In the Privacy & Security list, click Full Disk Access.", "Switch on Cleaner. Not listed? Click + and pick it from Applications.", "Come back here and choose Reopen Cleaner."].enumerated()), id: \.offset) { i, text in
                        HStack(spacing: 10) { Text("\(i + 1)").font(.system(size: 12, weight: .bold)).frame(width: 22, height: 22).background(.primary.opacity(0.12), in: Circle()); Text(text).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            HStack(spacing: 8) {
                Button(model.fullAccess ? "Done" : "Not Now") { model.dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                if !model.fullAccess {
                    Button("Reopen Cleaner") { model.relaunch() }.buttonStyle(PillButton())
                    Button("Open Settings") { model.openAccessSettings() }.buttonStyle(PillButton(primary: true)).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}
