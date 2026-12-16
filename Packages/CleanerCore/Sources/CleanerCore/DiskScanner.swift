import CShim
import Darwin
import Foundation

/// A folder (or a large file) in the scanned tree. Immutable once a scan has finished, apart from `subtract`.
public final class DiskNode: @unchecked Sendable, Identifiable {
    public let name: String
    public let isDirectory: Bool
    public internal(set) var bytes: Int64
    public internal(set) var children: [DiskNode] = []
    unowned(unsafe) let parent: DiskNode?
    let segment: Int

    public init(name: String, isDirectory: Bool = true, bytes: Int64 = 0, children: [DiskNode] = []) {
        self.name = name; self.isDirectory = isDirectory; self.bytes = bytes; self.children = children
        parent = nil; segment = 0
    }

    init(name: String, isDirectory: Bool, bytes: Int64, parent: DiskNode?, segment: Int) {
        self.name = name; self.isDirectory = isDirectory; self.bytes = bytes
        self.parent = parent; self.segment = segment
    }

    /// Adds up sizes from the bottom, sorts, and drops detail too small to show.
    func fold(minimum: Int64) {
        var order: [DiskNode] = [self]
        var i = 0
        while i < order.count { order.append(contentsOf: order[i].children); i += 1 }
        for node in order.reversed() where node.isDirectory {
            for child in node.children { node.bytes += child.bytes }
            node.children = node.children.filter { $0.bytes >= minimum }.sorted { $0.bytes > $1.bytes }
        }
    }

    public func child(_ name: String) -> DiskNode? { children.first { $0.name == name } }

    /// Detaches the item at `components` and takes its size off every folder above it.
    @discardableResult public func remove(at components: ArraySlice<String>) -> DiskNode? {
        guard let first = components.first, let next = child(first) else { return nil }
        let taken: DiskNode?
        if components.count == 1 { taken = next; children.removeAll { $0 === next } } else { taken = next.remove(at: components.dropFirst()) }
        if let taken { bytes = max(0, bytes - taken.bytes); children.sort { $0.bytes > $1.bytes } }
        return taken
    }

    /// Adds an item below `components`, creating folders that were too small to show before.
    public func insert(_ node: DiskNode, at components: ArraySlice<String>) {
        bytes += node.bytes
        if let first = components.first {
            let next = child(first) ?? { let new = DiskNode(name: first); children.append(new); return new }()
            next.insert(node, at: components.dropFirst())
        } else { children.append(node) }
        children.sort { $0.bytes > $1.bytes }
    }

    public func renamed(_ name: String) -> DiskNode { DiskNode(name: name, isDirectory: isDirectory, bytes: bytes, children: children) }

    /// Takes removed bytes off every folder along `components`.
    public func subtract(_ amount: Int64, at components: ArraySlice<String>) {
        bytes = max(0, bytes - amount)
        guard let first = components.first, let next = child(first) else { return }
        next.subtract(amount, at: components.dropFirst())
        children = children.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }
}

public struct LargeFile: Identifiable, Hashable, Sendable {
    public let path: String
    public let bytes: Int64
    public let modified: Date
    public let inode: UInt64
    public let device: Int32
    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
}

public struct ScanProgress: Sendable {
    public var bytes: Int64 = 0
    public var files = 0
    public var segments: [Int64] = []
    public var current = ""
}

public struct ScanRoot: Sendable {
    public let path: String
    /// Maps a path to the overview category its contents count toward.
    public let segment: @Sendable (_ path: String, _ inherited: Int) -> Int
    public init(path: String, segment: @escaping @Sendable (String, Int) -> Int) { self.path = path; self.segment = segment }
}

public struct ScanResult: Sendable {
    public var roots: [String: DiskNode] = [:]
    public var largeFiles: [LargeFile] = []
    /// `node_modules` folders that are not inside another one.
    public var nodeModules: [String: Int64] = [:]
    /// Folders that look like a project's build output or dependencies. Names only, so the caller has to check them.
    public var artifacts: [String: Int64] = [:]
    public var segments: [Int64] = []
    public var files = 0
    public var unreadable = 0
    public var cancelled = false
}

/// Walks folders in parallel with `getattrlistbulk`, the fastest listing call macOS offers.
/// It never follows symbolic links, never leaves the starting volume and never downloads cloud files.
public final class DiskScanner: @unchecked Sendable {
    public struct Options: Sendable {
        public var skip: Set<String> = []
        public var largeFileMinimum: Int64 = 100_000_000
        public var detailMinimum: Int64 = 1_000_000
        public var segmentCount = 1
        /// Large files are only offered from here, never from `Library`, hidden folders, packages or projects' dependencies.
        public var home = ""
        public init() {}
    }

    private struct Job { let path: String; let node: DiskNode; let device: Int32; let personal: Bool; let inModules: Bool }
    private struct FileID: Hashable { let device: Int32; let inode: UInt64 }

    private let options: Options
    private let lock = NSCondition()
    private var queue: [Job] = []
    private var active = 0
    private var stopped = false
    private var linked = Set<FileID>()
    private var progress = ScanProgress()
    private var large: [LargeFile] = []
    private var modules: [(String, DiskNode)] = []
    private var artifacts: [(String, DiskNode)] = []
    private var unreadable = 0
    private var segmentFor: [String: @Sendable (String, Int) -> Int] = [:]

    private static let packages: Set<String> = [
        "app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx", "band", "framework",
        "bundle", "xcarchive", "xcodeproj", "utm", "vmwarevm", "pvm", "aplibrary", "sparsebundle", "rtfd", "pages", "numbers", "key",
    ]

    public init(options: Options) {
        self.options = options
        progress.segments = Array(repeating: 0, count: options.segmentCount)
        _ = cshim_disable_materialization()
    }

    public func cancel() { lock.lock(); stopped = true; lock.broadcast(); lock.unlock() }
    public func snapshot() -> ScanProgress { lock.lock(); defer { lock.unlock() }; return progress }

    /// Blocks until every root is measured or `cancel` is called.
    public func run(_ roots: [ScanRoot]) -> ScanResult {
        var top: [(String, DiskNode)] = []
        for root in roots {
            var info = stat()
            guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, !options.skip.contains(root.path) else { continue }
            let segment = root.segment(root.path, 0)
            let node = DiskNode(name: (root.path as NSString).lastPathComponent, isDirectory: true, bytes: 0, parent: nil, segment: segment)
            top.append((root.path, node))
            segmentFor[root.path] = root.segment
            queue.append(Job(path: root.path, node: node, device: info.st_dev,
                             personal: root.path == options.home, inModules: false))
        }
        let classify = roots.map { ($0.path, $0.segment) }
        let workers = max(4, min(16, ProcessInfo.processInfo.activeProcessorCount))
        DispatchQueue.concurrentPerform(iterations: workers) { _ in self.work(classify) }

        var result = ScanResult()
        result.cancelled = stopped
        for (path, node) in top { node.fold(minimum: options.detailMinimum); result.roots[path] = node }
        for (path, node) in modules { result.nodeModules[path] = node.bytes }
        for (path, node) in artifacts { result.artifacts[path] = node.bytes }
        result.largeFiles = large.sorted { $0.bytes > $1.bytes }
        result.segments = progress.segments
        result.files = progress.files
        result.unreadable = unreadable
        return result
    }

    private final class Listing {
        var own: Int64 = 0
        var files = 0
        var folders: [(String, Int64)] = []
        var big: [(String, cshim_entry)] = []
        var hard: [(Int64, FileID)] = []
        let device: Int32
        let threshold: Int64
        init(device: Int32, threshold: Int64) { self.device = device; self.threshold = threshold }
    }

    private func work(_ classify: [(String, @Sendable (String, Int) -> Int)]) {
        let size = 256 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }
        while let job = next() {
            let listing = Listing(device: job.device, threshold: options.largeFileMinimum)
            let fd = open(job.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            var failed = fd < 0
            if fd >= 0 {
                let code = cshim_list(fd, buffer, size, { entry, context in
                    let e = entry!.pointee
                    let out = Unmanaged<Listing>.fromOpaque(context!).takeUnretainedValue()
                    if e.error != 0 { return }
                    if e.type == UInt32(CSHIM_DIR) {
                        // Other volumes and cloud-only folders are left alone.
                        if e.is_mount != 0 || e.flags & CSHIM_DATALESS != 0 || e.device != out.device { return }
                        out.folders.append((String(cString: e.name), e.modified))
                        return
                    }
                    out.files += 1
                    if e.links > 1 { out.hard.append((e.allocated, FileID(device: e.device, inode: e.inode))) } else { out.own += e.allocated }
                    if e.type == UInt32(CSHIM_REG), e.allocated >= out.threshold {
                        out.big.append((String(cString: e.name), e))
                    }
                }, Unmanaged.passUnretained(listing).toOpaque())
                failed = code != 0
                close(fd)
            }
            finish(job, listing, failed: failed, classify)
        }
    }

    private func next() -> Job? {
        lock.lock(); defer { lock.unlock() }
        while true {
            if stopped { return nil }
            if let job = queue.popLast() { active += 1; return job }
            if active == 0 { lock.broadcast(); return nil }
            lock.wait()
        }
    }

    private func finish(_ job: Job, _ found: Listing, failed: Bool, _ classify: [(String, @Sendable (String, Int) -> Int)]) {
        let rule = classify.first { job.path == $0.0 || job.path.hasPrefix($0.0 + "/") }?.1
        var next: [Job] = []
        var moduleNodes: [(String, DiskNode)] = [], artifactNodes: [(String, DiskNode)] = []
        next.reserveCapacity(found.folders.count)
        for (name, _) in found.folders {
            let path = job.path + "/" + name
            if options.skip.contains(path) { continue }
            let segment = rule?(path, job.node.segment) ?? job.node.segment
            let node = DiskNode(name: name, isDirectory: true, bytes: 0, parent: job.node, segment: segment)
            let isModules = name == "node_modules"
            if isModules, job.personal, !job.inModules { moduleNodes.append((path, node)) }
            if job.personal, !job.inModules, DevCatalog.folders[name] != nil { artifactNodes.append((path, node)) }
            let atHome = job.path == options.home
            let personal = job.personal && !name.hasPrefix(".") && !(atHome && name == "Library")
                && !Self.packages.contains((name as NSString).pathExtension.lowercased())
            next.append(Job(path: path, node: node, device: job.device, personal: personal, inModules: job.inModules || isModules))
        }
        let bigNodes = found.big.map { name, e in
            DiskNode(name: name, isDirectory: false, bytes: e.links > 1 ? 0 : e.allocated, parent: job.node, segment: job.node.segment)
        }
        let offered: [LargeFile] = job.personal && !job.inModules ? found.big.filter { $0.1.links == 1 && !$0.0.hasPrefix(".") }.map { name, e in
            LargeFile(path: job.path + "/" + name, bytes: e.allocated,
                      modified: Date(timeIntervalSince1970: TimeInterval(e.modified)), inode: e.inode, device: e.device)
        } : []

        lock.lock()
        var own = found.own
        for (bytes, id) in found.hard where linked.insert(id).inserted { own += bytes }
        // Large files become their own nodes, so they must not also count as the folder's loose bytes.
        job.node.bytes = own - bigNodes.reduce(0) { $0 + $1.bytes }
        job.node.children = next.map(\.node) + bigNodes
        progress.bytes += own
        progress.files += found.files
        if job.node.segment < progress.segments.count { progress.segments[job.node.segment] += own }
        progress.current = job.path
        large.append(contentsOf: offered)
        modules.append(contentsOf: moduleNodes)
        artifacts.append(contentsOf: artifactNodes)
        if failed { unreadable += 1 }
        queue.append(contentsOf: next)
        active -= 1
        if !next.isEmpty || active == 0 { lock.broadcast() }
        lock.unlock()
    }

    /// Everything directly inside `path` that is not in `known`, with full detail. Used to open the map's "Smaller items".
    public static func rest(of path: String, without known: Set<String>, skip: Set<String> = []) -> [DiskNode] {
        var found: [DiskNode] = [], folders: [ScanRoot] = [], home = stat()
        guard lstat(path, &home) == 0 else { return [] }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] where !known.contains(name) {
            let full = path == "/" ? "/" + name : path + "/" + name
            var info = stat()
            guard lstat(full, &info) == 0, info.st_dev == home.st_dev, !skip.contains(full) else { continue }
            if info.st_mode & S_IFMT == S_IFDIR { folders.append(ScanRoot(path: full) { _, _ in 0 }) }
            else if info.st_blocks > 0 { found.append(DiskNode(name: name, isDirectory: false, bytes: Int64(info.st_blocks) * 512)) }
        }
        var options = Options()
        options.largeFileMinimum = 1; options.detailMinimum = 1; options.skip = skip
        if !folders.isEmpty { found += DiskScanner(options: options).run(folders).roots.values.filter { $0.bytes > 0 } }
        return found.sorted { $0.bytes > $1.bytes }
    }

    /// A fresh look at one folder with the detail the map shows, or nil when it is gone.
    public static func tree(_ path: String) -> DiskNode? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let name = (path as NSString).lastPathComponent
        guard info.st_mode & S_IFMT == S_IFDIR else { return DiskNode(name: name, isDirectory: false, bytes: Int64(info.st_blocks) * 512) }
        return DiskScanner(options: Options()).run([ScanRoot(path: path) { _, _ in 0 }]).roots[path]
    }

    /// Size on disk of one file or folder, without keeping any detail.
    public static func measure(_ path: String) -> Int64 {
        var info = stat()
        guard lstat(path, &info) == 0 else { return 0 }
        guard info.st_mode & S_IFMT == S_IFDIR else { return Int64(info.st_blocks) * 512 }
        var options = Options()
        options.largeFileMinimum = .max
        let result = DiskScanner(options: options).run([ScanRoot(path: path) { _, _ in 0 }])
        return result.roots[path]?.bytes ?? 0
    }
}
