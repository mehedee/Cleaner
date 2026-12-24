import Darwin
import Foundation

/// A delete that was cut off, for example by a crash. What is left still has the private name Cleaner gave it.
public struct Unfinished: Codable, Sendable, Identifiable, Hashable {
    let category: String
    public let name: String
    /// Where it used to be.
    public let path: String
    var staged: String
    let inode: UInt64, device: Int32
    var pid = getpid()
    public var bytes: Int64 = 0
    public var id: String { staged }
    /// Where the rest is now.
    public var now: String { (path as NSString).deletingLastPathComponent + "/" + staged }
    var identity: FileIdentity { FileIdentity(inode: inode, device: device) }

    init(item: CleanItem, staged: String, identity: FileIdentity) {
        category = item.category.rawValue; name = item.name; path = item.path; self.staged = staged; inode = identity.inode; device = identity.device
    }
}

extension Remover {
    static let prefix = ".cleaner-"
    private var journal: String { home + "/Library/Application Support/Cleaner/unfinished.json" }

    private func read() -> [Unfinished] { (try? Data(contentsOf: URL(fileURLWithPath: journal))).flatMap { try? JSONDecoder().decode([Unfinished].self, from: $0) } ?? [] }

    /// Best effort: a full disk is exactly when people clean, so failing to write this must not stop the clean-up.
    private func write(_ list: [Unfinished]) {
        if list.isEmpty { unlink(journal); return }
        try? FileManager.default.createDirectory(atPath: (journal as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? JSONEncoder().encode(list).write(to: URL(fileURLWithPath: journal), options: .atomic)
    }

    // shortcut: two open copies of Cleaner can overwrite each other's entry here, lock the file if that ever becomes normal use
    func note(_ entry: Unfinished) { write(read().filter { $0.staged != entry.staged } + [entry]) }
    func forget(_ entry: Unfinished) { write(read().filter { $0.staged != entry.staged }) }

    /// Leftovers of interrupted deletes. Only things Cleaner itself wrote down, and only while they are still the very same thing.
    public func unfinished() -> [Unfinished] {
        let all = read()
        let kept = all.filter { UUID(uuidString: String($0.staged.dropFirst(Self.prefix.count))) != nil && $0.staged.hasPrefix(Self.prefix) && FileIdentity(of: $0.now) == $0.identity }
        if kept.count != all.count { write(kept) }
        // Another copy of Cleaner may be busy with it right now.
        return kept.filter { $0.pid == getpid() || OpenFiles.program($0.pid) != OpenFiles.program(getpid()) }
    }

    /// Deletes the rest of something the user already chose to delete.
    public func finish(_ entry: Unfinished, stop: @escaping @Sendable () -> Bool = { false }) throws -> Outcome {
        guard unfinished().contains(where: { $0.staged == entry.staged && $0.identity == entry.identity && $0.path == entry.path }) else { throw RemovalError.changed }
        let (parent, _) = try openPlace(entry.path)
        defer { close(parent) }
        var info = stat(), above = stat()
        guard fstatat(parent, entry.staged, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw RemovalError.last }
        guard FileIdentity(info) == entry.identity else { throw RemovalError.changed }
        guard fstat(parent, &above) == 0, info.st_dev == above.st_dev else { throw RemovalError.otherVolume }
        var run = Run(device: above.st_dev, personal: entry.category == CategoryID.trash.rawValue, stop: stop)
        run.erase(parent, entry.staged, info)
        let gone = fstatat(parent, entry.staged, &info, AT_SYMLINK_NOFOLLOW) != 0 && errno == ENOENT
        if gone { forget(entry) }
        return Outcome(bytes: run.bytes, complete: gone, error: run.firstError, touched: run.touched)
    }
}
