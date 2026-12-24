import AppKit
import SwiftUI

/// Holds the screens. Only the visible one is live, and Core Animation moves them,
/// so a switch stays at the display's full rate even while the app is busy.
struct Pages: NSViewRepresentable {
    let model: AppModel
    let tab: Tab

    func makeNSView(context: Context) -> Container { Container(model: model, tab: tab) }
    func updateNSView(_ view: Container, context: Context) { view.show(tab) }
    /// Fills whatever space is offered. Without this, macOS measures every screen on every frame.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Container, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }

    private struct Page: View {
        let tab: Tab
        @Environment(AppModel.self) private var model
        var body: some View {
            Group {
                switch tab {
                case .overview: OverviewView()
                case .reclaim: ReclaimView()
                case .apps: AppsView()
                case .map: MapView()
                case .memory: MemoryView()
                case .settings: SettingsView()
                }
            }
            .themed()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(model.sheet == nil && model.run == nil)
            // Nothing behind the cleaning window needs to animate.
            .transaction { if model.run != nil { $0.animation = nil } }
            #if DEMO
            .environment(\._accessibilityReduceTransparency, Demo.solid).environment(\._colorSchemeContrast, Demo.contrast ? .increased : .standard)
            #endif
        }
    }

    final class Container: NSView {
        private var hosts: [Tab: NSView] = [:]
        private var current: Tab

        init(model: AppModel, tab: Tab) {
            current = tab
            super.init(frame: .zero)
            wantsLayer = true
            for item in Tab.allCases {
                let host = NSHostingView(rootView: Page(tab: item).environment(model))
                host.sizingOptions = []
                host.safeAreaRegions = []
                host.autoresizingMask = [.width, .height]
                host.wantsLayer = true
                host.isHidden = item != tab
                addSubview(host)
                hosts[item] = host
            }
        }
        required init?(coder: NSCoder) { fatalError("Not used") }
        override var isFlipped: Bool { true }

        func show(_ tab: Tab) {
            guard tab != current, let old = hosts[current], let new = hosts[tab] else { return }
            current = tab
            new.frame = bounds
            new.isHidden = false
            for (key, host) in hosts where key != tab && host !== old { host.isHidden = true }
            guard !Motion.reduced else { old.isHidden = true; return }
            new.layoutSubtreeIfNeeded()

            let rate = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            let rise = CASpringAnimation(perceptualDuration: 0.42, bounce: 0.06)
            rise.keyPath = "transform.translation.y"
            rise.fromValue = 18; rise.toValue = 0; rise.preferredFrameRateRange = rate
            rise.duration = rise.settlingDuration
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0; appear.toValue = 1; appear.duration = 0.2; appear.preferredFrameRateRange = rate
            let leave = CABasicAnimation(keyPath: "opacity")
            leave.fromValue = 1; leave.toValue = 0; leave.duration = 0.13; leave.preferredFrameRateRange = rate
            leave.fillMode = .forwards; leave.isRemovedOnCompletion = false
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    if self.map({ $0.hosts[$0.current] !== old }) ?? true { old.isHidden = true }
                    old.layer?.removeAnimation(forKey: "leave")
                }
            }
            old.layer?.add(leave, forKey: "leave")
            CATransaction.commit()
            new.layer?.removeAnimation(forKey: "leave")
            new.layer?.add(rise, forKey: "rise")
            new.layer?.add(appear, forKey: "appear")
        }
    }
}
