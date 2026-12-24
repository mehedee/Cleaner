import AppKit
import CleanerCore
import Observation
import SwiftUI
import os

enum Tab: String, CaseIterable, Identifiable {
    case overview, reclaim, map, apps, memory, settings
    /// Settings sits apart, at the bottom of the sidebar.
    static let main: [Tab] = allCases.filter { $0 != .settings }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "Overview"; case .reclaim: "Reclaim"; case .map: "Disk Map"; case .apps: "Apps"; case .memory: "Memory"; case .settings: "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .overview: "internaldrive"; case .reclaim: "sparkles"; case .map: "square.grid.2x2"; case .apps: "app.badge"; case .memory: "memorychip"; case .settings: "gearshape"
        }
    }
    var color: Color {
        let hues = Look.now.hues
        return switch self { case .overview: hues.blue; case .reclaim: hues.violet; case .map: hues.cyan; case .apps: hues.pink; case .memory: hues.yellow; case .settings: hues.slate }
    }
}

/// What the Reclaim page shows.
enum Reclaim: CaseIterable {
    case all, apps, hidden, developer, files
    var title: String { switch self { case .all: "Everything"; case .apps: "App caches"; case .hidden: "Hidden in apps"; case .developer: "Developer"; case .files: "Large files" } }
}

enum Segment: Int, CaseIterable, Identifiable {
    case apps, projects, library, personal, system, safe, review
    static let display: [Segment] = [.safe, .review, .apps, .projects, .library, .personal, .system]
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .safe: "Safe to clean"; case .review: "Review first"; case .apps: "Applications"; case .projects: "Projects"
        case .library: "Library"; case .personal: "Personal files"; case .system: "System and other"
        }
    }
}

enum Sheet: Equatable { case auto, confirm, access, uninstall, system, quit }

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

extension CleanItem {
    /// False for what is never touched, and for what only ever moves to the Trash.
    var isCleanable: Bool { category.safety != .locked && removal != .trash }
}

struct TrashMove: Identifiable {
    var id = UUID()
    let trashed: [Remover.Trashed]; let files: [LargeFile]; let items: [CleanItem]
    /// The map's detail for each moved path, for when the Trash itself is not on the map.
    var nodes: [String: DiskNode] = [:]

    /// Forgets something that was permanently removed from the Trash.
    func without(_ trashPath: String) -> TrashMove? {
        let rest = trashed.filter { $0.trashPath != trashPath }
        return rest.isEmpty ? nil : TrashMove(id: id, trashed: rest, files: files, items: items, nodes: nodes)
    }
}

/// One line under Recent activity. Kept only while the app is open.
struct Activity: Identifiable {
    enum Kind { case cleaned, trashed, restored, quit }
    let id = UUID(), date = Date()
    let kind: Kind, title: String, bytes: Int64
    /// The move this line can undo.
    var move: UUID?
    /// Why this line can no longer be undone.
    var note: String?
    /// What was left alone, and why.
    var skipped: [String] = []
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
    /// JetBrains versions that have something open. Finding out takes a moment, so it is looked up in the background.
    @ObservationIgnored private var openVersions: Set<String> = []
    /// When the numbers on screen were measured.
    private(set) var scannedAt: Date?
    private(set) var projects: [DevItem] = []
    private(set) var tools: [DevItem] = []
    private(set) var activity: [Activity] = []
    private(set) var freed: Int64 = 0
    /// What changed since a scan on an earlier day.
    private(set) var growth: Growth?
    /// Clean-ups that were cut off, for example by a crash.
    private(set) var leftovers: [Unfinished] = []
    private(set) var commands: [DevCommand] = []

    // What the user picked
    var selection: Set<String> = []
    var fileSelection: Set<String> = []
    var reclaim = Reclaim.all
    var autoCategories = Set(CategoryID.allCases.filter { $0.safety == .safe })
    /// Exactly what the confirmation window shows and cleans. Nothing else that happens to be ticked can slip in.
    private(set) var confirmList: [CleanItem] = []

    // Disk Map
    var mapPath: [String] = []
    var mapSelection: [String]?
    var mapBack: [[String]] = []
    var mapForward: [[String]] = []
    var mapLoading = false
    @ObservationIgnored var smallItems: [[String]: DiskNode] = [:]
    @ObservationIgnored var searchIndex: Index?

    // Apps
    var apps: [AppRecord] = []
    var loadingApps = false
    var uninstall: UninstallRun?
    @ObservationIgnored var appsLoaded = false
    /// What each app keeps outside itself, once measured. Only certain matches count.
    var related: [String: Int64] = [:]
    @ObservationIgnored var appsRun = 0

    let memory = MemoryModel()

    let home: String
    @ObservationIgnored private var scanner: DiskScanner?
    @ObservationIgnored private var scanID = 0
    @ObservationIgnored private var flag = StopFlag()
    /// Everything moved to the Trash since the app opened, newest last, so each move can be undone.
    private(set) var moves: [TrashMove] = []
    @ObservationIgnored let temp: String?
    /// True while files are being moved or put back. Only one such change runs at a time, and never during a scan.
    private(set) var changing = false
    func beginChange() -> Bool { guard !changing, !scanning, run == nil else { return false }; changing = true; return true }
    func endChange() { changing = false; runPendingScan() }
    /// A scan that was asked for at a bad moment, for example when access was turned on during a move.
    @ObservationIgnored private var pendingScan = false
    private func runPendingScan() { if pendingScan, !changing, run == nil, sheet != .uninstall { startScan() } }
    /// Folders the last scan left out, so their contents were never counted.
    @ObservationIgnored private var notScanned: Set<String> = []
    @ObservationIgnored private var foundModules: [String: Int64] = [:]
    @ObservationIgnored private var started = false

    nonisolated static let projectFolders: Set<String> = ["Projects", "Developer", "Code", "code", "Sites", "src", "dev", "Dev", "repos", "Repos", "workspace", "Workspace", "www", "git", "GitHub", "Herd"]

    init() {
        var home = NSHomeDirectory()
        #if DEMO
        home = ProcessInfo.processInfo.environment["CLEANER_HOME"] ?? home
        #endif
        self.home = home
        var temp = home == NSHomeDirectory() ? Catalog.systemTemp() : nil
        #if DEMO
        if home != NSHomeDirectory() { temp = ProcessInfo.processInfo.environment["CLEANER_TEMP"] }
        #endif
        self.temp = temp
        fullAccess = Self.checkAccess(home)
        readVolume()
    }

    // MARK: Derived values

    var used: Int64 { max(0, total - free) }
    var cleanable: [CleanItem] { items.filter(\.isCleanable) }
    var safeItems: [CleanItem] { items.filter { $0.category.safety == .safe && !isBusy($0) } }
    var safeBytes: Int64 { safeItems.reduce(0) { $0 + $1.bytes } }
    var reviewBytes: Int64 { items.filter { $0.category.safety == .review && $0.isCleanable && !isBusy($0) }.reduce(0) { $0 + $1.bytes } }
    /// Still taking up space until the Trash is emptied.
    var trashedBytes: Int64 { moves.reduce(0) { $0 + $1.trashed.reduce(0) { $0 + $1.bytes } } }
    var canAutoClean: Bool { !scanning && run == nil && sheet == nil && safeBytes > 0 }
    var chosen: [CleanItem] { items.filter { selection.contains($0.id) && !isBusy($0) } }
    func items(in category: CategoryID) -> [CleanItem] { items.filter { $0.category == category } }
    func isBusy(_ item: CleanItem) -> Bool { busyIDs.contains(item.id) }

    /// Sizes for the storage bar. They always add up to the space in use.
    var segments: [Segment: Int64] {
        var values = raw
        var safe: Int64 = 0, review: Int64 = 0
        for item in cleanable {
            if item.category.safety == .safe { safe += item.bytes } else { review += item.bytes }
            let index = segment(of: item.path)
            values[index] = max(0, values[index] - item.bytes)
        }
        var result: [Segment: Int64] = [.safe: safe, .review: review]
        var known = safe + review
        for segment in [Segment.apps, .projects, .library, .personal] { result[segment] = values[segment.rawValue]; known += values[segment.rawValue] }
        result[.system] = scanning ? values[Segment.system.rawValue] : max(0, used - known)
        return result
    }

    private func segment(of path: String) -> Int {
        path.hasPrefix(home + "/") ? Self.segment(forFirst: firstComponent(path)) : path.hasPrefix("/Applications/") ? 0 : 4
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
        checkVersions()
        refreshUninstall()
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
        if tab == .apps, !appsLoaded { loadApps() }
    }
    /// A window that is busy moving an app is never replaced.
    func present(_ sheet: Sheet) { guard run == nil, uninstall?.stage != .working else { return }; FrameRate.boost(); withAnimation(Motion.sheet) { self.sheet = sheet; toast = nil } }
    func dismiss() {
        guard uninstall?.stage != .working else { return }
        FrameRate.boost(); withAnimation(Motion.sheet) { sheet = nil; run = nil }
        runPendingScan()
    }
    func openAutoClean() { if canAutoClean { refreshBusy(); present(.auto) } }

    // MARK: Scanning

    func start() {
        guard !started else { return }
        started = true
        let home = home, remover = Remover(home: home, temp: temp)
        Task {
            commands = await Self.background { DevCatalog.commands(home: home) }
            leftovers = await Self.background { remover.unfinished().map { entry in var entry = entry; entry.bytes = DiskScanner.measure(entry.now); return entry } }
        }
        if Settings.shared.scanOnOpen { startScan() }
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

    func refreshBusy() {
        let running = NSWorkspace.shared.runningApplications
        let ids = running.compactMap(\.bundleIdentifier), names = Set(running.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName))
        busyIDs = Set(items.filter { item in
            if names.contains(item.name), item.category.safety == .safe { return true }
            return item.owners.contains { owner in
                ids.contains { $0 == owner || owner.hasPrefix($0 + ".") || (owner.hasSuffix(".") && $0.hasPrefix(owner)) }
            }
        }.map(\.id)).union(openVersions)
        selection.subtract(busyIDs)
    }

    private func checkVersions() {
        let list = items, catalog = Catalog(home: home, fullAccess: fullAccess, temp: temp)
        Task {
            openVersions = await Self.background { catalog.openVersions(list) }
            if run == nil { refreshBusy() }
        }
    }

    func startScan() {
        guard run == nil, !changing else { pendingScan = true; return }
        pendingScan = false
        if sheet == .confirm || sheet == .uninstall || sheet == .system { sheet = nil }
        confirmList = []
        scanner?.cancel()
        scanID += 1
        let id = scanID, home = home, access = fullAccess, catalog = Catalog(home: home, fullAccess: access, temp: temp)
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
            openVersions = []
            refreshBusy()
            checkVersions()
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
            let days = Settings.shared.unusedDays
            let modules = await Self.background {
                (catalog.unusedModules(result.nodeModules, days: days), DevCatalog.projects(result.artifacts), DevCatalog.tools(home: home, fullAccess: access), SystemSpace.read())
            }
            guard id == scanID else { return }
            notScanned = catalog.protectedFolders
            foundModules = result.nodeModules
            finish(result, modules: modules.0, system: modules.3)
            projects = modules.1
            measureTools(modules.2)
            if days != Settings.shared.unusedDays { refreshModules() }
        }
    }

    private func finish(_ result: ScanResult, modules: [CleanItem], system: SystemSpace) {
        readVolume()
        var top: [DiskNode] = []
        if let node = result.roots[home] { top.append(DiskNode(name: "Home", bytes: node.bytes, children: node.children)) }
        if let node = result.roots["/Applications"] { top.append(DiskNode(name: "Applications", bytes: node.bytes, children: node.children)) }
        var other = result.roots.filter { $0.key != home && $0.key != "/Applications" }.map { DiskNode(name: $0.key, bytes: $0.value.bytes, children: $0.value.children) }
        other += system.parts.map { DiskNode(name: $0.name, isDirectory: false, bytes: $0.bytes) }
        let rest = used - top.reduce(0) { $0 + $1.bytes } - other.reduce(0) { $0 + $1.bytes }
        if rest > 0 { other.append(DiskNode(name: unexplained, isDirectory: false, bytes: rest)) }
        top.append(DiskNode(name: "System and other", bytes: other.reduce(0) { $0 + $1.bytes }, children: other.sorted { $0.bytes > $1.bytes }))
        tree = DiskNode(name: "Macintosh HD", bytes: top.reduce(0) { $0 + $1.bytes }, children: top.sorted { $0.bytes > $1.bytes })
        treeChanged()
        loadApps()
        FrameRate.boost()
        withAnimation(Motion.number) {
            files = result.largeFiles
            items = Self.sorted(items + modules)
            raw = result.segments
            scanning = false
            hasScanned = true
            scannedAt = .now
        }
        remember()
    }

    /// Notes how big each folder is now, and what changed since an earlier day. File names are never written down.
    private func remember() {
        guard Settings.shared.keepHistory, let tree else { growth = nil; return }
        var folders: [String: Int64] = [:]
        for place in tree.children {
            guard place.name == "Home" else { folders[place.name] = place.bytes; continue }
            let inside = place.children.filter(\.isDirectory)
            for folder in inside { folders["Home/" + folder.name] = folder.bytes }
            folders["Home/" + Self.small] = max(0, place.bytes - inside.reduce(0) { $0 + $1.bytes })
        }
        let record = ScanRecord(date: .now, used: used, fullAccess: fullAccess, folders: folders), history = ScanHistory(home: home), id = scanID
        Task {
            let found = await Self.background { history.add(record) }
            if id == scanID { withAnimation(Motion.move) { growth = found } }
        }
    }
    func clearHistory() { ScanHistory(home: home).clear(); growth = nil }

    /// Space in use that no measurement accounts for.
    var unexplained: String { notScanned.isEmpty ? "Not explained by the scan" : "Folders not scanned, and the rest" }

    private func measureTools(_ found: [DevItem]) {
        let id = scanID
        var list = found, missing: [Int] = []
        for i in list.indices { if let node = mapComponents(list[i].path).flatMap({ mapNode($0) }) { list[i].bytes = node.bytes } else { missing.append(i) } }
        tools = list.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        guard !missing.isEmpty else { return }
        let rest = missing.map { list[$0] }
        Task {
            let sized = await Self.background { rest.map { item in var item = item; item.bytes = DiskScanner.measure(item.path); return item } }
            if id == scanID { tools = (tools + sized.filter { $0.bytes > 1_000_000 }).sorted { $0.bytes > $1.bytes } }
        }
    }

    /// Applies a new "unused for" setting without scanning again.
    func refreshModules() {
        guard hasScanned, !scanning, run == nil else { return }
        let catalog = Catalog(home: home, fullAccess: fullAccess, temp: temp), found = foundModules, days = Settings.shared.unusedDays, version = treeVersion
        Task {
            let modules = await Self.background { catalog.unusedModules(found, days: days) }
            guard version == treeVersion, days == Settings.shared.unusedDays, run == nil, !scanning else { return }
            withAnimation(Motion.move) { items = Self.sorted(items.filter { $0.category != .nodeModules } + modules) }
            selection.formIntersection(Set(items.map(\.id)))
        }
    }

    /// Uses the installed app's real name where the cache only carries an identifier.
    private static func named(_ item: CleanItem) -> CleanItem {
        guard item.category == .appCaches, item.owners.count == 1, !item.path.contains("/Library/Application Support/"), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.owners[0]) else { return item }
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

    nonisolated static func background<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }

    // MARK: Choosing

    /// Ticks the safest items that add up to `bytes`, and nothing else.
    func pick(goal bytes: Int64) {
        refreshBusy()
        let picked = Goal.pick(bytes, from: cleanable.filter { !isBusy($0) })
        FrameRate.boost()
        withAnimation(Motion.move) { selection = Set(picked.map(\.id)); reclaim = .all }
        notify(picked.contains { $0.category.safety == .review } ? "Safe items alone are not enough, so some need your review." : "Safe items cover it.", undo: false)
    }

    func toggle(_ item: CleanItem) {
        guard !isBusy(item), item.isCleanable else { return }
        if selection.remove(item.id) == nil { selection.insert(item.id) }
    }
    func toggle(_ category: CategoryID) {
        let ids = items(in: category).filter { !isBusy($0) && $0.isCleanable }.map(\.id)
        if ids.allSatisfy(selection.contains) { selection.subtract(ids) } else { selection.formUnion(ids) }
    }

    // MARK: Cleaning

    /// Opens the confirmation window for exactly these items.
    func review(_ list: [CleanItem]) {
        refreshBusy()
        confirmList = list.filter { !isBusy($0) && $0.isCleanable }
        if !confirmList.isEmpty { present(.confirm) }
    }

    func clean(_ picked: [CleanItem]) {
        refreshBusy()
        let list = picked.filter { !isBusy($0) && $0.isCleanable }
        guard !list.isEmpty, run == nil, !scanning, !changing else { return }
        let order = CategoryID.allCases.filter { c in list.contains { $0.category == c } }
        let flag = StopFlag(), remover = Remover(home: home, temp: temp)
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
                    // An app may have been opened since the window appeared.
                    refreshBusy()
                    let result: Result<Remover.Outcome, Error> = isBusy(item) ? .failure(RemovalError.inUse) : await Self.background { Result { try remover.remove(item, stop: { flag.isSet }) } }
                    // Tiny items finish in microseconds; a short beat keeps the progress readable.
                    if clock.duration(to: .now) < .milliseconds(60) { try? await Task.sleep(for: .milliseconds(list.count > 40 ? 12 : 60)) }
                    var left: DiskNode?
                    if case .success(let outcome) = result, !outcome.complete { left = await Self.background { DiskScanner.tree(item.path) } }
                    apply(result, to: item, group: g, left: left)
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
            if let run, run.removed > 0 || !run.problems.isEmpty {
                freed += run.removed
                activity.insert(Activity(kind: .cleaned, title: order.map(\.title).formatted(.list(type: .and)), bytes: run.removed, skipped: run.problems), at: 0)
            }
        }
    }

    private func apply(_ result: Result<Remover.Outcome, Error>, to item: CleanItem, group g: Int, left: DiskNode?) {
        FrameRate.boost()
        withAnimation(Motion.number) {
            switch result {
            case .success(let outcome):
                run?.removed += outcome.bytes
                if outcome.touched, !outcome.complete { forgetMove(item.path, "Partly emptied from the Trash, so it can’t be put back whole") }
                if outcome.complete { run?.groups[g].left -= item.bytes; items.removeAll { $0.id == item.id } }
                else {
                    run?.groups[g].left -= min(outcome.bytes, item.bytes)
                    if let i = items.firstIndex(where: { $0.id == item.id }) {
                        items[i].bytes = left?.bytes ?? max(0, items[i].bytes - outcome.bytes)
                        if item.category == .trash, outcome.touched, !item.name.hasSuffix(Self.partly) { items[i] = CleanItem(category: .trash, name: item.name + Self.partly, path: item.path, bytes: items[i].bytes) }
                    }
                    if !flag.isSet { run?.problems.append("\(item.name): " + (outcome.error?.leftover ?? "some files could not be removed")) }
                }
                take(outcome.complete ? item.bytes : left.map { max(0, item.bytes - $0.bytes) } ?? outcome.bytes, from: item.path, left: outcome.complete ? nil : left)
            case .failure(RemovalError.missing):
                run?.groups[g].left -= item.bytes
                items.removeAll { $0.id == item.id }
                take(item.bytes, from: item.path, left: nil)
            case .failure(let error):
                run?.problems.append("\(item.name): \(error.localizedDescription)")
            }
            selection.remove(item.id)
        }
    }

    private static let partly = ", partly removed"

    /// Something in the Trash is gone, or no longer whole, so Undo must not offer it.
    private func forgetMove(_ path: String, _ note: String) {
        for move in moves where move.trashed.contains(where: { $0.trashPath == path }) {
            if let i = activity.firstIndex(where: { $0.move == move.id }) { activity[i].note = note }
        }
        moves = moves.compactMap { $0.without(path) }
    }

    /// Deletes the rest of what an interrupted clean-up left behind.
    func finishLeftovers() {
        guard !leftovers.isEmpty, beginChange() else { return }
        let list = leftovers, remover = Remover(home: home, temp: temp), flag = StopFlag()
        self.flag = flag
        Task {
            defer { endChange() }
            var gone: Int64 = 0, kept: [Unfinished] = [], why = ""
            for var entry in list {
                let item = entry
                let result = await Self.background { Result { try remover.finish(item, stop: { flag.isSet }) } }
                let left = await Self.background { DiskScanner.tree(item.now) }
                switch result {
                case .success(let outcome):
                    gone += outcome.bytes
                    take(outcome.bytes, from: item.now, left: outcome.complete ? nil : left)
                    if !outcome.complete { entry.bytes = left?.bytes ?? entry.bytes; kept.append(entry); why = outcome.error?.leftover ?? "Cleaner was stopped" }
                case .failure(let error): why = error.localizedDescription; if (error as? RemovalError) != .changed, (error as? RemovalError) != .missing { kept.append(entry) }
                }
            }
            readVolume()
            freed += gone
            withAnimation(Motion.move) {
                leftovers = kept
                if gone > 0 { activity.insert(Activity(kind: .cleaned, title: "Interrupted clean-up", bytes: gone, skipped: why.isEmpty ? [] : [why]), at: 0) }
            }
            notify(why.isEmpty ? "\(Format.bytes(gone)) removed." : "Not everything could be removed: \(why).", undo: false)
        }
    }

    /// Keeps the bar and the map in step without rescanning the disk. `left` is what is still there, freshly read,
    /// so the map never shows folders that are already gone.
    private func take(_ bytes: Int64, from path: String, left: DiskNode?) {
        let index = segment(of: path)
        raw[index] = max(0, raw[index] - bytes)
        if left == nil {
            forgetMove(path, "Removed from the Trash for good")
            projects.removeAll { $0.path == path || $0.path.hasPrefix(path + "/") }
        }
        guard let place = mapComponents(path) else { return }
        if tree?.remove(at: place[...]) == nil { tree?.subtract(bytes, at: place[...]) }
        else if let left, place.count > 1 { tree?.insert(left.renamed(place.last!), at: place.dropLast()) }
        treeChanged()
    }

    /// The scan replaced or changed the tree. The map stays in the nearest folder that still exists.
    func treeChanged() {
        smallItems = [:]
        treeVersion += 1
        keepMapPlace()
    }

    func stopCleaning() { flag.set() }

    /// True while something is being deleted or moved, so quitting has to wait a moment.
    var isWorking: Bool { changing || run.map { !$0.finished } == true }

    // MARK: Moving to the Trash

    func trashSelectedFiles() {
        let list = files.filter { fileSelection.contains($0.id) }, remover = Remover(home: home)
        guard !list.isEmpty, beginChange() else { return }
        Task {
            defer { endChange() }
            let results = await Self.background { list.map { file in Result { try remover.moveToTrash(file) } } }
            let moved = results.compactMap { try? $0.get() }, failed = results.count - moved.count
            let skipped = zip(list, results).compactMap { file, result -> String? in if case .failure(let error) = result { "\(file.name): \(error.localizedDescription)" } else { nil } }
            fileSelection = []
            let word = moved.count == 1 ? "file" : "files"
            record(moved, title: moved.count == 1 ? moved[0].name : "\(moved.count) large files", skipped: skipped)
            notify(failed > 0 ? "\(moved.count) moved to Trash, \(failed) could not be moved" : "\(moved.count) \(word) moved. Empty the Trash to free space.", undo: !moved.isEmpty)
        }
    }

    /// Old editor settings are never deleted, so they are not part of a clean-up.
    func trashOldSettings(_ item: CleanItem) {
        guard !isBusy(item), beginChange() else { return }
        let remover = Remover(home: home)
        Task {
            defer { endChange() }
            switch await Self.background({ Result { try remover.moveOldSettings(item) } }) {
            case .success(let moved): record([moved], title: item.name); notify("\(item.name) moved. Empty the Trash to free space.", undo: true)
            case .failure(let error): notify("\(item.name) was left in place: \(error.localizedDescription).", undo: false)
            }
        }
    }

    /// Updates every page after something moved to the Trash, and remembers how to put it back.
    func record(_ moved: [Remover.Trashed], title: String, skipped: [String] = []) {
        guard !moved.isEmpty else { return }
        func inside(_ path: String) -> Bool { moved.contains { path == $0.path || path.hasPrefix($0.path + "/") } }
        var move = TrashMove(trashed: moved, files: files.filter { inside($0.path) }, items: items.filter { inside($0.path) })
        FrameRate.boost()
        withAnimation(Motion.move) {
            files.removeAll { inside($0.path) }
            items.removeAll { inside($0.path) }
            if fullAccess { items = Self.sorted(items + moved.map { CleanItem(category: .trash, name: $0.name, path: $0.trashPath, bytes: $0.bytes) }) }
        }
        selection.subtract(move.items.map(\.id))
        fileSelection.subtract(move.files.map(\.id))
        for t in moved { move.nodes[t.path] = relocate(from: t.path, to: t.trashPath, bytes: t.bytes, saved: nil) }
        moves.append(move)
        activity.insert(Activity(kind: .trashed, title: title, bytes: moved.reduce(0) { $0 + $1.bytes }, move: move.id, skipped: skipped), at: 0)
        projects.removeAll { inside($0.path) }; tools.removeAll { inside($0.path) }
        treeChanged()
    }
    func log(_ entry: Activity) { activity.insert(entry, at: 0) }

    /// A place the last scan left out is not in the bar's numbers. The map counts it in the part it cannot explain.
    private func counted(_ path: String) -> Bool { !notScanned.contains { path == $0 || path.hasPrefix($0 + "/") } }

    @discardableResult private func relocate(from: String, to: String, bytes: Int64, saved: DiskNode?) -> DiskNode? {
        if counted(from) { raw[segment(of: from)] = max(0, raw[segment(of: from)] - bytes) }
        if counted(to) { raw[segment(of: to)] += bytes }
        guard let tree else { return nil }
        var found: DiskNode?
        if !counted(from) { adjustUnexplained(-bytes) }
        else if let start = mapComponents(from) {
            found = tree.remove(at: start[...])
            if found == nil { tree.subtract(bytes, at: start[...]) }
        }
        let node = found ?? saved ?? DiskNode(name: (from as NSString).lastPathComponent, isDirectory: false, bytes: bytes)
        if !counted(to) { adjustUnexplained(bytes) }
        else if let end = mapComponents(to), end.count > 1 { tree.insert(node.renamed(end.last!), at: end.dropLast()) }
        return node
    }
    private func adjustUnexplained(_ change: Int64) {
        let old = tree?.remove(at: ["System and other", unexplained])?.bytes ?? 0
        if old + change > 0 { tree?.insert(DiskNode(name: unexplained, isDirectory: false, bytes: old + change), at: ["System and other"]) }
    }

    /// Puts back one move, the newest unless told otherwise.
    func undoTrash(_ id: UUID? = nil) {
        guard let at = id == nil ? moves.indices.last : moves.firstIndex(where: { $0.id == id }), beginChange() else { return }
        let last = moves.remove(at: at)
        let remover = Remover(home: home)
        Task {
            defer { endChange() }
            let results = await Self.background { last.trashed.map { t in (t, Result { try remover.restore(t) }) } }
            var back: [Remover.Trashed] = [], retry: [Remover.Trashed] = [], lost: [Remover.Trashed] = [], why = ""
            for (item, result) in results {
                switch result {
                case .success: back.append(item)
                case .failure(let error):
                    why = error.localizedDescription
                    // A thing that is gone, or was replaced by something else, can never be put back.
                    if (error as? RemovalError)?.canRetry == true { retry.append(item) } else { lost.append(item) }
                }
            }
            func returned(_ path: String) -> Bool { back.contains { path == $0.path || path.hasPrefix($0.path + "/") } }
            FrameRate.boost()
            withAnimation(Motion.move) {
                let gone = Set(back.map(\.trashPath))
                items = Self.sorted(items.filter { !gone.contains($0.path) } + last.items.filter { returned($0.path) })
                files = (files + last.files.filter { returned($0.path) }).sorted { $0.bytes > $1.bytes }
                toast = nil
            }
            for t in back { relocate(from: t.trashPath, to: t.path, bytes: t.bytes, saved: last.nodes[t.path]) }
            treeChanged()
            if !back.isEmpty { activity.insert(Activity(kind: .restored, title: back.count == 1 ? back[0].name : "\(back.count) items", bytes: back.reduce(0) { $0 + $1.bytes }), at: 0) }
            if appsLoaded, last.trashed.contains(where: { $0.path.hasSuffix(".app") }) { loadApps() }
            guard let stuck = (retry + lost).first else { return }
            // Goes to the back of the line, so it never stands in the way of older moves.
            if !retry.isEmpty { moves.insert(TrashMove(id: last.id, trashed: retry, files: last.files, items: last.items, nodes: last.nodes), at: 0) }
            notify(lost.isEmpty ? "\(stuck.name) could not be put back: \(why). In the Trash, right-click it and choose Put Back." : "\((lost.first ?? stuck).name) is no longer in the Trash.", undo: false)
        }
    }

    func notify(_ text: String, undo: Bool) {
        let new = Toast(text: text, undo: undo)
        withAnimation(Motion.sheet) { toast = new }
        Task {
            try? await Task.sleep(for: .seconds(8))
            if toast?.id == new.id { withAnimation(Motion.sheet) { toast = nil } }
        }
    }
}
