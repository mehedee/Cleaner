import Darwin
import Foundation

/// Safe storage that apps keep outside the usual cache folder. A folder name alone proves nothing ("Cache" could be a saved
/// game), so the folder around it has to look like the data folder of an app built on Chromium. `Catalog` uses these rules to
/// find things and `Remover` repeats them right before deleting.
enum HiddenStorage {
    static let support = "Library/Application Support"
    /// Rebuilt by the app itself. Never holds sign-ins, documents or website data.
    static let caches: [String: String] = [
        "Cache": "page cache", "Code Cache": "compiled scripts", "GPUCache": "graphics cache", "DawnGraphiteCache": "graphics cache", "DawnWebGPUCache": "graphics cache",
    ]
    /// Not yet proven on a real app, so these wait for a review.
    static let unproven: [String: String] = [
        "ShaderCache": "graphics cache", "GrShaderCache": "graphics cache", "GraphiteDawnCache": "graphics cache", "DawnCache": "graphics cache",
        "component_crx_cache": "component downloads", "extensions_crx_cache": "extension downloads",
    ]
    /// What Chromium keeps in a data folder. One of the first group and two in all are needed.
    private static let strong: Set<String> = ["Local State", "Preferences", "Cookies", "Local Storage", "Network Persistent State", "TransportSecurity"]
    private static let weak: Set<String> = ["Network", "Session Storage", "IndexedDB", "Service Worker", "SharedStorage", "Shared Dictionary", "DIPS", "Trust Tokens", "First Run", "Last Version", "SingletonLock", "blob_storage", "Crashpad"]
    static let logDays = 7.0

    struct Place { let category: CategoryID, detail: String, data: String, app: String }

    static func names(_ path: String) -> Set<String>? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return (try? FileManager.default.contentsOfDirectory(atPath: path)).map(Set.init)
    }
    static func isData(_ names: Set<String>) -> Bool { let sure = names.intersection(strong).count; return sure > 0 && sure + names.intersection(weak).count > 1 }

    /// What the item at `relative` is, or nil when it is not something Cleaner may offer. Paths are relative to the home folder.
    static func place(_ relative: String, home: String) -> Place? {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4, relative.hasPrefix(support + "/"), !parts[2].hasPrefix("com.apple."), parts[2] != "Cleaner" else { return nil }
        let name = parts.last!, parent = parts[parts.count - 2], up: Int, category: CategoryID, detail: String
        switch (parent, name) {
        case ("Service Worker", "CacheStorage"): (up, category, detail) = (2, .offline, "offline website data")
        case ("Service Worker", "ScriptCache"): (up, category, detail) = (2, .hidden, "compiled scripts")
        case ("Crashpad", "completed"): (up, category, detail) = (2, .logs, "crash reports")
        case ("logs", _), ("Logs", _): (up, category, detail) = (2, .logs, "old logs")
        default:
            guard let words = caches[name] ?? unproven[name] else { return nil }
            (up, category, detail) = (1, caches[name] == nil ? .temporary : .hidden, words)
        }
        func folder(_ count: Int) -> String { parts.prefix(count).joined(separator: "/") }
        func proven(_ count: Int) -> Bool { names(home + "/" + folder(count)).map(isData) == true }
        let depth = parts.count - up
        guard depth >= 3, proven(depth), up == 1 || names(home + "/" + folder(depth + 1)) != nil else { return nil }
        if detail == "old logs", !isOld(home + "/" + relative) { return nil }
        // The outermost data folder belongs to the app itself. If anything has that open, the app is running.
        return Place(category: category, detail: detail, data: folder(depth), app: folder((3...depth).first(where: proven) ?? depth))
    }

    /// True when nothing inside was changed for a week. Anything unreadable counts as new.
    private static func isOld(_ path: String) -> Bool {
        let limit = Date.now.addingTimeInterval(-logDays * 86_400)
        func old(_ path: String) -> Bool { var s = stat(); return lstat(path, &s) == 0 && Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec)) < limit }
        guard old(path) else { return false }
        guard names(path) != nil else { return true }
        guard let inside = FileManager.default.enumerator(atPath: path) else { return false }
        for case let entry as String in inside where !old(path + "/" + entry) { return false }
        return true
    }

    /// Every place worth offering, with its path relative to the home folder.
    static func find(home: String) -> [(path: String, place: Place)] {
        var found: [(String, Place)] = []
        func look(_ folder: String, _ depth: Int, inData: Bool) {
            guard let entries = names(home + "/" + folder) else { return }
            let data = isData(entries)
            if data {
                let logs = ["logs", "Logs"].filter(entries.contains).flatMap { log in (names("\(home)/\(folder)/\(log)") ?? []).map { log + "/" + $0 } }
                for entry in Array(caches.keys) + Array(unproven.keys) + ["Service Worker/ScriptCache", "Service Worker/CacheStorage", "Crashpad/completed"] + logs {
                    let path = folder + "/" + entry
                    var info = stat()
                    if lstat(home + "/" + path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK, let place = place(path, home: home) { found.append((path, place)) }
                }
            }
            // Profiles and partitions sit a few folders down. A folder with a great many entries is content, not structure.
            guard depth < (data || inData ? 5 : 3), entries.count < 400 else { return }
            for entry in entries where !entry.hasPrefix(".") && caches[entry] == nil && unproven[entry] == nil && !strong.contains(entry) && !weak.contains(entry) && !["logs", "Logs"].contains(entry) {
                look(folder + "/" + entry, depth + 1, inData: data || inData)
            }
        }
        for entry in names(home + "/" + support) ?? [] where !entry.hasPrefix(".") && !entry.hasPrefix("com.apple.") && entry != "Cleaner" { look(support + "/" + entry, 1, inData: false) }
        return found.sorted { $0.0 < $1.0 }
    }

    // MARK: Containers

    /// The container folder of a sandboxed app when `relative` is one entry of its cache folder.
    static func container(_ relative: String) -> (category: CategoryID, folder: String, id: String)? {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 6, parts[0] == "Library", !parts[parts.count - 1].hasPrefix("com.apple."), !parts.last!.hasPrefix("."), allowed(parts[2]) else { return nil }
        if parts.count == 7, parts[1] == "Containers", Array(parts[3...5]) == ["Data", "Library", "Caches"], Uninstaller.isIdentifier(parts[2]) { return (.hidden, parts.prefix(3).joined(separator: "/"), parts[2]) }
        if parts.count == 6, parts[1] == "Group Containers", Array(parts[3...4]) == ["Library", "Caches"] { return (.offline, parts.prefix(3).joined(separator: "/"), parts[2]) }
        return nil
    }
    /// Apple's own containers, and tools that keep whole machines in theirs, are never looked into.
    private static func allowed(_ id: String) -> Bool { let id = id.lowercased(); return !["com.apple.", "docker", "orbstack", "utmapp", "com.mehedee.cleaner"].contains { id.contains($0) } }

    static func findContainers(home: String) -> [(path: String, category: CategoryID, folder: String, id: String)] {
        [("Library/Containers", "/Data/Library/Caches"), ("Library/Group Containers", "/Library/Caches")].flatMap { root, inside in
            (names(home + "/" + root) ?? []).sorted().filter(allowed).flatMap { id in
                (names("\(home)/\(root)/\(id)\(inside)") ?? []).sorted().compactMap { entry in
                    let path = "\(root)/\(id)\(inside)/\(entry)"
                    return container(path).map { (path, $0.category, $0.folder, $0.id) }
                }
            }
        }
    }

    /// The compiler's cache sits beside the temporary folder macOS assigned to this account. This one path, nothing around it.
    static func compilerCache(temp: String?) -> String? {
        guard let temp, temp.hasSuffix("/T"), temp.count > 3 else { return nil }
        return temp.dropLast(2) + "/C/clang/ModuleCache"
    }
}
