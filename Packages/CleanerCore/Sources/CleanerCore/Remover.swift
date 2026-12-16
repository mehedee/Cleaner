import Darwin
import Foundation

public enum RemovalError: Error, Equatable, LocalizedError {
    case notAllowed, linkedFolder, missing, changed, inUse, otherVolume, tool(String), system(Int32)
    public var errorDescription: String? {
        switch self {
        case .notAllowed: "This location is protected"
        case .linkedFolder: "A folder in the path is a link"
        case .missing: "Already gone"
        case .changed: "Changed since the scan"
        case .inUse: "The app is open"
        case .otherVolume: "On another disk"
        case .tool(let text): text
        case .system(let code): String(cString: strerror(code))
        }
    }
}

/// The only code in the app that deletes anything. It re-checks every path when it runs and refuses anything outside the list below.
public struct Remover: Sendable {
    public let home: String
    public init(home: String) { self.home = home }

    /// Folders whose direct children may be deleted.
    static let parents: [CategoryID: [String]] = [
        .appCaches: ["Library/Caches", "Library/Caches/Google", "Library/Caches/BraveSoftware"],
        .xcode: ["Library/Developer/Xcode/DerivedData"],
        .logs: ["Library/Logs"],
        .editors: ["Library/Caches/JetBrains", "Library/Caches/Google"],
        .simulators: ["iOS", "watchOS", "tvOS", "visionOS"].map { "Library/Developer/Xcode/\($0) DeviceSupport" },
        .trash: [".Trash"],
    ]

    /// Throws unless `item` is exactly the kind of path its category allows.
    public func validate(_ item: CleanItem) throws {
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
        case (.packages, _):
            guard Catalog.packageCaches.contains(where: { $0.1 == relative }) else { throw RemovalError.notAllowed }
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
    }

    /// Deletes the item and reports the bytes removed. `stop` is checked between files.
    public func remove(_ item: CleanItem, stop: @escaping @Sendable () -> Bool = { false }) throws -> Outcome {
        try validate(item)
        if case .simulator(let udid) = item.removal {
            let size = DiskScanner.measure(item.path)
            try Self.runSimctl(["delete", udid])
            var s = stat()
            guard lstat(item.path, &s) != 0 else { throw RemovalError.tool("Xcode could not delete this simulator") }
            return Outcome(bytes: size, complete: true)
        }
        let parts = item.path.dropFirst(home.count + 1).split(separator: "/", omittingEmptySubsequences: false)
        let parent = try openParent(of: parts)
        defer { close(parent) }
        var info = stat()
        let name = String(parts.last!)
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw RemovalError.missing }
        var run = Run(device: info.st_dev, stop: stop)
        run.erase(parent, name, info)
        if let error = run.firstError, run.bytes == 0 { throw error }
        return Outcome(bytes: run.bytes, complete: run.firstError == nil && !stop())
    }

    /// Opens each folder from the home folder down without following links, so a swapped-in link cannot redirect a delete.
    private func openParent(of parts: [Substring]) throws -> Int32 {
        var fd = open(home, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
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

    private struct Run {
        let device: dev_t
        let stop: () -> Bool
        var bytes: Int64 = 0
        var firstError: RemovalError?

        init(device: dev_t, stop: @escaping @Sendable () -> Bool) { self.device = device; self.stop = stop }

        mutating func erase(_ parent: Int32, _ name: String, _ info: stat) {
            if stop() { return }
            guard info.st_dev == device else { note(.otherVolume); return }
            guard info.st_mode & S_IFMT == S_IFDIR else {
                if unlinkat(parent, name, 0) == 0 { if info.st_nlink <= 1 { bytes += Int64(info.st_blocks) * 512 } } else { note(.system(errno)) }
                return
            }
            var fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if fd < 0, errno == EACCES {
                fchmodat(parent, name, 0o700, AT_SYMLINK_NOFOLLOW)
                fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            guard fd >= 0 else { note(.system(errno)); return }
            if info.st_mode & S_IWUSR == 0 { fchmod(fd, 0o700) } // read-only folders, such as Go modules
            guard let dir = fdopendir(fd) else { close(fd); return }
            var names: [String] = []
            while let entry = readdir(dir) {
                let child = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) } }
                if child != "." && child != ".." { names.append(child) }
            }
            for child in names {
                var s = stat()
                if fstatat(fd, child, &s, AT_SYMLINK_NOFOLLOW) == 0 { erase(fd, child, s) }
            }
            closedir(dir)
            if !stop(), unlinkat(parent, name, AT_REMOVEDIR) != 0 { note(.system(errno)) }
        }

        mutating func note(_ error: RemovalError) { if firstError == nil { firstError = error } }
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

    // MARK: Personal files

    public struct Trashed: Sendable, Hashable { public let file: LargeFile; public let trashPath: String }

    /// Moves a personal file to the Trash after confirming it is still the file that was scanned.
    public func moveToTrash(_ file: LargeFile) throws -> Trashed {
        let prefix = home + "/"
        guard file.path.hasPrefix(prefix) else { throw RemovalError.notAllowed }
        let parts = file.path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard let first = parts.first, first != "Library", !parts.contains(where: { $0.isEmpty || $0.hasPrefix(".") }) else { throw RemovalError.notAllowed }
        let parent = try openParent(of: parts)
        defer { close(parent) }
        var info = stat()
        guard fstatat(parent, String(parts.last!), &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw RemovalError.missing }
        guard info.st_mode & S_IFMT == S_IFREG, UInt64(info.st_ino) == file.inode, info.st_dev == file.device else { throw RemovalError.changed }
        var destination: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: file.path), resultingItemURL: &destination)
        guard let path = destination?.path else { throw RemovalError.missing }
        return Trashed(file: file, trashPath: path)
    }

    /// Puts a trashed file back. Fails rather than overwriting something new at the old location.
    public func restore(_ trashed: Trashed) throws {
        guard renamex_np(trashed.trashPath, trashed.file.path, UInt32(RENAME_EXCL)) == 0 else { throw RemovalError.system(errno) }
    }
}
