import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Namespace private var pill

    var body: some View {
        ZStack {
            Backdrop(look: Look.now)
            WindowSetup().frame(width: 0, height: 0)
            HStack(spacing: 0) { sidebar; content }
                .disabled(covered).accessibilityHidden(covered)
            overlay
        }
        .themed()
        .ignoresSafeArea()
        .onAppear { model.start() }
        .onChange(of: model.tab, initial: true) { model.memory.watch(model.tab == .memory) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.recheckAccess() }
        #if DEMO
        .task { await Demo.play(model) }
        .environment(\._accessibilityReduceTransparency, Demo.solid).environment(\._colorSchemeContrast, Demo.contrast ? .increased : .standard)
        #endif
    }

    private var covered: Bool { model.sheet != nil || model.run != nil }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Tab.main) { item($0) }
            Spacer()
            item(.settings)
            VStack(alignment: .leading, spacing: 7) {
                Capsule().fill(.primary.opacity(0.14)).frame(height: 5).overlay {
                    Capsule().fill(Look.now.accent[0]).scaleEffect(x: CGFloat(model.used) / CGFloat(max(1, model.total)), anchor: .leading)
                }.clipShape(Capsule()).accessibilityHidden(true)
                HStack(spacing: 3) { ByteText(model.free); Text("free") }.font(.system(size: 12)).foregroundStyle(Look.now.dim)
            }
            .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4)
        }
        .padding(10).padding(.top, 44).frame(width: 190).frame(maxHeight: .infinity)
        .background(Look.now.sidebar, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay { Plate.rim(18) }.padding([.leading, .vertical], 8)
    }

    private func item(_ tab: Tab) -> some View {
        let on = model.tab == tab
        return Button { model.show(tab) } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.symbol).font(.system(size: 14, weight: on ? .semibold : .medium)).foregroundStyle(on ? Look.now.ink : tab.color).frame(width: 20)
                Text(tab.title).font(.system(size: 14, weight: on ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Look.now.ink : Look.now.dim).padding(.horizontal, 10).frame(height: 36)
            .background { if on {
                Plate.tab().matchedGeometryEffect(id: "pill", in: pill)
            } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
        .help(tab == .settings ? "⌘," : "⌘\((Tab.main.firstIndex(of: tab) ?? 0) + 1)")
    }

    private var content: some View {
        Pages(model: model, tab: model.tab)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { if let toast = model.toast { ToastView(toast: toast).padding(.bottom, 86).transition(.move(edge: .bottom).combined(with: .opacity)) } }
    }

    @ViewBuilder private var overlay: some View {
        if covered {
            Color.black.opacity(0.42).contentShape(Rectangle()).onTapGesture { if model.run == nil, model.uninstall?.stage != .working { model.dismiss() } }
                .transition(.opacity).accessibilityHidden(true)
            Group {
                if let run = model.run { RunSheet(run: run) }
                else if model.sheet == .auto { AutoSheet() }
                else if model.sheet == .confirm { ConfirmSheet() }
                else if model.sheet == .uninstall, let state = model.uninstall { UninstallSheet(state: state) }
                else if model.sheet == .system { SystemSheet() }
                else if model.sheet == .quit { QuitSheet() }
                else { AccessSheet() }
            }
            .padding(26).frame(width: 460).glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay { Plate.rim(26) }
            .transition(Motion.reduced ? .opacity : .opacity.combined(with: .offset(y: 26)))
        }
    }
}

/// Lets the desktop show through, and insets the close, minimise and zoom buttons so they sit inside the sidebar.
private struct WindowSetup: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}
    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar == nil else { return }
            window.toolbar = NSToolbar(identifier: "main")
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            window.isOpaque = false; window.backgroundColor = .clear
        }
    }
}

struct ToastView: View {
    @Environment(AppModel.self) private var model
    let toast: Toast
    var body: some View {
        HStack(spacing: 14) {
            Text(toast.text)
            if toast.undo { Button("Undo") { model.undoTrash() }.buttonStyle(PillButton()).keyboardShortcut("z") }
        }
        .padding(.leading, 18).padding(.trailing, toast.undo ? 7 : 18).frame(height: 48).glass(Capsule())
    }
}

struct Header<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack { Text(title).font(.system(size: 22, weight: .bold)).accessibilityAddTraits(.isHeader); Spacer(); trailing }
            .padding(.horizontal, 24).frame(height: 68)
    }
}
