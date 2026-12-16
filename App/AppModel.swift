import AppKit
import CleanerCore
import Observation
import SwiftUI
import os

enum Tab: String, CaseIterable, Identifiable {
    case overview, clean, files, map
    var id: String { rawValue }
    var title: String {
        switch self { case .overview: "Overview"; case .clean: "Clean Up"; case .files: "Large Files"; case .map: "Disk Map" }
    }
    var symbol: String {
        switch self { case .overview: "internaldrive"; case .clean: "sparkles"; case .files: "doc"; case .map: "square.grid.2x2" }
    }
}

enum Segment: Int, CaseIterable, Identifiable {
    case apps, projects, library, personal, system, cleanable
    static let display: [Segment] = [.cleanable, .apps, .projects, .library, .personal, .system]
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .cleanable: "Cleanable"; case .apps: "Applications"; case .projects: "Projects"
        case .library: "Library"; case .personal: "Personal files"; case .system: "System and other"
        }
    }
}

enum Sheet: Equatable { case auto, confirm, access }

/// What the cleaning window shows while work is in progress.
struct CleanRun {
    struct Group: Identifiable {
        enum Status { case waiting, working, done }
        let id: CategoryID
        let total: Int64
        var left: Int64
        var status = Status.waiting
        var note = "Waiting"
    }
    var groups: [Group]
    var removed: Int64 = 0
    var finished = false
    var stopped = false
    var problems: [String] = []
    var total: Int64 { groups.reduce(0) { $0 + $1.total } }
}

struct Toast: Equatable { let id = UUID(); let text: String; let undo: Bool }

final class StopFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    nonisolated init() {}
    nonisolated func set() { state.withLock { $0 = true } }
    nonisolated var isSet: Bool { state.withLock { $0 } }
}

@Observable final class AppModel {
    // Where we are
    var tab = Tab.overview
    var sheet: Sheet?
    var run: CleanRun?
    var toast: Toast?

    // What the scan found
    private(set) var scanning = false
    private(set) var hasScanned = false
    private(set) var items: [CleanItem] = []
    private(set) var files: [LargeFile] = []
    private(set) var tree: DiskNode?
    private(set) var treeVersion = 0
    private(set) var raw = [Int64](repeating: 0, count: 5)
    private(set) var scannedBytes: Int64 = 0
    private(set) var scanLabel = ""
    private(set) var total: Int64 = 1
    private(set) var free: Int64 = 0
    private(set) var fullAccess: Bool
    private(set) var busyIDs: Set<String> = []

    // What the user picked
    var selection: Set<String> = []
    var fileSelection: Set<String> = []
    var autoCategories: Set<CategoryID> = [.appCaches, .xcode, .packages, .logs]
    var mapPath: [String] = []

    let home: String
    @ObservationIgnored private var scanner: DiskScanner?
    @ObservationIgnored private var scanID = 0
    @ObservationIgnored private var flag = StopFlag()
    @ObservationIgnored private var trashed: [Remover.Trashed] = []
    @ObservationIgnored private var started = false

    nonisolated static let projectFolders: Set<String> = ["Projects", "Developer", "Code", "code", "Sites", "src", "dev", "Dev", "repos", "Repos", "workspace", "Workspace", "www", "git", "GitHub", "Herd"]

    init() {
        var home = NSHomeDirectory()
        #if DEMO
        home = ProcessInfo.processInfo.environment["CLEANER_HOME"] ?? home
        #endif
        self.home = home
        fullAccess = Self.checkAccess(home)
        readVolume()
    }

    // MARK: Derived values

    var used: Int64 { max(0, total - free) }
    var cleanable: [CleanItem] { items.filter { $0.category.safety != .locked } }
    var safeItems: [CleanItem] { items.filter { $0.category.safety == .safe && !isBusy($0) } }
    var safeBytes: Int64 { safeItems.reduce(0) { $0 + $1.bytes } }
    var canAutoClean: Bool { !scanning && run == nil && sheet == nil && safeBytes > 0 }
    var chosen: [CleanItem] { items.filter { selection.contains($0.id) && !isBusy($0) } }
    func items(in category: CategoryID) -> [CleanItem] { items.filter { $0.category == category } }
    func isBusy(_ item: CleanItem) -> Bool { busyIDs.contains(item.id) }

    /// Sizes for the storage bar. They always add up to the space in use.
    var segments: [Segment: Int64] {
        var values = raw
        var clean: Int64 = 0
        for item in cleanable {
            clean += item.bytes
            let index = Self.segment(forFirst: firstComponent(item.path))
            values[index] = max(0, values[index] - item.bytes)
        }
        var result: [Segment: Int64] = [.cleanable: clean]
        var known = clean
        for segment in [Segment.apps, .projects, .library, .personal] { result[segment] = values[segment.rawValue]; known += values[segment.rawValue] }
        result[.system] = scanning ? values[Segment.system.rawValue] : max(0, used - known)
        return result
    }

    private func firstComponent(_ path: String) -> String {
        String(path.dropFirst(home.count + 1).prefix { $0 != "/" })
    }

    nonisolated private static func segment(forFirst name: String) -> Int {
        if name == "Applications" { return 0 }
        if name == "Library" || name.hasPrefix(".") { return 2 }
        return projectFolders.contains(name) ? 1 : 3
    }

    // MARK: Access

    private static func checkAccess(_ home: String) -> Bool {
        #if DEMO
        if home != NSHomeDirectory() { return true }
        #endif
        return DiskAccess.isGranted(probes: DiskAccess.probes(home: home))
    }

    func recheckAccess() {
        let now = Self.checkAccess(home)
        refreshBusy()
        guard now != fullAccess else { return }
        fullAccess = now
        if now { if sheet == .access { dismiss() }; startScan() }
    }

    /// macOS 27 stops at the Privacy & Security list for this page, so the sheet explains the last click.
    func openAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
    }

    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if error == nil { Task { @MainActor in NSApp.terminate(nil) } }
        }
    }

    // MARK: Navigation

    func show(_ tab: Tab) {
        guard run == nil else { return }
        FrameRate.boost()
        withAnimation(Motion.move) { self.tab = tab }
    }
    func present(_ sheet: Sheet) { guard run == nil else { return }; FrameRate.boost(); withAnimation(Motion.sheet) { self.sheet = sheet; toast = nil } }
    func dismiss() { FrameRate.boost(); withAnimation(Motion.sheet) { sheet = nil; run = nil } }
    func openAutoClean() { if canAutoClean { refreshBusy(); present(.auto) } }

    // MARK: Scanning

    func start() {
        guard !started else { return }
        started = true
        startScan()
        if !fullAccess, !UserDefaults.standard.bool(forKey: "accessExplained") {
            UserDefaults.standard.set(true, forKey: "accessExplained")
            present(.access)
        }
    }

    func toggleScan() { scanning ? stopScan() : startScan() }

    func stopScan() {
        scanID += 1
        scanner?.cancel()
        FrameRate.boost()
        withAnimation(Motion.move) { scanning = false }
    }

    private func readVolume() {
        let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        total = Int64(values?.volumeTotalCapacity ?? 1)
        free = Int64(values?.volumeAvailableCapacity ?? 0)
    }

    private func refreshBusy() {
        let running = NSWorkspace.shared.runningApplications
        let ids = running.compactMap(\.bundleIdentifier), names = Set(running.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName))
        busyIDs = Set(items.filter { item in
            if names.contains(item.name), item.category.safety == .safe { return true }
            return item.owners.contains { owner in
                ids.contains { $0 == owner || owner.hasPrefix($0 + ".") || (owner.hasSuffix(".") && $0.hasPrefix(owner)) }
            }
        }.map(\.id))
        selection.subtract(busyIDs)
    }

    func startScan() {
        guard run == nil else { return }
        scanner?.cancel()
        scanID += 1
        let id = scanID, home = home, access = fullAccess, catalog = Catalog(home: home, fullAccess: access)
        readVolume()
        FrameRate.boost()
        withAnimation(Motion.move) {
            scanning = true; scannedBytes = 0; raw = Array(repeating: 0, count: 5); scanLabel = "Caches"
            items = []; selection = []; fileSelection = []; toast = nil
        }
        var options = DiskScanner.Options()
        options.home = home
        options.skip = catalog.protectedFolders
        options.segmentCount = 5
        let scanner = DiskScanner(options: options)
        self.scanner = scanner
        let roots = Self.roots(home: home)

        Task {
            // Clean-up candidates first: they are small, quick and the reason people open the app.
            let found = await Self.background { () -> [CleanItem] in
                catalog.candidates().compactMap { item in
                    var item = item
                    item.bytes = DiskScanner.measure(item.path)
                    return item.bytes >= 1_000_000 || item.category == .trash && item.bytes > 0 ? item : nil
                }
            }
            guard id == scanID else { return }
            FrameRate.boost()
            withAnimation(Motion.number) { items = Self.sorted(found.map(Self.named)) }
            refreshBusy()
            selection = Set(safeItems.map(\.id))

            let ticker = Task {
                while !Task.isCancelled {
                    let now = scanner.snapshot()
                    if id == scanID, !now.segments.isEmpty {
                        FrameRate.boost()
                        withAnimation(.linear(duration: 0.14)) { raw = now.segments; scannedBytes = now.bytes; scanLabel = label(now.current) }
                    }
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
            let result = await Self.background { scanner.run(roots) }
            ticker.cancel()
            guard id == scanID, !result.cancelled else { return }
            let modules = await Self.background { catalog.unusedModules(result.nodeModules) }
            guard id == scanID else { return }
            finish(result, modules: modules)
        }
    }

    private func finish(_ result: ScanResult, modules: [CleanItem]) {
        readVolume()
        var top: [DiskNode] = []
        if let node = result.roots[home] { top.append(DiskNode(name: "Home", bytes: node.bytes, children: node.children)) }
        if let node = result.roots["/Applications"] { top.append(DiskNode(name: "Applications", bytes: node.bytes, children: node.children)) }
        var other = result.roots.filter { $0.key != home && $0.key != "/Applications" }.map { DiskNode(name: $0.key, bytes: $0.value.bytes, children: $0.value.children) }
        let rest = used - top.reduce(0) { $0 + $1.bytes } - other.reduce(0) { $0 + $1.bytes }
        if rest > 0 { other.append(DiskNode(name: fullAccess ? "macOS" : "macOS and folders not scanned", isDirectory: false, bytes: rest)) }
        top.append(DiskNode(name: "System and other", bytes: other.reduce(0) { $0 + $1.bytes }, children: other.sorted { $0.bytes > $1.bytes }))
        tree = DiskNode(name: "Macintosh HD", bytes: top.reduce(0) { $0 + $1.bytes }, children: top.sorted { $0.bytes > $1.bytes })
        treeVersion += 1
        mapPath = []
        FrameRate.boost()
        withAnimation(Motion.number) {
            files = result.largeFiles
            items = Self.sorted(items + modules)
            raw = result.segments
            scanning = false
            hasScanned = true
        }
    }

    /// Uses the installed app's real name where the cache only carries an identifier.
    private static func named(_ item: CleanItem) -> CleanItem {
        guard item.category == .appCaches, item.owners.count == 1, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.owners[0]) else { return item }
        return CleanItem(category: item.category, name: app.deletingPathExtension().lastPathComponent, path: item.path, bytes: item.bytes, removal: item.removal, owners: item.owners)
    }

    private static func sorted(_ items: [CleanItem]) -> [CleanItem] { items.sorted { $0.bytes > $1.bytes } }

    private func label(_ path: String) -> String {
        if path.hasPrefix(home + "/") { return firstComponent(path).hasPrefix(".") ? "Hidden folders" : firstComponent(path) }
        return path.hasPrefix("/Applications") ? "Applications" : "System"
    }

    nonisolated private static func roots(home: String) -> [ScanRoot] {
        let prefix = home + "/"
        var roots = [ScanRoot(path: home) { path, inherited in
            guard path.hasPrefix(prefix) else { return 3 }
            let rest = path.dropFirst(prefix.count)
            return rest.contains("/") ? inherited : segment(forFirst: String(rest))
        }, ScanRoot(path: "/Applications") { _, _ in 0 }]
        for path in ["/Library", "/opt", "/private", "/usr/local", "/Users/Shared"] where !home.hasPrefix(path + "/") { roots.append(ScanRoot(path: path) { _, _ in 4 }) }
        return roots
    }

    nonisolated private static func background<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }

    // MARK: Choosing

    func toggle(_ item: CleanItem) {
        guard !isBusy(item), item.category.safety != .locked else { return }
        if selection.remove(item.id) == nil { selection.insert(item.id) }
    }
    func toggle(_ category: CategoryID) {
        let ids = items(in: category).filter { !isBusy($0) }.map(\.id)
        if ids.allSatisfy(selection.contains) { selection.subtract(ids) } else { selection.formUnion(ids) }
    }

    // MARK: Cleaning

    func clean(_ picked: [CleanItem]) {
        refreshBusy()
        let list = picked.filter { !isBusy($0) && $0.category.safety != .locked }
        guard !list.isEmpty, run == nil, !scanning else { return }
        let order = CategoryID.allCases.filter { c in list.contains { $0.category == c } }
        let flag = StopFlag(), remover = Remover(home: home)
        self.flag = flag
        FrameRate.boost()
        withAnimation(Motion.sheet) {
            run = CleanRun(groups: order.map { c in let sum = list.filter { $0.category == c }.reduce(0) { $0 + $1.bytes }; return .init(id: c, total: sum, left: sum) })
            toast = nil
        }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            for category in order {
                guard let g = run?.groups.firstIndex(where: { $0.id == category }) else { break }
                for item in list where item.category == category {
                    if flag.isSet { break }
                    withAnimation(Motion.move) { run?.groups[g].status = .working; run?.groups[g].note = item.name }
                    let clock = ContinuousClock.now
                    let result = await Self.background { Result { try remover.remove(item, stop: { flag.isSet }) } }
                    // Tiny items finish in microseconds; a short beat keeps the progress readable.
                    if clock.duration(to: .now) < .milliseconds(60) { try? await Task.sleep(for: .milliseconds(list.count > 40 ? 12 : 60)) }
                    apply(result, to: item, group: g)
                }
                if flag.isSet { break }
                withAnimation(Motion.move) { run?.groups[g].status = .done; run?.groups[g].note = "Cleaned" }
            }
            try? await Task.sleep(for: .milliseconds(350))
            readVolume()
            FrameRate.boost()
            withAnimation(Motion.number) {
                run?.stopped = flag.isSet
                for g in run?.groups.indices ?? 0..<0 where run!.groups[g].status != .done || run!.groups[g].left > 0 {
                    run!.groups[g].status = run!.groups[g].status == .working ? .waiting : run!.groups[g].status
                    run!.groups[g].note = run!.groups[g].left > 0 ? "\(Format.bytes(run!.groups[g].left)) left" : "Cleaned"
                }
                run?.finished = true
            }
        }
    }

    private func apply(_ result: Result<Remover.Outcome, Error>, to item: CleanItem, group g: Int) {
        FrameRate.boost()
        withAnimation(Motion.number) {
            switch result {
            case .success(let outcome):
                run?.removed += outcome.bytes
                if outcome.complete { run?.groups[g].left -= item.bytes; items.removeAll { $0.id == item.id } }
                else {
                    run?.groups[g].left -= min(outcome.bytes, item.bytes)
                    if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].bytes = max(0, items[i].bytes - outcome.bytes) }
                    if !flag.isSet { run?.problems.append("\(item.name): some files could not be removed") }
                }
                take(outcome.bytes, from: item.path)
            case .failure(RemovalError.missing):
                run?.groups[g].left -= item.bytes
                items.removeAll { $0.id == item.id }
            case .failure(let error):
                run?.problems.append("\(item.name): \(error.localizedDescription)")
            }
            selection.remove(item.id)
        }
    }

    /// Keeps the bar and the map in step without rescanning the disk.
    private func take(_ bytes: Int64, from path: String) {
        let index = Self.segment(forFirst: firstComponent(path))
        raw[index] = max(0, raw[index] - bytes)
        tree?.subtract(bytes, at: (["Home"] + path.dropFirst(home.count + 1).split(separator: "/").map(String.init))[...])
        treeVersion += 1
        mapPath = []
    }

    func stopCleaning() { flag.set() }

    // MARK: Large files

    func trashSelectedFiles() {
        let list = files.filter { fileSelection.contains($0.id) }, remover = Remover(home: home)
        guard !list.isEmpty else { return }
        Task {
            let results = await Self.background { list.map { file in (file, Result { try remover.moveToTrash(file) }) } }
            trashed = results.compactMap { try? $0.1.get() }
            let moved = Set(trashed.map(\.file.id)), failed = results.count - moved.count
            FrameRate.boost()
            withAnimation(Motion.move) {
                files.removeAll { moved.contains($0.id) }
                fileSelection = []
                if fullAccess || home != NSHomeDirectory() {
                    for t in trashed { items.append(CleanItem(category: .trash, name: t.file.name, path: t.trashPath, bytes: t.file.bytes)) }
                }
            }
            for t in trashed { take(t.file.bytes, from: t.file.path); raw[Segment.library.rawValue] += t.file.bytes }
            let word = moved.count == 1 ? "file" : "files"
            notify(failed > 0 ? "\(moved.count) moved to Trash, \(failed) could not be moved" : "\(moved.count) \(word) moved. Empty the Trash to free space.", undo: !moved.isEmpty)
        }
    }

    func undoTrash() {
        let list = trashed, remover = Remover(home: home)
        trashed = []
        Task {
            let restored = await Self.background { list.filter { (try? remover.restore($0)) != nil } }
            FrameRate.boost()
            withAnimation(Motion.move) {
                files = (files + restored.map(\.file)).sorted { $0.bytes > $1.bytes }
                let paths = Set(restored.map(\.trashPath))
                items.removeAll { paths.contains($0.path) }
                toast = nil
            }
            for t in restored { raw[Self.segment(forFirst: firstComponent(t.file.path))] += t.file.bytes; raw[2] = max(0, raw[2] - t.file.bytes) }
            if restored.count < list.count { notify("Some files could not be put back. They are still in the Trash.", undo: false) }
        }
    }

    private func notify(_ text: String, undo: Bool) {
        let new = Toast(text: text, undo: undo)
        withAnimation(Motion.sheet) { toast = new }
        Task {
            try? await Task.sleep(for: .seconds(8))
            if toast?.id == new.id { withAnimation(Motion.sheet) { toast = nil } }
        }
    }
}
