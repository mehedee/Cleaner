import AppKit
import CleanerCore
import SwiftUI

struct UninstallRun {
    enum Stage: Equatable { case choose, working, finder, done }
    var app: AppRecord
    var footprint: AppFootprint?
    var picked: Set<String> = []
    var keep = true
    var stage = Stage.choose
    var isOpen = false
    var quitting = false
    var problems: [String] = []
    var moved = false
    /// True when the app itself had already left its folder.
    var vanished = false
    var chosen: [Leftover] { footprint?.items.filter { picked.contains($0.id) } ?? [] }
    /// A folder and a folder inside it are counted once.
    var bytes: Int64 { let list = chosen; return app.bytes + list.filter { item in !list.contains { item.path.hasPrefix($0.path + "/") } }.reduce(0) { $0 + $1.bytes } }
}

extension AppModel {
    nonisolated private static func inventory(_ home: String) -> [AppRecord] {
        Uninstaller(home: home).apps { id in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).map(\.path) }
    }

    func loadApps() {
        loadingApps = true; appsLoaded = true
        appsRun += 1
        let run = appsRun, home = home, old = Dictionary(apps.map { ($0.path, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        let hidden = Catalog(home: home, fullAccess: fullAccess).protectedFolders
        func inMap(_ path: String) -> Int64? { mapComponents(path).flatMap { mapNode($0)?.bytes } }
        Task {
            var found = await Self.background { Self.inventory(home) }
            guard run == appsRun else { return }
            for i in found.indices { found[i].bytes = inMap(found[i].path) ?? old[found[i].path] ?? 0 }
            FrameRate.boost()
            withAnimation(Motion.move) { apps = found }
            // What each app keeps elsewhere. Most sizes are already in the map; the rest are measured in one go.
            let all = found
            let prints = await Self.background { all.filter { $0.protection == nil }.map { ($0.path, Uninstaller(home: home).footprint(of: $0, among: all, measure: false).items.filter(\.certain).map(\.path)) } }
            guard run == appsRun else { return }
            var sizes: [String: Int64] = [:], unknown = found.filter { $0.bytes == 0 }.map(\.path)
            for (_, paths) in prints { for path in paths {
                // Looking into these without access would make macOS ask about every app.
                if hidden.contains(where: { path.hasPrefix($0 + "/") }) { continue }
                if let bytes = inMap(path) { sizes[path] = bytes } else { unknown.append(path) }
            } }
            let missing = unknown
            for (path, bytes) in await Self.background({ missing.map { ($0, DiskScanner.measure($0)) } }) { sizes[path] = bytes }
            guard run == appsRun else { return }
            withAnimation(Motion.move) {
                for i in apps.indices where apps[i].bytes == 0 { apps[i].bytes = sizes[apps[i].path] ?? 0 }
                related = Dictionary(prints.map { path, paths in (path, paths.filter { p in !paths.contains { p.hasPrefix($0 + "/") } }.reduce(0) { $0 + (sizes[$1] ?? 0) }) }, uniquingKeysWith: { a, _ in a })
            }
            loadingApps = false
        }
    }

    // MARK: Uninstalling

    func openUninstall(_ app: AppRecord) {
        guard run == nil, sheet == nil else { return }
        uninstall = UninstallRun(app: app, isOpen: Uninstaller.isRunning(app))
        present(.uninstall)
        guard app.protection == nil else { return }
        let home = home, others = apps
        Task {
            let found = await Self.background { Uninstaller(home: home).footprint(of: app, among: others) }
            guard uninstall?.app.path == app.path, uninstall?.stage == .choose else { return }
            withAnimation(Motion.move) { uninstall?.footprint = found }
            keepData(true)
        }
    }

    /// Uncertain matches are never ticked here, only by hand.
    func keepData(_ keep: Bool) {
        guard var state = uninstall else { return }
        state.keep = keep
        state.picked = Set((state.footprint?.items ?? []).filter { $0.certain && (!keep || $0.kind == .caches) }.map(\.id))
        withAnimation(Motion.number) { uninstall = state }
    }

    func toggleLeftover(_ item: Leftover) {
        guard let state = uninstall else { return }
        withAnimation(Motion.number) { state.picked.contains(item.id) ? unpick([item]) : pick([item]) }
    }

    func toggle(_ kind: Leftover.Kind) {
        guard let items = uninstall?.footprint?.items.filter({ $0.kind == kind }) else { return }
        let sure = Set(items.filter(\.certain).map(\.id))
        withAnimation(Motion.number) {
            sure.isSubset(of: uninstall!.picked) ? unpick(items) : pick(items.filter(\.certain))
        }
    }

    /// A folder always takes what is inside it along, and the ticks say so.
    private func pick(_ list: [Leftover]) {
        let inside = uninstall?.footprint?.items.filter { item in list.contains { item.path.hasPrefix($0.path + "/") } } ?? []
        uninstall?.picked.formUnion((list + inside).map(\.id))
    }
    private func unpick(_ list: [Leftover]) {
        let around = uninstall?.footprint?.items.filter { item in list.contains { $0.path.hasPrefix(item.path + "/") } } ?? []
        uninstall?.picked.subtract((list + around).map(\.id))
    }

    /// Asks the app to quit, the same way its own Quit command does. Never forces it.
    func quitApp() {
        guard let app = uninstall?.app, uninstall?.quitting == false else { return }
        uninstall?.quitting = true
        for running in NSWorkspace.shared.runningApplications where running.bundleURL.map({ $0.path == app.path || $0.path.hasPrefix(app.path + "/") }) == true { running.terminate() }
        Task {
            for _ in 0..<40 where Uninstaller.isRunning(app) { try? await Task.sleep(for: .milliseconds(250)) }
            guard uninstall?.app.path == app.path else { return }
            withAnimation(Motion.move) { uninstall?.quitting = false; uninstall?.isOpen = Uninstaller.isRunning(app) }
        }
    }

    func refreshUninstall() {
        guard sheet == .uninstall, let state = uninstall, state.stage == .choose || state.stage == .finder, !state.quitting else { return }
        uninstall?.isOpen = Uninstaller.isRunning(state.app)
        if state.stage == .finder, !FileManager.default.fileExists(atPath: state.app.path) { startUninstall() }
    }

    func startUninstall() {
        guard let state = uninstall, state.stage == .choose || state.stage == .finder, state.app.protection == nil, !scanning, !changing else { return }
        let app = state.app, home = home, picked = state.chosen, byHand = state.stage == .finder
        guard !Uninstaller.isRunning(app) else { withAnimation(Motion.move) { uninstall?.isOpen = true }; return }
        guard beginChange() else { return }
        withAnimation(Motion.move) { uninstall?.stage = .working }
        Task {
            defer { endChange() }
            let tool = Uninstaller(home: home)
            var moved: [Remover.Trashed] = []
            // The app goes first. If that fails, its settings and data are not touched.
            if byHand, !FileManager.default.fileExists(atPath: app.path) {
                guard let found = await Self.background({ tool.findInTrash(app) }) else {
                    withAnimation(Motion.move) { uninstall?.problems = ["\(app.name) left its folder, but it is not in your Trash, so Cleaner left its settings and data alone."]; uninstall?.vanished = true; uninstall?.stage = .done }
                    loadApps()
                    return
                }
                moved.append(found)
            } else {
                var result = await Self.background { Result { try tool.moveApp(app) } }
                if case .failure(RemovalError.needsFinder) = result { result = await askMacOS(tool, app) }
                switch result {
                case .success(let t): moved.append(t)
                case .failure(RemovalError.needsFinder):
                    withAnimation(Motion.move) { uninstall?.stage = .finder }
                    return
                case .failure(let error):
                    uninstall?.vanished = (error as? RemovalError) == .missing
                    withAnimation(Motion.move) { uninstall?.problems = ["\(app.name) was not moved. \(error.localizedDescription)"]; uninstall?.stage = .done }
                    return
                }
            }
            let place = moved[0].trashPath
            let rest = picked.isEmpty ? ([], []) : await Self.background {
                tool.moveLeftovers(picked, of: app, among: Self.inventory(home), bundle: place, copies: { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.bundleID).map(\.path) }) { Uninstaller.isRunning(app) || NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == app.bundleID } }
            }
            moved += rest.0
            record(moved, title: rest.0.isEmpty ? app.name : "\(app.name) and \(rest.0.count) related \(rest.0.count == 1 ? "item" : "items")", skipped: rest.1)
            withAnimation(Motion.move) { apps.removeAll { $0.path == app.path } }
            loadApps()
            if rest.1.isEmpty {
                uninstall?.stage = .done
                dismiss()
                let extra = rest.0.count
                notify(extra == 0 ? "\(app.name) moved to the Trash." : "\(app.name) and \(extra) related \(extra == 1 ? "item" : "items") moved to the Trash.", undo: !moved.isEmpty)
            } else { withAnimation(Motion.move) { uninstall?.problems = rest.1; uninstall?.moved = !moved.isEmpty; uninstall?.stage = .done } }
        }
    }

    /// Lets macOS try the move itself, which can ask for permission. Anything unclear counts as refused.
    private func askMacOS(_ tool: Uninstaller, _ app: AppRecord) async -> Result<Remover.Trashed, Error> {
        let url = URL(fileURLWithPath: app.path)
        let path: String? = await withCheckedContinuation { next in
            NSWorkspace.shared.recycle([url]) { done, _ in next.resume(returning: (done[url] ?? done.values.first)?.path) }
        }
        guard let path else { return .failure(RemovalError.needsFinder) }
        return Result { try tool.confirm(app, movedTo: path) }
    }
}
