#if DEMO
import AppKit
import SwiftUI

/// Test-only tour of the app, compiled out of the shipped build. Runs against the folder in CLEANER_HOME.
enum Demo {
    static func play(_ model: AppModel) async {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["CLEANER_SHOTS"], env["CLEANER_HOME"] != nil else { return }
        if let look = env["CLEANER_LOOK"] { NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
        var log: [String] = [], stamps: [CFTimeInterval] = []
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ name: String) async {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { return }
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(window.windowNumber)", "\(out)/\(name).png"]
            try? p.run()
            while p.isRunning { await wait(0.02) }
        }
        func measure(_ name: String, _ seconds: Double, _ act: () -> Void) async {
            stamps = []
            FrameRate.boost(seconds)
            await wait(0.05)
            stamps = []
            FrameRate.shared.onFrame = { stamps.append($0) }
            act()
            await wait(seconds - 0.1)
            FrameRate.shared.onFrame = nil
            let gaps = zip(stamps.dropFirst(), stamps).map { $0 - $1 }
            guard !gaps.isEmpty else { log.append("\(name): no frames"); return }
            let fps = Double(gaps.count) / gaps.reduce(0, +), late = gaps.filter { $0 > 0.0125 }.count
            log.append(String(format: "%@: %.1f fps, %d frames, %d late, worst %.1f ms", name, fps, gaps.count, late, gaps.max()! * 1000))
        }
        NSApp.activate(ignoringOtherApps: true)
        model.dismiss()
        while model.scanning { await wait(0.05) }
        await wait(1.2)
        log.append("items \(model.items.map { "\($0.category.rawValue):\($0.name)" }.sorted())")
        log.append("selected \(model.chosen.map(\.name).sorted())")
        log.append("files \(model.files.map(\.name))")
        await shot("overview")
        await measure("rescan", 1.6) { model.startScan() }
        while model.scanning { await wait(0.05) }
        await wait(1.2)
        await measure("tab change", 0.8) { model.show(.clean) }
        await shot("clean")
        await measure("tab to files", 0.8) { model.show(.files) }
        model.fileSelection = Set(model.files.prefix(1).map(\.id))
        await wait(0.5); await shot("files")
        if env["CLEANER_TRASH"] != nil {
            let name = model.files[0].path
            model.trashSelectedFiles(); await wait(1)
            log.append("trashed, gone: \(!FileManager.default.fileExists(atPath: name)) toast: \(model.toast?.text ?? "none")")
            await shot("toast")
            model.undoTrash(); await wait(1)
            log.append("undone, back: \(FileManager.default.fileExists(atPath: name)) files \(model.files.count)")
        }
        model.mapPath = ["Home"]
        await measure("tab to map", 0.8) { model.show(.map) }
        await shot("map")
        await measure("back to overview", 0.8) { model.show(.overview) }
        await measure("sheet", 0.8) { model.openAutoClean() }
        await shot("auto")
        let before = model.items.count
        model.dismiss(); await wait(0.6)
        // Real mouse events through the window, to prove the title bar area does not swallow clicks.
        func click(_ x: CGFloat, fromTop y: CGFloat) async {
            guard let w = NSApp.windows.first(where: { $0.isVisible }), let view = w.contentView else { return }
            let point = NSPoint(x: x < 0 ? view.bounds.width + x : x, y: view.bounds.height - y)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                await wait(0.06)
            }
            await wait(0.4)
        }
        await click(80, fromTop: 119); log.append("click sidebar: \(model.tab.rawValue)")
        await click(80, fromTop: 80); log.append("click overview: \(model.tab.rawValue)")
        let scans = model.treeVersion
        await click(-60, fromTop: 34); while model.scanning { await wait(0.05) }
        log.append("click rescan worked: \(model.treeVersion > scans)")
        await wait(0.8)
        await click(-110, fromTop: 612); log.append("click auto clean: \(model.sheet == .auto)")
        await wait(0.3)
        await measure("cleaning", 1.4) { model.clean(model.safeItems.filter { model.autoCategories.contains($0.category) }) }
        await shot("cleaning")
        while model.run?.finished == false { await wait(0.05) }
        await wait(1); await shot("cleaned")
        log.append("cleaned \(before - model.items.count) items, removed \(model.run?.removed ?? 0), problems \(model.run?.problems ?? []), left \(model.items.map(\.name))")
        model.dismiss(); await wait(0.8)
        model.present(.access); await wait(0.8); await shot("access")
        try? log.joined(separator: "\n").write(toFile: out + "/log.txt", atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
