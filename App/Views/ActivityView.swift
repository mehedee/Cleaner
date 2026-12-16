import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var open: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Activity") { Text("Since you opened Cleaner").font(.system(size: 12)).foregroundStyle(.secondary) }
            HStack(spacing: 10) {
                tile("Freed", model.freed, "Removed for good")
                tile("Waiting in the Trash", model.trashedBytes, model.moves.isEmpty ? "Nothing to undo" : "Still takes up space until you empty the Trash")
            }
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24).padding(.bottom, 14)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.activity) { row($0).transition(.opacity.combined(with: .offset(y: -14))) }
                    if model.activity.isEmpty { Text("Anything Cleaner removes, moves or puts back is listed here.").foregroundStyle(.secondary).padding(.top, 70) }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
    }

    private func tile(_ title: String, _ bytes: Int64, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            ByteText(bytes).font(.system(size: 30, weight: .bold)).tracking(-0.5).foregroundStyle(Look.now.headline)
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(18).card(18).accessibilityElement(children: .combine)
    }

    private func face(_ kind: Activity.Kind) -> (String, Color, String) {
        switch kind {
        case .cleaned: ("sparkles", .mint1, "Cleaned"); case .trashed: ("trash.fill", .slate, "Moved to the Trash")
        case .restored: ("arrow.uturn.backward", .sky, "Put back"); case .quit: ("memorychip", .indigo1, "Quit")
        }
    }

    private func row(_ entry: Activity) -> some View {
        let face = face(entry.kind), undo = entry.move.flatMap { id in model.moves.first { $0.id == id } }, expanded = open.contains(entry.id)
        return VStack(spacing: 0) {
            HStack(spacing: 13) {
                IconTile(symbol: face.0, color: face.1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        Text("\(face.2) at \(entry.date.formatted(date: .omitted, time: .shortened))")
                        if !entry.skipped.isEmpty {
                            Button("· \(entry.skipped.count) left alone") { withAnimation(Motion.move) { if expanded { open.remove(entry.id) } else { open.insert(entry.id) } } }.buttonStyle(.plain).foregroundStyle(Color.amber)
                        }
                    }
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer()
                if entry.bytes > 0 { Text(Format.bytes(entry.bytes)).font(.system(size: 14, weight: .semibold)).monospacedDigit() }
                if let undo { Button("Undo") { model.undoTrash(undo.id) }.buttonStyle(PillButton()).disabled(model.changing || model.scanning).accessibilityLabel("Put back \(entry.title)") }
            }
            .frame(height: 62)
            if expanded {
                VStack(alignment: .leading, spacing: 6) { ForEach(entry.skipped, id: \.self) { Text($0).font(.system(size: 13)).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) } }
                    .padding(.leading, 47).padding(.bottom, 14).transition(.opacity)
            }
        }
        .padding(.horizontal, 15).clipped().card()
    }
}
