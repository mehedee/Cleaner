import SwiftUI

/// What Cleaner did since it was opened, on the Overview page.
struct RecentActivity: View {
    @Environment(AppModel.self) private var model
    @State private var open: Set<UUID> = []
    @State private var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent activity").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(summary).font(.system(size: 12)).foregroundStyle(Look.now.dim).padding(.top, 2).padding(.bottom, 6).fixedSize(horizontal: false, vertical: true)
            ForEach(all ? model.activity : Array(model.activity.prefix(4))) { row($0).transition(.opacity) }
            if model.activity.count > 4 { Button(all ? "Show less" : "Show all \(model.activity.count)") { withAnimation(Motion.move) { all.toggle() } }.buttonStyle(.plain).foregroundStyle(Look.now.dim).font(.system(size: 13)).padding(.top, 8) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(18).card(18)
    }

    private var summary: String {
        guard !model.activity.isEmpty else { return "Anything Cleaner removes, moves or puts back is listed here until you close it." }
        let trash = model.trashedBytes
        return "\(Format.bytes(model.freed)) freed." + (trash > 0 ? " \(Format.bytes(trash)) waits in the Trash and still takes up space." : "")
    }

    private func word(_ kind: Activity.Kind) -> String { switch kind { case .cleaned: "Cleaned"; case .trashed: "Moved to the Trash"; case .restored: "Put back"; case .quit: "Quit" } }

    private func row(_ entry: Activity) -> some View {
        let undo = entry.move.flatMap { id in model.moves.first { $0.id == id } }, expanded = open.contains(entry.id)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(undo == nil && entry.note != nil ? entry.note! : "\(word(entry.kind)) at \(entry.date.formatted(date: .omitted, time: .shortened))").font(.system(size: 12)).foregroundStyle(Look.now.dim).fixedSize(horizontal: false, vertical: true)
                    if !entry.skipped.isEmpty {
                        Button("\(entry.skipped.count) left alone") { withAnimation(Motion.move) { if expanded { open.remove(entry.id) } else { open.insert(entry.id) } } }.buttonStyle(.plain).font(.system(size: 12)).underline()
                    }
                }
                Spacer(minLength: 0)
                if entry.bytes > 0 { Text(Format.bytes(entry.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit() }
                if let undo { Button("Undo") { model.undoTrash(undo.id) }.buttonStyle(PillButton()).disabled(model.changing || model.scanning).accessibilityLabel("Put back \(entry.title)") }
            }
            if expanded { ForEach(entry.skipped, id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(Look.now.dim).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } }
        }
        .padding(.vertical, 7)
    }
}
