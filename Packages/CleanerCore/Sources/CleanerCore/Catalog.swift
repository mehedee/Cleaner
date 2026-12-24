import Darwin
import Foundation

public enum Safety: String, Sendable { case safe, review, locked }

public enum CategoryID: String, CaseIterable, Sendable, Identifiable {
    case appCaches, hidden, compiler, xcode, packages, offline, logs, editors, oldSettings, simulators, nodeModules, temporary, trash, docker
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appCaches: "App caches"
        case .hidden: "Hidden inside apps"
        case .compiler: "Compiler cache"
        case .offline: "Offline website data"
        case .xcode: "Xcode build data"
        case .packages: "Package caches"
        case .logs: "Logs"
        case .editors: "Editors"
        case .oldSettings: "Old editor settings"
        case .simulators: "Simulators and devices"
        case .nodeModules: "Unused node_modules"
        case .temporary: "Temporary files"
        case .trash: "Trash"
        case .docker: "Docker"
        }
    }

    public var explanation: String {
        switch self {
        case .appCaches: "Temporary files. Apps rebuild them when needed."
        case .hidden: "Caches that apps keep next to your data. They refill as you use the app."
        case .compiler: "Kept in a hidden system folder. Your next build will take longer, once."
        case .offline: "May hold unsent work or offline copies. Check that you are online and synced."
        case .xcode: "Your next build will take longer, once."
        case .packages: "Downloaded again on the next install."
        case .logs: "You may still need these to look into a problem."
        case .editors: "Caches that may hold your local edit history, and extensions nothing uses."
        case .oldSettings: "Settings and plugins of versions you no longer have. They go to the Trash, with Undo."
        case .simulators: "Simulator apps and their data will be lost."
        case .nodeModules: "In projects you have not touched for a while."
        case .temporary: "Not used for a day, plus downloads kept by apps and command-line tools."
        case .trash: "Emptying is permanent."
        case .docker: "May hold databases. Clean it from Docker itself."
        }
    }

    public var safety: Safety {
        switch self {
        case .appCaches, .hidden, .compiler, .xcode, .packages: .safe
        case .offline, .logs, .editors, .oldSettings, .simulators, .nodeModules, .temporary, .trash: .review
        case .docker: .locked
        }
    }
}

public enum Removal: Hashable, Sendable {
    case delete
    /// Simulators are registered with Xcode, so Xcode's own tool has to remove them.
    case simulator(udid: String)
    /// Only ever moved to the Trash, so it can be put back.
    case trash
    case none
}

public struct CleanItem: Identifiable, Hashable, Sendable {
    public let category: CategoryID
    public let name: String
    public let path: String
    public var bytes: Int64
    public let removal: Removal
    /// Bundle identifiers of apps that use this data.
    public let owners: [String]
    /// Something to know before removing it.
    public let note: String?
    /// Shown as a version nothing uses any more, which must still be true when it is removed.
    let old: Bool
    public var id: String { path }
    /// What was at `path` when it was found, so something that took its place later is never removed instead.
    let identity: FileIdentity?

    public init(category: CategoryID, name: String, path: String, bytes: Int64 = 0, removal: Removal = .delete, owners: [String] = [], note: String? = nil, old: Bool = false) {
        identity = FileIdentity(of: path)
        self.category = category; self.name = name; self.path = path; self.bytes = bytes; self.removal = removal; self.owners = owners; self.note = note; self.old = old
    }
}

/// Knows which locations hold data that can be rebuilt. Anything not listed here is never offered.
public struct Catalog: Sendable {
    public let home: String
    /// False when macOS would interrupt with a permission prompt for protected folders.
    public let fullAccess: Bool

    /// The per-user temporary folder, fully resolved. Nil leaves it out.
    public let temp: String?

    /// Which programs have something open in the given folders. Nil when that cannot be told.
    let holders: @Sendable ([String]) -> [String: Set<String>]?

    public init(home: String, fullAccess: Bool, temp: String? = nil) { self.init(home: home, fullAccess: fullAccess, temp: temp, holders: OpenFiles.holders) }
    init(home: String, fullAccess: Bool, temp: String? = nil, holders: @escaping @Sendable ([String]) -> [String: Set<String>]?) {
        self.home = home; self.fullAccess = fullAccess; self.temp = temp; self.holders = holders
    }

    /// The per-user temporary folder macOS assigned to this account.
    public static func systemTemp() -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0, let real = realpath(buffer, nil) else { return nil }
        defer { free(real) }
        let path = String(cString: real)
        return path.hasPrefix("/private/var/folders/") && path.hasSuffix("/T") ? path : nil
    }

    /// Apps built on Chromium, with their data folder and the apps that use it. The folder name alone proves nothing
    /// ("Cache" could be someone's saved game), so only these exact folders are searched for caches.
    static let chromium: [String: [String]] = [
        "Slack": ["com.tinyspeck.slackmacgap"], "Code": ["com.microsoft.VSCode"], "Code - Insiders": ["com.microsoft.VSCodeInsiders"],
        "VSCodium": ["com.vscodium"], "Cursor": ["com.todesktop.230313mzl4w4u92"], "Antigravity": ["com.google.antigravity"],
        "Postman": ["com.postmanlabs.mac"], "Insomnia": ["com.insomnia.app"], "Signal": ["org.whispersystems.signal-desktop"],
        "MongoDB Compass": ["com.mongodb.compass"], "obsidian": ["md.obsidian"], "draw.io": ["com.jgraph.drawio.desktop"],
        "Claude": ["com.anthropic.claudefordesktop"], "Codex": ["com.openai.codex"], "t3code-v2": ["com.t3tools.t3code"],
        "tabby": ["org.tabby"], "discord": ["com.hnc.Discord"], "Notion": ["notion.id"],
        "another-redis-desktop-manager": ["me.qii404.another-redis-desktop-manager"],
        "Docker Desktop": ["com.docker.docker", "com.electron.dockerdesktop"],
    ]
    static let chromiumCaches: Set<String> = ["Cache", "Code Cache", "GPUCache", "CachedData", "CachedExtensionVSIXs"]
    /// Folders whose tools download their contents again. Others may hold sign-ins, so they are not offered.
    static let toolCaches: [(String, String)] = [
        ("Codex runtimes", ".cache/codex-runtimes"), ("Node", ".cache/node"), ("yt-dlp", ".cache/yt-dlp"), ("Puppeteer browsers", ".cache/puppeteer"),
        ("pre-commit", ".cache/pre-commit"), ("pip", ".cache/pip"), ("Hugging Face models", ".cache/huggingface/hub"), ("PyTorch", ".cache/torch"),
        ("Selenium", ".cache/selenium"), ("Yarn", ".cache/yarn"), ("pnpm", ".cache/pnpm"), ("Zed", ".cache/zed"), ("gitstatus", ".cache/gitstatus"),
        ("npx tools", ".npm/_npx"), ("Maven packages", ".m2/repository"), ("NuGet packages", ".nuget/packages"), ("NuGet downloads", ".local/share/NuGet/http-cache"), ("Dart packages", ".pub-cache/hosted"),
    ]

    static let packageCaches: [(String, String)] = [
        ("Homebrew", "Library/Caches/Homebrew"), ("npm", ".npm/_cacache"), ("Yarn", "Library/Caches/Yarn"),
        ("Bun", ".bun/install/cache"), ("Gradle", ".gradle/caches"), ("CocoaPods", "Library/Caches/CocoaPods"),
        ("Swift packages", "Library/Caches/org.swift.swiftpm"), ("Composer", "Library/Caches/composer"),
        ("Composer", ".composer/cache"), ("pip", "Library/Caches/pip"), ("uv", ".cache/uv"), ("Go builds", "Library/Caches/go-build"),
        ("Cargo downloads", ".cargo/registry/cache"), ("Playwright browsers", "Library/Caches/ms-playwright"),
        ("Cypress", "Library/Caches/Cypress"), ("Gradle versions", ".gradle/wrapper/dists"), ("Go modules", "go/pkg/mod/cache/download"),
    ]
    /// Vendor folders that hold several apps' caches, with the app that owns each one.
    static let vendors: [String: [String: String]] = [
        "Google": ["Chrome": "com.google.Chrome"],
        "BraveSoftware": ["Brave-Browser": "com.brave.Browser"],
    ]
    static let owners: [String: [String]] = [
        "Microsoft Edge": ["com.microsoft.edgemac"], "Firefox": ["org.mozilla.firefox"], "Mozilla": ["org.mozilla.firefox"],
        "Docker Desktop": ["com.docker.docker"], "Zed": ["dev.zed.Zed"], "Codex": ["com.openai.codex"],
    ]
    static let smallest: Int64 = 1_000_000
    /// Package folders that programs keep running from, so nothing may have them open.
    static let runFrom: Set<String> = [".gradle/wrapper/dists"]
    /// Who uses a data folder that does not carry the app's identifier.
    private static let browsers = ["Google/Chrome": "com.google.Chrome", "BraveSoftware/Brave-Browser": "com.brave.Browser", "Microsoft Edge": "com.microsoft.edgemac"]

    private func list(_ relative: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: home + "/" + relative)) ?? []).sorted()
    }
    private func exists(_ relative: String) -> Bool { var s = stat(); return lstat(home + "/" + relative, &s) == 0 }

    /// Every candidate except `node_modules`, which the full scan finds. Sizes are not measured yet.
    public func candidates() -> [CleanItem] {
        var items: [CleanItem] = []
        let claimed = Set(Self.packageCaches.map(\.1))
        for (name, path) in Self.packageCaches where exists(path) {
            items.append(CleanItem(category: .packages, name: name, path: home + "/" + path))
        }
        for entry in list("Library/Caches") {
            let relative = "Library/Caches/" + entry
            // Apple's own caches are managed by macOS.
            if entry.hasPrefix(".") || entry.hasPrefix("com.apple.") || claimed.contains(relative) || Self.appleNames.contains(entry) { continue }
            if entry == "JetBrains" { continue }
            if entry == "Google" {
                for sub in list(relative) where !sub.hasPrefix(".") {
                    if sub.hasPrefix("AndroidStudio") {
                        items.append(CleanItem(category: .editors, name: sub, path: "\(home)/\(relative)/\(sub)", owners: ["com.google.android.studio"]))
                    } else if let owner = Self.vendors[entry]?[sub] {
                        items.append(CleanItem(category: .appCaches, name: "Google " + sub, path: "\(home)/\(relative)/\(sub)", owners: [owner]))
                    }
                }
                continue
            }
            if let apps = Self.vendors[entry] {
                for sub in list(relative) where apps[sub] != nil {
                    items.append(CleanItem(category: .appCaches, name: sub.replacingOccurrences(of: "-", with: " "),
                                           path: "\(home)/\(relative)/\(sub)", owners: [apps[sub]!]))
                }
                continue
            }
            items.append(CleanItem(category: .appCaches, name: Self.readable(entry), path: home + "/" + relative,
                                   owners: Self.owners[entry] ?? (entry.contains(".") ? [entry] : [])))
        }
        items += editors()
        for (folder, owners) in Self.chromium.sorted(by: { $0.key < $1.key }) {
            for cache in list("Library/Application Support/" + folder) where Self.chromiumCaches.contains(cache) {
                items.append(CleanItem(category: .appCaches, name: "\(folder), \(cache)", path: "\(home)/Library/Application Support/\(folder)/\(cache)", owners: owners))
            }
        }
        items += hidden(besides: Set(items.map(\.path)))
        for (name, path) in Self.toolCaches where exists(path) {
            items.append(CleanItem(category: .temporary, name: name, path: home + "/" + path))
        }
        if let temp {
            let open = OpenFiles.names(in: temp), entries = open == nil ? [] : (try? FileManager.default.contentsOfDirectory(atPath: temp)) ?? []
            for entry in entries.sorted() where open?.contains(entry) == false && Self.isAbandoned(temp, entry) {
                items.append(CleanItem(category: .temporary, name: entry, path: temp + "/" + entry))
            }
        }
        for entry in list("Library/Developer/Xcode/DerivedData") where !entry.hasPrefix(".") {
            // "MyApp-abcdefghijklmnopqrstuvwxyzab" reads better without its hash.
            let parts = entry.split(separator: "-")
            let name = parts.count > 1 && parts.last!.count == 28 ? parts.dropLast().joined(separator: "-") : entry
            items.append(CleanItem(category: .xcode, name: name, path: "\(home)/Library/Developer/Xcode/DerivedData/\(entry)", owners: ["com.apple.dt.Xcode"]))
        }
        for entry in list("Library/Logs") where !entry.hasPrefix(".") {
            items.append(CleanItem(category: .logs, name: entry == "DiagnosticReports" ? "Crash reports" : Self.readable(entry),
                                   path: "\(home)/Library/Logs/\(entry)"))
        }
        for platform in ["iOS", "watchOS", "tvOS", "visionOS"] {
            for entry in list("Library/Developer/Xcode/\(platform) DeviceSupport") where !entry.hasPrefix(".") {
                items.append(CleanItem(category: .simulators, name: "Device support \(entry)",
                                       path: "\(home)/Library/Developer/Xcode/\(platform) DeviceSupport/\(entry)", owners: ["com.apple.dt.Xcode"]))
            }
        }
        for udid in list("Library/Developer/CoreSimulator/Devices") where UUID(uuidString: udid) != nil {
            let folder = "\(home)/Library/Developer/CoreSimulator/Devices/\(udid)"
            guard let plist = NSDictionary(contentsOfFile: folder + "/device.plist"), let name = plist["name"] as? String else { continue }
            if (plist["state"] as? Int) == 3 { continue } // booted
            let runtime = (plist["runtime"] as? String)?.split(separator: ".").last.map { " (" + $0.replacingOccurrences(of: "-", with: " ", options: [], range: $0.range(of: "-")).replacingOccurrences(of: "-", with: ".") + ")" } ?? ""
            items.append(CleanItem(category: .simulators, name: name + runtime, path: folder, removal: .simulator(udid: udid), owners: ["com.apple.iphonesimulator"]))
        }
        if fullAccess {
            for entry in list(".Trash") where entry != ".DS_Store" {
                items.append(CleanItem(category: .trash, name: entry, path: "\(home)/.Trash/\(entry)"))
            }
            let docker = "Library/Containers/com.docker.docker/Data"
            if exists(docker) { items.append(CleanItem(category: .docker, name: "Docker storage", path: home + "/" + docker, removal: .none)) }
        }
        return items
    }

    /// JetBrains caches and old settings, and VS Code extensions nothing refers to.
    private func editors() -> [CleanItem] {
        let editors = Editors(home: home), oldCaches = editors.old(in: Editors.caches)
        var items = list(Editors.caches).filter { !$0.hasPrefix(".") && !isLink(Editors.caches + "/" + $0) }.map { name in
            CleanItem(category: .editors, name: Editors.name(name, old: oldCaches.contains(name)), path: "\(home)/\(Editors.caches)/\(name)", note: "May contain Local History", old: oldCaches.contains(name))
        }
        items += editors.old(in: Editors.settings).sorted().map { name in
            CleanItem(category: .oldSettings, name: Editors.name(name, old: true), path: "\(home)/\(Editors.settings)/\(name)", removal: .trash, note: "Settings and plugins", old: true)
        }
        let unused = editors.unusedExtensions()
        // Only while VS Code is closed, and only when that is certain.
        if !unused.isEmpty, holders([Editors.extensions, Editors.codeData].map { home + "/" + $0 })?.isEmpty == true {
            items += unused.map { name in
                CleanItem(category: .editors, name: Editors.isUnfinished(name) ? "Unfinished extension install" : name + ", unused extension", path: "\(home)/\(Editors.extensions)/\(name)",
                          owners: Self.chromium["Code"]!, note: "Not used by VS Code or its profiles")
            }
        }
        return items
    }
    /// The JetBrains items among `items` whose version has something open. All of them when that cannot be told.
    public func openVersions(_ items: [CleanItem]) -> Set<String> {
        let editors = Editors(home: home), parents = [Editors.caches, Editors.settings].map { home + "/" + $0 }
        let places = items.filter { parents.contains(($0.path as NSString).deletingLastPathComponent) }.map { ($0.id, editors.places(of: ($0.path as NSString).lastPathComponent)) }
        guard !places.isEmpty else { return [] }
        guard let open = holders(places.flatMap(\.1)) else { return Set(places.map(\.0)) }
        return Set(places.filter { $0.1.contains { open[$0] != nil } }.map(\.0))
    }
    private func isLink(_ relative: String) -> Bool { var s = stat(); return lstat(home + "/" + relative, &s) != 0 || s.st_mode & S_IFMT == S_IFLNK }

    /// Storage apps keep out of sight. An app that is open keeps its items on the list, but only when it is known which app that is.
    private func hidden(besides listed: Set<String>) -> [CleanItem] {
        var found = HiddenStorage.find(home: home).map { path, place in
            let app = String(place.app.dropFirst(HiddenStorage.support.count + 1)), top = Self.browsers[app] == nil ? String(app.prefix { $0 != "/" }) : (app as NSString).lastPathComponent, profile = (place.data as NSString).lastPathComponent
            let part = place.data == place.app ? "" : profile.count > 24 ? " (profile)" : " (\(profile))", detail = place.detail == "old logs" ? (path as NSString).lastPathComponent : place.detail
            return (path: path, category: place.category, folder: place.app, name: "\(Self.readable(top))\(part), \(detail)", owners: Self.chromium[app] ?? Self.browsers[app].map { [$0] } ?? [])
        }
        if fullAccess { found += HiddenStorage.findContainers(home: home).map { ($0.path, $0.category, $0.folder, "\(Self.readable($0.id)), \($0.category == .hidden ? "app container" : "shared container")", $0.category == .hidden ? [$0.id] : []) } }
        found.removeAll { listed.contains(home + "/" + $0.path) }
        let compiler = HiddenStorage.compilerCache(temp: temp).flatMap { FileIdentity(of: $0) == nil ? nil : $0 }
        guard !found.isEmpty || compiler != nil, let open = holders(Array(Set(found.map { home + "/" + $0.folder })) + [compiler].compactMap { $0 }) else { return [] }
        var items = found.compactMap { item -> CleanItem? in
            var owners = Set(item.owners)
            for program in open[home + "/" + item.folder] ?? [] { if let id = Self.app(running: program) { owners.insert(id) } else { return nil } }
            return CleanItem(category: item.category, name: item.name, path: home + "/" + item.path, owners: owners.sorted())
        }
        if let compiler, open[compiler] == nil { items.append(CleanItem(category: .compiler, name: "Clang modules", path: compiler, owners: ["com.apple.dt.Xcode"])) }
        return items
    }

    /// The identifier of the outermost app a program belongs to.
    private static func app(running program: String) -> String? {
        guard let end = program.range(of: ".app/") else { return nil }
        return NSDictionary(contentsOfFile: program[..<end.lowerBound] + ".app/Contents/Info.plist")?["CFBundleIdentifier"] as? String
    }

    /// True when nothing inside a temporary item was read or changed for a day. Anything unreadable, or that another
    /// program may be waiting on (sockets, pipes, locks), counts as in use.
    static func isAbandoned(_ temp: String, _ entry: String, now: Date = .now) -> Bool {
        let lower = entry.lowercased()
        guard !entry.isEmpty, entry != ".", entry != "..", !entry.contains("/"), !lower.hasPrefix("com.apple."), !lower.hasPrefix(".com.apple."),
              lower != "temporaryitems", entry != ".LINKS" else { return false }
        let cutoff = Int(now.timeIntervalSince1970) - 86_400
        var paths: [UnsafeMutablePointer<CChar>?] = [strdup(temp + "/" + entry), nil]
        defer { free(paths[0]) }
        guard let walk = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return false }
        defer { fts_close(walk) }
        errno = 0
        while let node = fts_read(walk) {
            defer { errno = 0 }
            switch Int32(node.pointee.fts_info) {
            case FTS_DP: continue
            case FTS_DNR, FTS_ERR, FTS_NS, FTS_DC: return false
            case FTS_D, FTS_F, FTS_SL, FTS_SLNONE: break
            default: return false
            }
            guard let s = node.pointee.fts_statp?.pointee, s.st_uid == getuid() else { return false }
            let file = Int32(node.pointee.fts_info) == FTS_F, name = (String(cString: node.pointee.fts_path) as NSString).lastPathComponent.lowercased()
            if name.hasSuffix("lock") || name.contains("lockfile") || name.contains(".lock") || name.hasSuffix(".lck") || name.hasSuffix(".pid") { return false }
            // A second name elsewhere means something else may be using the same file.
            if file, s.st_nlink > 1 || access(node.pointee.fts_accpath, R_OK) != 0 { return false }
            // Listing a folder updates its read time, so only files count for that.
            let read = file ? s.st_atimespec.tv_sec : 0
            if max(s.st_mtimespec.tv_sec, s.st_ctimespec.tv_sec, read) > cutoff { return false }
        }
        return errno == 0
    }

    static let appleNames: Set<String> = [
        "CloudKit", "GameKit", "GeoServices", "PassKit", "SiriTTS", "Animoji", "EnergyKit", "FamilyCircle", "Metadata",
        "askpermissiond", "familycircled", "PHTPhenotype", "ARFileCache", "LSMImageCache", "AMSDataMigratorTool", "TrickPlay",
    ]

    static func readable(_ entry: String) -> String {
        let parts = entry.split(separator: ".")
        guard parts.count >= 3, ["com", "org", "io", "net", "dev", "app", "co", "us", "ai", "md"].contains(parts[0].lowercased()) else { return entry }
        let generic: Set<String> = ["client", "app", "desktop", "helper", "mac", "macos"]
        let tail = parts.dropFirst(2).filter { !generic.contains($0.lowercased()) }
        let name = (tail.isEmpty ? [parts[1]] : Array(tail)).joined(separator: " ")
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// Projects whose dependencies have not been needed for `days`.
    public func unusedModules(_ found: [String: Int64], days: Int = 90, now: Date = .now) -> [CleanItem] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return found.compactMap { path, bytes in
            let project = (path as NSString).deletingLastPathComponent
            // Hidden folders and the Library hold tools' own data, such as an assistant's plugins, and are never cleaned here.
            let parts = path.dropFirst(home.count + 1).split(separator: "/")
            guard path.hasPrefix(home + "/"), parts.first != "Library", !parts.contains(where: { $0.hasPrefix(".") }),
                  bytes >= Self.smallest, FileManager.default.fileExists(atPath: project + "/package.json"),
                  Self.lastActivity(project) < cutoff else { return nil }
            return CleanItem(category: .nodeModules, name: (project as NSString).lastPathComponent, path: path, bytes: bytes)
        }.sorted { $0.bytes > $1.bytes }
    }

    static func lastActivity(_ project: String) -> Date {
        var latest = Date.distantPast
        func check(_ path: String) {
            var s = stat()
            if lstat(path, &s) == 0 { latest = max(latest, Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec))) }
        }
        check(project)
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: project)) ?? [] where entry != ".DS_Store" { check(project + "/" + entry) }
        for entry in [".git/index", ".git/HEAD", ".git/logs/HEAD"] { check(project + "/" + entry) }
        return latest
    }

    /// Folders macOS guards with a permission prompt. Skipped until Full Disk Access is on.
    public var protectedFolders: Set<String> {
        guard !fullAccess else { return [] }
        return Set(["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", ".Trash", "Library/Containers", "Library/Group Containers",
                    "Library/Mobile Documents", "Library/CloudStorage", "Library/Mail", "Library/Messages", "Library/Safari", "Library/Calendars",
                    "Library/Photos", "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
                    "Library/Application Support/com.apple.TCC", "Library/Application Support/MobileSync", "Library/Cookies", "Library/HomeKit",
                    "Library/Daemon Containers", "Library/Reminders", "Library/Metadata/CoreSpotlight", "Library/Suggestions", "Library/Biome",
                    "Library/IdentityServices", "Library/Sharing", "Library/Accounts", "Library/PersonalizationPortrait"].map { home + "/" + $0 })
    }
}
