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
            Text(count == 0 ? "Nothing selected" : "\(count) selected").foregroundStyle(.secondary).monospacedDigit()
            if hidden > 0 { Button("\(hidden) not shown") { show() }.buttonStyle(.plain).foregroundStyle(Color.amber).help("Show every selected item") }
            Spacer()
            if count > 0 { Button("Clear") { clear() }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 8) }
            action
        }
        .padding(.leading, 22).padding(.trailing, 10).frame(height: 54).glass(Capsule()).padding(.horizontal, 24).padding(.bottom, 18)
    }
}

struct CleanView: View {
    @Environment(AppModel.self) private var model
    @State private var open: Set<CategoryID> = []

    private var shown: [CategoryID] { CategoryID.allCases.filter { c in (model.cleanLevel == nil || c.safety == model.cleanLevel) && model.items.contains { $0.category == c } } }

    var body: some View {
        @Bindable var model = model
        let chosen = model.chosen
        VStack(spacing: 0) {
            Header(title: "Clean Up") { Choice(value: $model.cleanLevel, options: [(nil, "All"), (.safe, "Safe"), (.review, "Review")]) }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(shown) { category in group(category).transition(.opacity.combined(with: .scale(scale: 0.97))) }
                    if shown.isEmpty { Text(model.scanning ? "Looking for space…" : "Nothing left here.").foregroundStyle(.secondary).padding(.top, 90) }
                }
                .padding(.horizontal, 24).padding(.bottom, 48)
            }
            .padding(.bottom, 44) // The list ends behind the middle of the floating bar.
            .overlay(alignment: .bottom) {
                FloatingBar(bytes: chosen.reduce(0) { $0 + $1.bytes }, count: chosen.count, hidden: model.cleanLevel == nil ? 0 : chosen.filter { $0.category.safety != model.cleanLevel }.count,
                            show: { withAnimation(Motion.move) { model.cleanLevel = nil } }, clear: { withAnimation(Motion.number) { model.selection = [] } }) {
                    Button("Review and Clean") { model.review(chosen) }.buttonStyle(PillButton(primary: true)).disabled(chosen.isEmpty || model.scanning)
                }
            }
        }
    }

    private func group(_ category: CategoryID) -> some View {
        let items = model.items(in: category), expanded = open.contains(category), locked = category.safety == .locked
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
                                HStack(spacing: 5) { Circle().fill(dot(category)).frame(width: 7, height: 7); Text(word(category)).font(.system(size: 12)).foregroundStyle(.secondary) }
                            }
                            Text(category.explanation).font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ByteText(items.reduce(0) { $0 + $1.bytes }).font(.system(size: 14, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary).rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint(expanded ? "Hides items" : "Shows items")
            }
            .frame(height: 62)
            if expanded {
                LazyVStack(spacing: 0) { ForEach(items) { row($0, locked: locked) } }.padding(.bottom, 8).transition(.opacity)
            }
        }
        .padding(.horizontal, 15).clipped().card()
    }

    private func row(_ item: CleanItem, locked: Bool) -> some View {
        let busy = model.isBusy(item)
        return Button { model.toggle(item) } label: {
            HStack(spacing: 12) {
                if !locked { CheckMark(state: model.selection.contains(item.id) ? .on : .off).opacity(busy ? 0.35 : 1) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).lineLimit(1)
                    Text(busy ? "Open now. Quit the app to clean this." : item.path.replacingOccurrences(of: model.home, with: "~")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text(Format.bytes(item.bytes)).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.leading, 33).padding(.trailing, 24).frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(busy || locked)
        .accessibilityValue(model.selection.contains(item.id) ? "selected" : "not selected")
        .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) } }
    }

    private func state(_ items: [CleanItem]) -> CheckMark.State {
        let free = items.filter { !model.isBusy($0) }, count = free.filter { model.selection.contains($0.id) }.count
        return count == 0 ? .off : count == free.count ? .on : .some
    }
    private func word(_ c: CategoryID) -> String { switch c.safety { case .safe: "Safe"; case .review: "Review"; case .locked: "Protected" } }
    private func dot(_ c: CategoryID) -> Color { switch c.safety { case .safe: .mint1; case .review: .amber; case .locked: .slate } }
}
