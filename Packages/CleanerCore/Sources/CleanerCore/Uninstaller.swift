import CoreServices
import Darwin
import Foundation

public struct AppRecord: Identifiable, Hashable, Sendable {
    public enum Protection: Hashable, Sendable { case apple, cleaner, services, unreadable }
    public let path: String, name: String, bundleID: String, version: String
    /// Other names the app may use for its folders.
    let aliases: Set<String>
    /// Identifiers of helpers and extensions inside the app that extend its own identifier.
    let helperIDs: [String]
    public let identity: FileIdentity
    public let lastUsed: Date?
    public var bytes: Int64 = 0
    public var protection: Protection?
    /// Background services the app installed outside itself.
    public var services: [String] = []
    /// Homebrew's name for the app, when Homebrew installed it.
    public var cask: String?
    /// Other installed copies with the same identifier. They share settings and data.
    public var copies: [String] = []
    public var id: String { path }
}

public struct Leftover: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case caches, settings, data }
    public let kind: Kind, path: String
    /// False when only the name matches, so it may belong to something else.
    public let certain: Bool
    public var bytes: Int64 = 0
    let identity: FileIdentity
    public var id: String { path }
}

public struct AppFootprint: Sendable {
    public var items: [Leftover] = []
    /// Things that stay, in plain words.
    public var notes: [String] = []
}

/// Finds installed apps and what they left in the home folder. Moves things to the Trash only, never deletes.
public struct Uninstaller: Sendable {
    public let home: String
    let appFolders: [String], systemLibrary: String, brew: [String]

    public init(home: String) {
        self.init(home: home, appFolders: home == NSHomeDirectory() ? ["/Applications", home + "/Applications"] : [home + "/Applications"])
    }
    init(home: String, appFolders: [String], systemLibrary: String = "/Library", brew: [String] = ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"]) {
        self.home = home; self.appFolders = appFolders; self.systemLibrary = systemLibrary; self.brew = brew
    }

    /// Folders that do not carry the app's identifier, checked by hand. Relative to the home folder.
    static let known: [String: [(Leftover.Kind, String)]] = {
        var map: [String: [(Leftover.Kind, String)]] = [
            "com.google.Chrome": [(.data, "Library/Application Support/Google/Chrome"), (.caches, "Library/Caches/Google/Chrome")],
            "com.brave.Browser": [(.data, "Library/Application Support/BraveSoftware/Brave-Browser"), (.caches, "Library/Caches/BraveSoftware/Brave-Browser")],
            "com.microsoft.edgemac": [(.data, "Library/Application Support/Microsoft Edge"), (.caches, "Library/Caches/Microsoft Edge")],
            "org.mozilla.firefox": [(.data, "Library/Application Support/Firefox"), (.caches, "Library/Caches/Firefox")],
            "com.spotify.client": [(.data, "Library/Application Support/Spotify")],
            "com.figma.Desktop": [(.data, "Library/Application Support/Figma")],
            "com.googlecode.iterm2": [(.data, "Library/Application Support/iTerm2")],
            "com.microsoft.VSCode": [(.data, ".vscode")],
            "dev.zed.Zed": [(.data, "Library/Application Support/Zed"), (.caches, "Library/Caches/Zed"), (.caches, "Library/Logs/Zed")],
        ]
        for (folder, ids) in Catalog.chromium { map[ids[0], default: []].append((.data, "Library/Application Support/" + folder)) }
        return map
    }()
    /// JetBrains names its folders after the product and version.
    static let jetBrains = ["com.jetbrains.phpstorm": "PhpStorm", "com.jetbrains.pycharm": "PyCharm", "com.jetbrains.pycharm.ce": "PyCharmCE", "com.jetbrains.webstorm": "WebStorm",
        "com.jetbrains.intellij": "IntelliJIdea", "com.jetbrains.intellij.ce": "IdeaIC", "com.jetbrains.goland": "GoLand", "com.jetbrains.clion": "CLion", "com.jetbrains.rider": "Rider",
        "com.jetbrains.rubymine": "RubyMine", "com.jetbrains.datagrip": "DataGrip", "com.jetbrains.rustrover": "RustRover"]
    /// Names shared by many apps from one maker, never matched by name.
    static let vendors: Set<String> = ["google", "microsoft", "adobe", "apple", "jetbrains", "mozilla", "bravesoftware", "openai", "caches", "logs", "app store", "music", "xcode"]

    // MARK: Finding apps

    /// Every installed app, without sizes. `extraCopies` are other locations macOS knows for an identifier.
    public func apps(extraCopies: @Sendable (String) -> [String] = { _ in [] }) -> [AppRecord] {
        var paths: [String] = []
        for folder in appFolders {
            for entry in list(folder) where !entry.hasPrefix(".") {
                let path = folder + "/" + entry
                if entry.hasSuffix(".app") { paths.append(path) }
                else if Self.isFolder(path) { paths += list(path).filter { $0.hasSuffix(".app") && !$0.hasPrefix(".") }.map { path + "/" + $0 } }
            }
        }
        var found = paths.compactMap(read)
        let casks = casks(), services = services()
        for i in found.indices {
            let app = found[i]
            let same = found.filter { $0.bundleID == app.bundleID && $0.path != app.path }.map(\.path)
            let extra = app.bundleID.isEmpty ? [] : extraCopies(app.bundleID).compactMap(Self.resolve).filter { $0 != app.path && !$0.contains("/.Trash/") && Self.isFolder($0) }
            found[i].copies = app.bundleID.isEmpty ? [] : Set(same + extra).sorted()
            found[i].cask = casks[app.path]
            guard found[i].protection == nil else { continue }
            found[i].services = background(of: app, services)
            if !found[i].services.isEmpty || app.bundleID == "com.docker.docker" { found[i].protection = .services }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The identifiers of everything installed right now. Quick enough to ask before each move.
    private func identifiers() -> Set<String> {
        var found = Set<String>()
        for folder in appFolders { for entry in list(folder) {
            let path = folder + "/" + entry
            for app in entry.hasSuffix(".app") ? [path] : list(path).filter({ $0.hasSuffix(".app") }).map({ path + "/" + $0 }) {
                if let id = Self.info(app)["CFBundleIdentifier"] as? String { found.insert(id) }
            }
        } }
        return found
    }

    private func read(_ path: String) -> AppRecord? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        let name = String((path as NSString).lastPathComponent.dropLast(4)), plist = Self.info(path), id = plist["CFBundleIdentifier"] as? String ?? ""
        var helpers = Set<String>()
        for folder in ["PlugIns", "Extensions", "XPCServices", "Helpers", "Library/LoginItems", "Frameworks"] {
            for entry in list(path + "/Contents/" + folder) where ["app", "appex", "xpc"].contains((entry as NSString).pathExtension) {
                if let helper = Self.info(path + "/Contents/\(folder)/\(entry)")["CFBundleIdentifier"] as? String, helper.hasPrefix(id + "."), Self.isIdentifier(helper) { helpers.insert(helper) }
            }
        }
        let aliases = [name, plist["CFBundleName"] as? String, plist["CFBundleDisplayName"] as? String, plist["CFBundleExecutable"] as? String].compactMap { $0 }
        let used = MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
        var app = AppRecord(path: path, name: name, bundleID: id, version: plist["CFBundleShortVersionString"] as? String ?? "", aliases: Set(aliases),
                            helperIDs: helpers.sorted(), identity: FileIdentity(inode: UInt64(info.st_ino), device: info.st_dev), lastUsed: used)
        if id.lowercased().hasPrefix("com.apple.") || info.st_flags & UInt32(SF_RESTRICTED) != 0 || name == "Safari" { app.protection = .apple }
        else if id == "com.mehedee.cleaner" { app.protection = .cleaner }
        else if !Self.isIdentifier(id) { app.protection = .unreadable }
        return app
    }

    /// Parts the app installed outside itself that keep running without it.
    /// `place` is where the app is now, which may already be the Trash.
    private func background(of app: AppRecord, _ services: [Service], at place: String? = nil) -> [String] {
        Array(Set(services.filter { service in
            service.programs.contains { $0.hasPrefix(app.path + "/") } || service.label == app.bundleID || service.label.hasPrefix(app.bundleID + ".")
        }.map(\.label) + privileged(place ?? app.path) + list((place ?? app.path) + "/Contents/Library/SystemExtensions").filter { $0.hasSuffix(".systemextension") })).sorted()
    }

    private struct Service { let label: String; let programs: [String] }

    private func services() -> [Service] {
        [systemLibrary + "/LaunchDaemons", systemLibrary + "/LaunchAgents", home + "/Library/LaunchAgents"].flatMap { folder in
            list(folder).filter { $0.hasSuffix(".plist") }.map { entry in
                let plist = NSDictionary(contentsOfFile: folder + "/" + entry)
                let programs = [plist?["Program"] as? String].compactMap { $0 } + ((plist?["ProgramArguments"] as? [String])?.prefix(1) ?? [])
                return Service(label: plist?["Label"] as? String ?? String(entry.dropLast(6)), programs: programs)
            }
        }
    }

    /// Helper tools the app declared and macOS installed for it.
    private func privileged(_ bundle: String) -> [String] {
        let declared = (Self.info(bundle)["SMPrivilegedExecutables"] as? [String: Any])?.keys.map { $0 } ?? []
        return declared.filter { var s = stat(); return lstat(systemLibrary + "/PrivilegedHelperTools/" + $0, &s) == 0 }
    }

    private func casks() -> [String: String] {
        var map: [String: String] = [:]
        for room in brew { for cask in list(room) { for version in list("\(room)/\(cask)") { for entry in list("\(room)/\(cask)/\(version)") where entry.hasSuffix(".app") {
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: "\(room)/\(cask)/\(version)/\(entry)"), Self.isCaskName(cask) { map[target] = cask }
        } } } }
        return map
    }

    // MARK: Finding what an app left behind

    /// What `app` keeps in the home folder. Empty when another copy still needs it.
    /// Folders in `skipping` are not even looked into, because that alone can make macOS ask for permission.
    public func footprint(of app: AppRecord, among others: [AppRecord], measure: Bool = true, skipping: Set<String> = []) -> AppFootprint {
        var result = AppFootprint()
        guard app.protection == nil, Self.isIdentifier(app.bundleID) else { return result }
        guard app.copies.isEmpty else {
            result.notes.append("Another copy is installed at \(app.copies[0].replacingOccurrences(of: home, with: "~")), so shared settings and data stay.")
            return result
        }
        let rivals = others.filter { $0.path != app.path }, taken = Set(rivals.map(\.bundleID))
        var seen = Set<String>()
        func skipped(_ relative: String) -> Bool { skipping.contains { home + "/" + relative == $0 || (home + "/" + relative).hasPrefix($0 + "/") } }
        func entries(_ folder: String) -> [String] { skipped(folder) ? [] : list(home + "/" + folder) }
        func add(_ kind: Leftover.Kind, _ relative: String, certain: Bool = true) {
            var info = stat()
            guard !skipped(relative), seen.insert(relative.lowercased()).inserted, !Self.isProtected(relative), lstat(home + "/" + relative, &info) == 0,
                  info.st_mode & S_IFMT != S_IFLNK else { return }
            result.items.append(Leftover(kind: kind, path: home + "/" + relative, certain: certain, identity: FileIdentity(inode: UInt64(info.st_ino), device: info.st_dev)))
        }
        // `names` are exact entries of a folder, so a match never depends on capital letters.
        func match(_ kind: Leftover.Kind, _ folder: String, _ names: Set<String>, certain: Bool = true) {
            for entry in entries(folder) where names.contains(entry) { add(kind, folder + "/" + entry, certain: certain) }
        }
        let ids = Set([app.bundleID] + app.helperIDs.filter { !taken.contains($0) })
        match(.caches, "Library/Caches", Set(ids.flatMap { [$0, $0 + ".ShipIt"] }))
        match(.caches, "Library/Logs", ids)
        match(.settings, "Library/Preferences", Set(ids.map { $0 + ".plist" }))
        for entry in entries("Library/Preferences/ByHost") where entry.hasSuffix(".plist") {
            // "<identifier>.<hardware UUID>.plist"
            let stem = String(entry.dropLast(6)), id = String(stem.dropLast(37))
            if stem.count > 37, UUID(uuidString: String(stem.suffix(36))) != nil, ids.contains(id) { add(.settings, "Library/Preferences/ByHost/" + entry) }
        }
        match(.settings, "Library/Saved Application State", Set(ids.map { $0 + ".savedState" }))
        match(.data, "Library/Application Support", ids)
        match(.data, "Library/Containers", ids)
        match(.data, "Library/Application Scripts", ids)
        match(.data, "Library/HTTPStorages", Set(ids.flatMap { [$0, $0 + ".binarycookies"] }))
        match(.data, "Library/WebKit", ids)
        match(.data, "Library/Cookies", Set(ids.map { $0 + ".binarycookies" }))

        for (kind, path) in Self.known[app.bundleID] ?? [] {
            add(kind, path)
            if kind == .data, Catalog.chromium[(path as NSString).lastPathComponent] != nil { match(.caches, path, Catalog.chromiumCaches) }
        }
        if let product = Self.jetBrains[app.bundleID.lowercased()] {
            for (kind, folder) in [(Leftover.Kind.data, "Library/Application Support/JetBrains"), (.caches, "Library/Caches/JetBrains"), (.caches, "Library/Logs/JetBrains")] {
                for entry in entries(folder) where entry.hasPrefix(product) && entry.dropFirst(product.count).first?.isNumber == true
                    && entry.dropFirst(product.count).allSatisfy({ $0.isNumber || $0 == "." }) { add(kind, folder + "/" + entry) }
            }
        }
        // A matching name is only a hint.
        let rivalNames = Set(rivals.flatMap(\.aliases)), known = Set(Self.known.filter { $0.key != app.bundleID }.values.flatMap { $0.map(\.1) })
        let names = app.aliases.filter { $0.count >= 3 && !rivalNames.contains($0) && !Self.vendors.contains($0.lowercased()) }
        for (kind, folder) in [(Leftover.Kind.data, "Library/Application Support"), (.caches, "Library/Caches"), (.caches, "Library/Logs")] {
            match(kind, folder, names.filter { !known.contains(folder + "/" + $0) }, certain: false)
        }
        let groups = entries("Library/Group Containers").filter { entry in ids.contains { entry == "group." + $0 || entry.hasPrefix("group." + $0 + ".") || entry.hasSuffix("." + $0) } }
        if !["LaunchAgents", "LaunchDaemons", "LoginItems"].allSatisfy({ list(app.path + "/Contents/Library/" + $0).isEmpty }) {
            result.notes.append("It has built-in background parts. They go with the app, and a restart clears anything still running.")
        }
        if !groups.isEmpty { result.notes.append("Storage shared between apps stays: \(groups.joined(separator: ", ")).") }
        if measure { for i in result.items.indices { result.items[i].bytes = DiskScanner.measure(result.items[i].path) } }
        return result
    }

    /// Docker keeps every container, image and database here. Cleaner never moves it, or anything above or inside it.
    static func isProtected(_ relative: String) -> Bool {
        let docker = "library/containers/com.docker.docker", path = relative.lowercased()
        return path == docker || path.hasPrefix(docker + "/") || docker.hasPrefix(path + "/")
    }

    // MARK: Moving

    /// Moves the app itself. Throws `needsFinder` when macOS wants a password.
    public func moveApp(_ app: AppRecord) throws -> Remover.Trashed {
        let info = try check(app)
        return try Remover.trash(app.path, info, bytes: app.bytes)
    }

    /// Confirms that `app` is still the app that was shown, in a place apps live.
    @discardableResult public func check(_ app: AppRecord) throws -> stat {
        guard app.protection == nil, app.path.hasSuffix(".app"), !app.path.split(separator: "/").contains("..") else { throw RemovalError.notAllowed }
        let parent = (app.path as NSString).deletingLastPathComponent, above = (parent as NSString).deletingLastPathComponent
        guard appFolders.contains(parent) || appFolders.contains(above) && !parent.hasSuffix(".app") else { throw RemovalError.notAllowed }
        guard Self.resolve(parent) == parent else { throw RemovalError.linkedFolder }
        var info = stat()
        guard lstat(app.path, &info) == 0 else { throw RemovalError.last }
        guard info.st_mode & S_IFMT == S_IFDIR, FileIdentity(inode: UInt64(info.st_ino), device: info.st_dev) == app.identity,
              Self.info(app.path)["CFBundleIdentifier"] as? String == app.bundleID else { throw RemovalError.changed }
        // It may have installed a background service since the list was made.
        guard background(of: app, services()).isEmpty else { throw RemovalError.tool("It now has background services. Use its own uninstaller") }
        return info
    }

    /// True while any program inside the app is running, including helpers without a window.
    public static func isRunning(_ app: AppRecord) -> Bool {
        var pids = [pid_t](repeating: 0, count: max(64, Int(proc_listallpids(nil, 0)) + 64))
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        return pids.prefix(max(0, count)).contains { OpenFiles.program($0)?.hasPrefix(app.path + "/") == true }
    }

    /// Confirms a move macOS made on our behalf.
    public func confirm(_ app: AppRecord, movedTo path: String) throws -> Remover.Trashed {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw RemovalError.last }
        guard FileIdentity(inode: UInt64(info.st_ino), device: info.st_dev) == app.identity else { throw RemovalError.changed }
        return Remover.Trashed(path: app.path, trashPath: path, bytes: app.bytes, inode: app.identity.inode, device: app.identity.device)
    }

    /// Finds the app in the Trash after someone moved it there in Finder. Only the very same app counts.
    public func findInTrash(_ app: AppRecord) -> Remover.Trashed? {
        let trash = home + "/.Trash/", own = (app.path as NSString).lastPathComponent
        return ([own] + list(trash)).lazy.map { trash + $0 }.first { FileIdentity(of: $0) == app.identity }
            .flatMap { try? confirm(app, movedTo: $0) }
    }

    /// Moves what the user picked, but only once the app is gone and only if a fresh look still links it to the app.
    /// `others` must be a fresh inventory. `copies` asks macOS again before every single move, so a copy that turned up
    /// meanwhile keeps its data, and so does a separate app that uses the same identifier as one of the app's helpers. `bundle` is where the app is now.
    public func moveLeftovers(_ picked: [Leftover], of app: AppRecord, among others: [AppRecord], bundle: String? = nil, copies: (String) -> [String] = { _ in [] }, isRunning: () -> Bool = { false }) -> (moved: [Remover.Trashed], problems: [String]) {
        var moved: [Remover.Trashed] = [], problems: [String] = [], info = stat()
        guard lstat(app.path, &info) != 0, errno == ENOENT else { return ([], ["\(app.name) is still installed"]) }
        let trash = home + "/.Trash/"
        /// Why nothing more may be moved, or nil.
        func isInstalled(_ id: String, _ installed: Set<String>) -> Bool {
            installed.contains(id) || copies(id).contains { $0 != app.path && !$0.hasPrefix(app.path + "/") && !$0.hasPrefix(trash) && Self.isFolder($0) }
        }
        func blocked(_ installed: Set<String>) -> String? {
            if isInstalled(app.bundleID, installed) { return "Another copy of \(app.name) uses these files" }
            return background(of: app, services(), at: bundle).isEmpty ? nil : "\(app.name) still has background services installed, so its files stay. Use its own uninstaller"
        }
        if others.contains(where: { $0.bundleID == app.bundleID }) { return ([], ["Another copy of \(app.name) uses these files"]) }
        let now = Dictionary(footprint(of: app, among: others, measure: false).items.map { ($0.path, $0.identity) }, uniquingKeysWith: { a, _ in a })
        let remover = Remover(home: home)
        for item in picked {
            // Moving a folder also moves everything in it.
            if picked.contains(where: { item.path.hasPrefix($0.path + "/") }) { continue }
            let name = item.path.replacingOccurrences(of: home, with: "~")
            let installed = identifiers()
            if let reason = blocked(installed) { problems.append(reason); break }
            if app.helperIDs.contains(where: { $0 != app.bundleID && (item.path as NSString).lastPathComponent.contains($0) && isInstalled($0, installed) }) {
                problems.append("\(name): another app uses this"); continue
            }
            do {
                guard !isRunning() else { throw RemovalError.inUse }
                guard now[item.path] == item.identity else { throw RemovalError.changed }
                let parts = item.path.dropFirst(home.count + 1).split(separator: "/", omittingEmptySubsequences: false)
                let parent = try remover.openParent(of: parts)
                defer { close(parent) }
                var s = stat()
                guard fstatat(parent, String(parts.last!), &s, AT_SYMLINK_NOFOLLOW) == 0 else { throw RemovalError.last }
                guard FileIdentity(inode: UInt64(s.st_ino), device: s.st_dev) == item.identity else { throw RemovalError.changed }
                moved.append(try Remover.trash(item.path, s, bytes: item.bytes))
            } catch RemovalError.missing { continue }
            catch RemovalError.needsFinder { problems.append("\(name): macOS protects this") }
            catch { problems.append("\(name): \(error.localizedDescription)") }
        }
        return (moved, problems)
    }

    // MARK: Small helpers

    private func list(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
    private static func isFolder(_ path: String) -> Bool { var s = stat(); return lstat(path, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR }
    private static func resolve(_ path: String) -> String? { guard let real = realpath(path, nil) else { return nil }; defer { free(real) }; return String(cString: real) }
    private static func info(_ bundle: String) -> [String: Any] {
        for place in ["/Contents/Info.plist", "/Info.plist"] { if let plist = NSDictionary(contentsOfFile: bundle + place) as? [String: Any] { return plist } }
        return [:]
    }
    /// A full reverse-domain name, so a broken app can never match whole folders.
    static func isIdentifier(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && !id.lowercased().hasPrefix("com.apple.") && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } }
    }
    private static func isCaskName(_ name: String) -> Bool { name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.@+".contains($0)) } }
}
