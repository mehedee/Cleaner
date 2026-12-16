import SwiftUI

@main
struct CleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Cleaner", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 980, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) { Button("Settings…") { model.show(.settings) }.keyboardShortcut(",") }
            CommandMenu("View Section") {
                ForEach(Array(Tab.main.enumerated()), id: \.element) { index, tab in
                    Button(tab.title) { model.show(tab) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
            CommandMenu("Clean") {
                Button(model.scanning ? "Stop Scan" : "Rescan") { model.toggleScan() }.keyboardShortcut("r").disabled(model.run != nil)
                Button("Auto Clean…") { model.openAutoClean() }.keyboardShortcut("k").disabled(!model.canAutoClean)
                Button("Undo Last Move to Trash") { model.undoTrash() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(model.moves.isEmpty || model.run != nil || model.sheet != nil || model.scanning)
                Divider()
                Button("Full Disk Access…") { model.present(.access) }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { Settings.shared.begin() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
