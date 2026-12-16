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
        func there(_ path: String) -> Bool { FileManager.default.fileExists(atPath: model.home + "/" + path) }
        func settled() async { await wait(0.3); while model.uninstall?.stage == .working || model.loadingApps { await wait(0.05) }; await wait(0.8) }
        func uninstall() async {
            let data = "Library/Application Support/test.cleaner.sketchpad", prefs = "Library/Preferences/test.cleaner.sketchpad.plist", cache = "Library/Caches/test.cleaner.sketchpad", app = "Applications/Sketchpad.app"
            guard let pad = model.apps.first(where: { $0.name == "Sketchpad" }) else { log.append("uninstall: fixture missing"); return }
            await measure("uninstall sheet", 0.8) { model.openUninstall(pad) }
            await wait(0.4); await shot("uninstall-keep")
            log.append("keep: picked \(model.uninstall!.chosen.map(\.kind.rawValue).sorted())")
            model.startUninstall(); await settled()
            log.append("after keep: app \(there(app)) cache \(there(cache)) data \(there(data)) settings \(there(prefs)) toast \(model.toast?.text ?? "none") problems \(model.uninstall?.problems ?? [])")
            await shot("uninstalled")
            model.undoTrash(); await settled()
            log.append("after undo: app \(there(app)) cache \(there(cache))")
            if let again = model.apps.first(where: { $0.name == "Sketchpad" }) {
                model.openUninstall(again); await wait(0.7); model.keepData(false); await wait(0.9); await shot("uninstall-all")
                log.append("all: unsure left out \(model.uninstall!.footprint!.items.filter { !$0.certain }.allSatisfy { !model.uninstall!.picked.contains($0.id) })")
                model.startUninstall(); await settled()
                log.append("after all: app \(there(app)) cache \(there(cache)) data \(there(data)) settings \(there(prefs)) other app's data \(there("Library/Application Support/App/store"))")
                model.undoTrash(); await settled()
                log.append("after undo: app \(there(app)) data \(there(data)) settings \(there(prefs)) undo steps left \(model.moves.count)")
            }
            // A running app has to be closed first.
            let path = model.home + "/" + app + "/Contents/MacOS/run", busy = Process()
            busy.executableURL = URL(fileURLWithPath: path); busy.arguments = ["60"]
            try? busy.run(); await wait(0.3)
            if let again = model.apps.first(where: { $0.name == "Sketchpad" }) {
                model.openUninstall(again); await wait(0.8); model.startUninstall(); await wait(0.4)
                log.append("while running: blocked \(model.uninstall!.isOpen && there(app))"); await shot("uninstall-open")
            }
            busy.terminate(); model.dismiss(); await wait(0.6)
            // An app macOS will not let go of: nothing else may change.
            chmod(model.home + "/" + app, 0o555)
            if env["CLEANER_LOCKED"] != nil, let again = model.apps.first(where: { $0.name == "Sketchpad" }) {
                model.openUninstall(again); await wait(0.8); model.keepData(false); model.startUninstall(); await settled()
                log.append("locked app: stage \(model.uninstall!.stage) app \(there(app)) data \(there(data))"); await shot("uninstall-finder")
            }
            chmod(model.home + "/" + app, 0o755); model.dismiss(); await wait(0.6)
            if let service = model.apps.first(where: { $0.protection == .services }) { model.openUninstall(service); await wait(0.8); await shot("uninstall-services"); model.dismiss(); await wait(0.6) }
        }
        func map() async {
            await measure("tab to map", 0.8) { model.show(.map) }
            await shot("map-top")
            await measure("zoom in", 0.6) { model.mapGo(["Home"]) }
            await shot("map")
            await measure("zoom two levels", 0.6) { model.mapGo(["Home", "Library", "Caches"]) }
            await shot("map-caches")
            model.mapStep(back: true); await wait(0.1); model.mapStep(back: false); await wait(0.1) // interrupts a zoom
            await measure("zoom out", 0.6) { model.mapGo(["Home"]) }
            let cache = ["Home", "Library", "Caches", "com.example.chat"], before = model.mapNode(["Home"])!.bytes
            await model.mapSearch("example").first.map { model.mapGo(Array($0.path.dropLast()), select: $0.path) }
            await wait(0.6); log.append("search selected \(model.mapSelection?.last ?? "nothing")"); await shot("map-selected")
            if let detail = model.mapDetail(cache) {
                model.review(detail.clean); await wait(0.6); await shot("map-clean")
                log.append("map clean list \(model.confirmList.map(\.name)) while \(model.selection.count) others are ticked")
                model.clean(model.confirmList); while model.run?.finished != true { await wait(0.05) }
                await wait(0.4); model.dismiss(); await wait(0.6)
                log.append("map cleaned: gone \(!there("Library/Caches/com.example.chat")), others kept \(there("Library/Caches/com.spotify.client/data")), still at \(model.mapPath), \(before - model.mapNode(["Home"])!.bytes) bytes less")
            }
            model.mapGo(["Home"]); await wait(0.5)
            for name in ["Documents", "Library", "Projects", ".npm"] { if case .success = model.mapDetail(["Home", name])!.trash { log.append("UNSAFE: offers to move \(name)") } }
            if env["CLEANER_TRASH"] != nil, let own = model.mapDetail(["Home", "Projects", "api"]) {
                model.mapTrash(own); await wait(1)
                log.append("folder moved: \(!there("Projects/api")), kept \(there("Projects/shop")), map \(model.mapNode(["Home", "Projects", "api"]) == nil), toast \(model.toast?.text ?? "none")")
                model.undoTrash(); await wait(1)
                log.append("folder back: \(there("Projects/api/staging-dump.sql")), map \(model.mapNode(["Home", "Projects", "api"])?.bytes ?? 0)")
            }
            model.mapGo(["Home", AppModel.small]); await wait(1)
            log.append("smaller items: \(model.mapPath.map(AppModel.label)) \(model.mapNode(model.mapPath)?.children.map(\.name) ?? [])"); await shot("map-small")
            model.mapGo(["Home"]); await wait(0.5)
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
        await measure("tab to apps", 0.8) { model.show(.apps) }
        while model.loadingApps { await wait(0.05) }
        await wait(0.5); await shot("apps")
        if env["CLEANER_TRASH"] != nil { await uninstall() }
        await map()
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
