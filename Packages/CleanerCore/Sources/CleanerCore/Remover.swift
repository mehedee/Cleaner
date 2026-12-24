import Darwin
import Foundation

public enum RemovalError: Error, Equatable, LocalizedError {
    case notAllowed, linkedFolder, missing, changed, inUse, otherVolume, needsFinder, cloud, left(String), tool(String), system(Int32)
    public var errorDescription: String? {
        switch self {
        case .notAllowed: "This location is protected"
        case .linkedFolder: "A folder in the path is a link"
        case .missing: "Already gone"
        case .changed: "Changed since the scan"
        case .inUse: "The app is open"
        case .otherVolume: "On another disk"
        case .needsFinder: "macOS needs your password for this"
        case .cloud: "Synced with iCloud, so it would also go from your other devices"
        case .left(let path): "Something new took its name, so the rest is now at \((path as NSString).abbreviatingWithTildeInPath)"
        case .tool(let text): text
        case .system(let code): String(cString: strerror(code))
        }
    }
    /// The reason the last system call failed. Only a name that is truly not there counts as gone.
    static var last: RemovalError { errno == ENOENT ? .missing : .system(errno) }
    /// The message for something that could not get its own name back, otherwise nil.
    public var leftover: String? { if case .left = self { errorDescription } else { nil } }
    /// True when trying the same thing again could still work.
    public var canRetry: Bool { switch self { case .missing, .changed, .notAllowed, .left: false; default: true } }
}

/// The only code in the app that deletes anything. It re-checks every path when it runs and refuses anything outside the list below.
public struct Remover: Sendable {
    public let home: String
    /// The per-user temporary folder, fully resolved. Outside the home folder, things are only deleted from here and from the compiler cache beside it.
    public let temp: String?
    let holders: @Sendable ([String]) -> [String: Set<String>]?
    public init(home: String, temp: String? = nil) { self.init(home: home, temp: temp, holders: OpenFiles.holders) }
    init(home: String, temp: String? = nil, holders: @escaping @Sendable ([String]) -> [String: Set<String>]?) { self.home = home; self.temp = temp; self.holders = holders }

    /// Throws when a program has something open in any of `folders`, or when that cannot be told.
    private func checkUnused(_ folders: String...) throws { try checkUnused(folders) }
    private func checkUnused(_ folders: [String]) throws {
        guard let open = holders(folders), open.isEmpty else { throw RemovalError.inUse }
    }

    /// Folders whose direct children may be deleted.
    static let parents: [CategoryID: [String]] = [
        .appCaches: ["Library/Caches", "Library/Caches/Google", "Library/Caches/BraveSoftware"],
        .xcode: ["Library/Developer/Xcode/DerivedData"],
        .logs: ["Library/Logs"],
        .editors: ["Library/Caches/Google"],
        .simulators: ["iOS", "watchOS", "tvOS", "visionOS"].map { "Library/Developer/Xcode/\($0) DeviceSupport" },
        .trash: [".Trash"],
    ]

    /// Throws unless `item` is exactly the kind of path its category allows.
    public func validate(_ item: CleanItem) throws {
        if let temp, item.path.hasPrefix(temp + "/") {
            let name = String(item.path.dropFirst(temp.count + 1))
            guard temp.hasPrefix("/"), temp.count > 1, item.category == .temporary, item.removal == .delete, !name.contains("/") else { throw RemovalError.notAllowed }
            var s = stat()
            guard lstat(item.path, &s) == 0 else { throw RemovalError.last }
            guard Catalog.isAbandoned(temp, name), !(OpenFiles.names(in: temp)?.contains(name) ?? true) else { throw RemovalError.inUse }
            return
        }
        if item.category == .compiler {
            guard let cache = HiddenStorage.compilerCache(temp: temp), item.path == cache, item.removal == .delete else { throw RemovalError.notAllowed }
            try checkUnused(cache)
            close(try openPlace(cache).parent)
            return
        }
        let prefix = home + "/"
        guard home.count > 1, item.path.hasPrefix(prefix), item.category != .docker else { throw RemovalError.notAllowed }
        let relative = String(item.path.dropFirst(prefix.count))
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw RemovalError.notAllowed }
        let parent = parts.dropLast().joined(separator: "/"), name = String(parts.last!)

        switch (item.category, item.removal) {
        case (_, .none): throw RemovalError.notAllowed
        case (.simulators, .simulator(let udid)):
            guard home == NSHomeDirectory(), parent == "Library/Developer/CoreSimulator/Devices", name == udid, UUID(uuidString: udid) != nil else { throw RemovalError.notAllowed }
        case (_, .simulator): throw RemovalError.notAllowed
        case (.oldSettings, .trash):
            guard parent == Editors.settings else { throw RemovalError.notAllowed }
            close(try openParent(of: parts))
            guard Editors(home: home).old(in: parent).contains(name) else { throw RemovalError.notAllowed }
            try checkUnused(Editors(home: home).places(of: name))
        case (.oldSettings, _), (_, .trash): throw RemovalError.notAllowed
        case (.editors, _) where parent == Editors.caches:
            var info = stat()
            guard lstat(item.path, &info) == 0 else { throw RemovalError.last }
            guard info.st_mode & S_IFMT != S_IFLNK else { throw RemovalError.linkedFolder }
            if item.old, !Editors(home: home).old(in: parent).contains(name) { throw RemovalError.changed }
            try checkUnused(Editors(home: home).places(of: name))
        case (.editors, _) where parent == Editors.extensions:
            guard Editors(home: home).unusedExtensions().contains(name) else { throw RemovalError.notAllowed }
            // VS Code keeps its data folder open, not every extension.
            try checkUnused(home + "/" + parent, home + "/" + Editors.codeData)
        case (.packages, _):
            guard Catalog.packageCaches.contains(where: { $0.1 == relative }) else { throw RemovalError.notAllowed }
            if Catalog.runFrom.contains(relative) { try checkUnused(item.path) }
        case (.hidden, _), (.offline, _),
             (.logs, _) where relative.hasPrefix(HiddenStorage.support + "/"),
             (.temporary, _) where relative.hasPrefix(HiddenStorage.support + "/"):
            if let container = HiddenStorage.container(relative) {
                guard container.category == item.category else { throw RemovalError.notAllowed }
                try checkUnused(home + "/" + container.folder)
            } else {
                guard let place = HiddenStorage.place(relative, home: home), place.category == item.category else { throw RemovalError.notAllowed }
                if Self.hasLiveLock(home + "/" + place.app) { throw RemovalError.inUse }
                try checkUnused(home + "/" + place.app)
            }
        case (.temporary, _):
            guard Catalog.toolCaches.contains(where: { $0.1 == relative }) else { throw RemovalError.notAllowed }
        case (.appCaches, _) where parts.count == 4 && relative.hasPrefix("Library/Application Support/"):
            guard Catalog.chromium[String(parts[2])] != nil, Catalog.chromiumCaches.contains(name) else { throw RemovalError.notAllowed }
            if Self.hasLiveLock(home + "/" + parent) { throw RemovalError.inUse }
        case (.nodeModules, _):
            guard name == "node_modules", parts.count >= 2, parts[0] != "Library", !parts.contains(where: { $0.hasPrefix(".") }),
                  parts.filter({ $0 == "node_modules" }).count == 1,
                  FileManager.default.fileExists(atPath: home + "/" + parent + "/package.json") else { throw RemovalError.notAllowed }
        default:
            guard Self.parents[item.category]?.contains(parent) == true else { throw RemovalError.notAllowed }
            if item.category == .appCaches {
                let guarded = name.hasPrefix("com.apple.") || ["Google", "JetBrains", "BraveSoftware"].contains(name)
                    || (parent.hasSuffix("Google") && name.hasPrefix("AndroidStudio"))
                if guarded { throw RemovalError.notAllowed }
            }
        }
        _ = try close(openParent(of: parts))
    }

    public struct Outcome: Sendable, Equatable {
        public let bytes: Int64
        /// False when some files could not be removed or the user pressed Stop.
        public let complete: Bool
        public var error: RemovalError?
        /// True once anything at all was removed for good.
        public var touched = false
    }

    /// Deletes the item and reports the bytes removed. `stop` is checked between files.
    public func remove(_ item: CleanItem, stop: @escaping @Sendable () -> Bool = { false }) throws -> Outcome {
        guard item.removal != .trash else { throw RemovalError.notAllowed }
        try validate(item)
        if case .simulator(let udid) = item.removal {
            let size = DiskScanner.measure(item.path)
            // Measuring takes a while, so this comes right before Xcode is asked.
            var s = stat()
            guard lstat(item.path, &s) == 0 else { throw RemovalError.last }
            guard let shown = item.identity, shown == FileIdentity(s) else { throw RemovalError.changed }
            try Self.runSimctl(["delete", udid])
            guard lstat(item.path, &s) != 0, errno == ENOENT else { throw RemovalError.tool("Xcode could not delete this simulator") }
            return Outcome(bytes: size, complete: true)
        }
        let (parent, name) = try openPlace(item.path)
        defer { close(parent) }
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw RemovalError.last }
        // A disk attached at this very spot is not part of the cache.
        var above = stat()
        guard fstat(parent, &above) == 0, info.st_dev == above.st_dev else { throw RemovalError.otherVolume }
        // Caches get rebuilt in place all the time. Anything that needs a decision must still be what was shown.
        if item.category.safety != .safe { guard let shown = item.identity, shown == FileIdentity(info) else { throw RemovalError.changed } }
        var run = Run(device: above.st_dev, personal: item.category == .trash, stop: stop)
        let entry = Unfinished(item: item, staged: run.staged, identity: FileIdentity(info))
        note(entry)
        // The record only stays when something is still under the private name.
        defer { var rest = stat(); if fstatat(parent, run.staged, &rest, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT { forget(entry) } }
        try run.start(parent, name, info)
        if let error = run.firstError, !run.touched { throw error }
        return Outcome(bytes: run.bytes, complete: run.firstError == nil && !stop(), error: run.firstError, touched: run.touched)
    }

    /// The opened folder that holds `path`, and the name inside it.
    func openPlace(_ path: String) throws -> (parent: Int32, name: String) {
        func parts(_ base: String) -> [Substring] { path.dropFirst(base.count + 1).split(separator: "/", omittingEmptySubsequences: false) }
        if let temp, path == HiddenStorage.compilerCache(temp: temp) {
            let base = String(temp.dropLast(2)), rest = parts(base)
            return (try openParent(of: rest, from: base), String(rest.last!))
        }
        if let temp, path.hasPrefix(temp + "/") {
            let parent = open(temp, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard parent >= 0 else { throw RemovalError.system(errno) }
            return (parent, String(path.dropFirst(temp.count + 1)))
        }
        guard home.count > 1, path.hasPrefix(home + "/") else { throw RemovalError.notAllowed }
        let rest = parts(home)
        guard !rest.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw RemovalError.notAllowed }
        return (try openParent(of: rest), String(rest.last!))
    }

    /// Opens each folder from the home folder down without following links, so a swapped-in link cannot redirect a delete.
    func openParent(of parts: [Substring], from base: String? = nil) throws -> Int32 {
        var fd = open(base ?? home, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw RemovalError.system(errno) }
        var base = stat()
        fstat(fd, &base)
        for part in parts.dropLast() {
            let next = openat(fd, String(part), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let code = errno
            close(fd)
            guard next >= 0 else { throw code == ELOOP || code == ENOTDIR ? RemovalError.linkedFolder : code == ENOENT ? .missing : .system(code) }
            fd = next
            var here = stat()
            fstat(fd, &here)
            guard here.st_dev == base.st_dev else { close(fd); throw RemovalError.otherVolume }
        }
        return fd
    }

    /// Chromium apps leave a link named after the process that has the folder open.
    static func hasLiveLock(_ folder: String) -> Bool {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: folder + "/SingletonLock"),
              let pid = target.split(separator: "-").last.flatMap({ pid_t($0) }), pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    struct Run {
        let device: dev_t
        /// The Trash holds the user's own files, so each one is checked under a private name, at more than twice the time.
        /// Files inside caches and dependencies can be made again and are checked in place.
        let personal: Bool
        let stop: () -> Bool
        var bytes: Int64 = 0
        var touched = false
        var firstError: RemovalError?
        /// The folders being worked in, outermost first.
        private var trail: [(parent: Int32, name: String, identity: FileIdentity)] = []
        private var moved = false
        let staged = Remover.prefix + UUID().uuidString

        init(device: dev_t, personal: Bool, stop: @escaping @Sendable () -> Bool) { self.device = device; self.personal = personal; self.stop = stop }

        /// Deletes the approved item. It first gets a private name, so nothing that later appears under its old name is touched,
        /// and whatever is left when the user presses Stop or something fails gets its own name back.
        mutating func start(_ parent: Int32, _ name: String, _ info: stat) throws {
            if stop() { return }
            guard info.st_mode & S_IFMT == S_IFDIR else { try eraseFile(parent, name, info); return }
            guard renameatx_np(parent, name, parent, staged, UInt32(RENAME_EXCL)) == 0 else { throw RemovalError.last }
            guard Self.identity(parent, staged) == FileIdentity(info) else { throw putBack(parent, name) ?? .changed }
            erase(parent, staged, info)
            if Self.identity(parent, staged) == FileIdentity(info), let error = putBack(parent, name) { note(error) }
        }

        /// A file cannot be held open while its name is removed, so it gets a private name too, which is checked before anything is lost.
        mutating func eraseFile(_ parent: Int32, _ name: String, _ info: stat) throws {
            guard renameatx_np(parent, name, parent, staged, UInt32(RENAME_EXCL)) == 0 else { throw RemovalError.last }
            guard Self.identity(parent, staged) == FileIdentity(info), inPlace() else { throw putBack(parent, name) ?? .changed }
            guard unlinkat(parent, staged, 0) == 0 else {
                let code = errno
                throw putBack(parent, name) ?? .system(code)
            }
            touched = true
            if info.st_nlink <= 1 { bytes += Int64(info.st_blocks) * 512 }
        }

        /// Everything below an opened folder is reached through that folder, so a folder swapped in under the same name is never entered.
        mutating func erase(_ parent: Int32, _ name: String, _ info: stat) {
            if stop() { return }
            guard info.st_dev == device else { note(.otherVolume); return }
            guard info.st_mode & S_IFMT == S_IFDIR else {
                if personal {
                    do { try eraseFile(parent, name, info) } catch { note(error as? RemovalError ?? .changed) }
                } else if Self.identity(parent, name) != FileIdentity(info) || !inPlace() { note(.changed) }
                else if unlinkat(parent, name, 0) == 0 { touched = true; if info.st_nlink <= 1 { bytes += Int64(info.st_blocks) * 512 } } else { note(.system(errno)) }
                return
            }
            var fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if fd < 0, errno == EACCES, Self.identity(parent, name) == FileIdentity(info) {
                fchmodat(parent, name, 0o700, AT_SYMLINK_NOFOLLOW)
                fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            guard fd >= 0 else { note(.system(errno)); return }
            var opened = stat()
            guard fstat(fd, &opened) == 0, FileIdentity(opened) == FileIdentity(info) else { close(fd); note(.changed); return }
            trail.append((parent, name, FileIdentity(info)))
            defer { trail.removeLast() }
            if info.st_mode & S_IWUSR == 0 { fchmod(fd, 0o700) } // read-only folders, such as Go modules
            guard let dir = fdopendir(fd) else { note(.system(errno)); close(fd); return }
            var names: [String] = []
            while let entry = readdir(dir) {
                let child = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) } }
                if child != "." && child != ".." { names.append(child) }
            }
            for child in names where !moved {
                var s = stat()
                if fstatat(fd, child, &s, AT_SYMLINK_NOFOLLOW) == 0 { erase(fd, child, s) }
            }
            closedir(dir)
            guard !moved, !stop() else { return }
            guard inPlace() else { note(.changed); return }
            if unlinkat(parent, name, AT_REMOVEDIR) != 0 { note(.system(errno)) }
        }

        /// False once any folder on the way down was moved or replaced, for example when someone takes it back out of the Trash.
        private mutating func inPlace() -> Bool {
            if !trail.allSatisfy({ Self.identity($0.parent, $0.name) == $0.identity }) { moved = true }
            return !moved
        }

        private static func identity(_ parent: Int32, _ name: String) -> FileIdentity? {
            var now = stat()
            return fstatat(parent, name, &now, AT_SYMLINK_NOFOLLOW) == 0 ? FileIdentity(now) : nil
        }

        /// Returns where it is now when its old name was taken in the meantime.
        private func putBack(_ parent: Int32, _ name: String) -> RemovalError? {
            if renameatx_np(parent, staged, parent, name, UInt32(RENAME_EXCL)) == 0 { return nil }
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let folder = fcntl(parent, F_GETPATH, &buffer) == 0 ? buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } : ""
            return .left(folder + "/" + staged)
        }

        mutating func note(_ error: RemovalError) { if case .left = error { firstError = error } else if firstError == nil { firstError = error } }
    }

    static func runSimctl(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw RemovalError.tool("Xcode tools are not available") }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw RemovalError.tool("Xcode could not delete this simulator") }
    }

    // MARK: Moving to the Trash

    /// Something that now sits in the Trash, with enough detail to put exactly that thing back.
    public struct Trashed: Sendable, Hashable {
        public let path: String, trashPath: String, bytes: Int64
        /// Set when it came from the Large Files list.
        public var file: LargeFile?
        let inode: UInt64, device: Int32
        public var name: String { (path as NSString).lastPathComponent }
        public init(path: String, trashPath: String, bytes: Int64, inode: UInt64, device: Int32, file: LargeFile? = nil) {
            self.path = path; self.trashPath = trashPath; self.bytes = bytes; self.inode = inode; self.device = device; self.file = file
        }
    }

    /// Moves a personal file to the Trash after confirming it is still the file that was scanned.
    public func moveToTrash(_ file: LargeFile) throws -> Trashed {
        let parts = try personalParts(file.path)
        let info = try identify(parts)
        guard info.st_mode & S_IFMT == S_IFREG, UInt64(info.st_ino) == file.inode, info.st_dev == file.device else { throw RemovalError.changed }
        var moved = try Self.trash(file.path, info, bytes: file.bytes)
        moved.file = file
        return moved
    }

    /// The main folders of an account. Their contents may be moved, the folders themselves may not.
    public static let mainFolders: Set<String> = ["Applications", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Sites",
        "Projects", "Developer", "Code", "src", "dev", "repos", "workspace", "www", "git", "GitHub", "Herd", "Dropbox", "OneDrive", "Google Drive"]
    private static let mainLowercased = Set(mainFolders.map { $0.lowercased() })

    private func personalParts(_ path: String) throws -> [Substring] {
        let prefix = home + "/"
        guard home.count > 1, path.hasPrefix(prefix) else { throw RemovalError.notAllowed }
        let parts = path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard let first = parts.first, first.lowercased() != "library", !parts.contains(where: { $0.isEmpty || $0.hasPrefix(".") }) else { throw RemovalError.notAllowed }
        return parts
    }

    private func identify(_ parts: [Substring]) throws -> stat {
        let parent = try openParent(of: parts)
        defer { close(parent) }
        var info = stat()
        guard fstatat(parent, String(parts.last!), &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw RemovalError.last }
        return info
    }

    /// Throws when the map must not offer "Move to Trash" for this path. Returns the item's identity otherwise.
    @discardableResult public func checkOwn(_ path: String) throws -> FileIdentity { FileIdentity(try examineOwn(path)) }

    private func examineOwn(_ path: String) throws -> stat {
        let parts = try personalParts(path)
        if parts.count == 1, Self.mainLowercased.contains(parts[0].lowercased()) { throw RemovalError.notAllowed }
        // Apps have their own page, and a project's dependencies only make sense as a whole.
        guard !parts.contains(where: { $0.lowercased().hasSuffix(".app") }), !parts.dropLast().contains("node_modules") else { throw RemovalError.notAllowed }
        let info = try identify(parts)
        guard [S_IFREG, S_IFDIR].contains(info.st_mode & S_IFMT), info.st_uid == getuid() || home != NSHomeDirectory() else { throw RemovalError.notAllowed }
        // Nothing from inside a package such as a photo library, or from inside a hidden folder.
        var folder = home
        for part in parts {
            folder += "/" + part
            let values = try? URL(fileURLWithPath: folder).resourceValues(forKeys: [.isPackageKey, .isHiddenKey, .isUbiquitousItemKey])
            if values?.isHidden == true || (folder != path && values?.isPackage == true) { throw RemovalError.notAllowed }
            if values?.isUbiquitousItem == true { throw RemovalError.cloud }
        }
        var base = stat()
        guard lstat(home, &base) == 0, info.st_dev == base.st_dev, info.st_mode & S_IFMT != S_IFDIR || !Self.containsMount(path) else { throw RemovalError.otherVolume }
        return info
    }

    /// Moves one of the user's own files or folders to the Trash.
    public func trashOwn(_ path: String, expecting identity: FileIdentity, bytes: Int64) throws -> Trashed {
        let info = try examineOwn(path)
        guard FileIdentity(info) == identity else { throw RemovalError.changed }
        return try Self.trash(path, info, bytes: bytes)
    }

    /// Moves the settings and plugins of an old editor version to the Trash. There is no other way to remove them.
    public func moveOldSettings(_ item: CleanItem) throws -> Trashed {
        guard item.category == .oldSettings else { throw RemovalError.notAllowed }
        try validate(item)
        let (parent, name) = try openPlace(item.path)
        defer { close(parent) }
        var info = stat(), above = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw RemovalError.last }
        guard fstat(parent, &above) == 0, info.st_dev == above.st_dev else { throw RemovalError.otherVolume }
        guard let shown = item.identity, shown == FileIdentity(info) else { throw RemovalError.changed }
        return try Self.trash(item.path, info, bytes: item.bytes)
    }

    private static func containsMount(_ path: String) -> Bool {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard let list, count > 0 else { return true }
        defer { free(list) }
        return (0..<Int(count)).contains { i in
            withUnsafePointer(to: &list[i].f_mntonname) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }.hasPrefix(path + "/")
        }
    }

    /// macOS resolves the path itself, so the result is checked too: if something else was swapped in, it goes straight back.
    static func trash(_ path: String, _ info: stat, bytes: Int64) throws -> Trashed {
        var destination: NSURL?
        do { try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &destination) }
        catch let error as NSError {
            let code = (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? error.code
            if error.code == NSFileWriteNoPermissionError || error.code == NSFileReadNoPermissionError || code == Int(EACCES) || code == Int(EPERM) { throw RemovalError.needsFinder }
            throw RemovalError.tool(error.localizedDescription)
        }
        guard let moved = destination?.path else { throw RemovalError.tool("macOS did not say where it went. Look in the Trash") }
        return try confirm(path, moved, info, bytes: bytes)
    }

    static func confirm(_ path: String, _ moved: String, _ info: stat, bytes: Int64) throws -> Trashed {
        var now = stat()
        guard lstat(moved, &now) == 0 else { throw RemovalError.last }
        guard now.st_ino == info.st_ino, now.st_dev == info.st_dev else {
            _ = renamex_np(moved, path, UInt32(RENAME_EXCL))
            throw RemovalError.changed
        }
        return Trashed(path: path, trashPath: moved, bytes: bytes, inode: UInt64(now.st_ino), device: now.st_dev)
    }

    /// Puts a trashed item back. Fails rather than overwriting something new at the old location.
    public func restore(_ trashed: Trashed) throws {
        var now = stat()
        guard lstat(trashed.trashPath, &now) == 0 else { throw RemovalError.last }
        guard UInt64(now.st_ino) == trashed.inode, now.st_dev == trashed.device else { throw RemovalError.changed }
        guard renamex_np(trashed.trashPath, trashed.path, UInt32(RENAME_EXCL)) == 0 else { throw RemovalError.system(errno) }
    }
}

public struct FileIdentity: Hashable, Sendable {
    public let inode: UInt64, device: Int32
    init(inode: UInt64, device: Int32) { self.inode = inode; self.device = device }
    init(_ info: stat) { inode = UInt64(info.st_ino); device = info.st_dev }
    init?(of path: String) { var info = stat(); guard lstat(path, &info) == 0 else { return nil }; self.init(info) }
}
