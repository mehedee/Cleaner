import Darwin

/// Finds what running programs have open, so temporary files still in use are left alone.
enum OpenFiles {
    /// Names directly inside `folder` that a program of this user has open or is working in. Nil when any of them could not be
    /// fully checked, which callers must treat as "everything is in use". Programs and files that went away meanwhile are fine.
    /// macOS hides what system programs have open, so only items made entirely by this user are ever offered.
    static func names(in folder: String) -> Set<String>? {
        var names = Set<String>()
        let prefix = folder + "/", short = prefix.hasPrefix("/private/") ? String(prefix.dropFirst(8)) : prefix
        let whole = visit { _, path in
            for start in [prefix, short] where path.hasPrefix(start) { names.insert(String(path.dropFirst(start.count).prefix { $0 != "/" })) }
        }
        return whole ? names : nil
    }

    /// For each of `folders` that something has open, the programs that do. Nil when a program could not be fully checked.
    /// Cleaner itself does not count.
    static func holders(of folders: [String]) -> [String: Set<String>]? {
        let wanted = Dictionary(folders.flatMap { [($0, $0)] + ($0.hasPrefix("/private/") ? [(String($0.dropFirst(8)), $0)] : []) }, uniquingKeysWith: { a, _ in a })
        var found: [String: Set<pid_t>] = [:]
        guard visit({ pid, path in
            guard pid != getpid() else { return }
            var rest = path[...]
            while !rest.isEmpty {
                if let folder = wanted[String(rest)] { found[folder, default: []].insert(pid) }
                guard let slash = rest.lastIndex(of: "/") else { return }
                rest = rest[..<slash]
            }
        }) else { return nil }
        return found.mapValues { Set($0.map { program($0) ?? "" }) }
    }

    /// Calls `note` with everything this user's programs have open or are working in. False when that is not the whole picture.
    private static func visit(_ note: (pid_t, String) -> Void) -> Bool {
        var pids = [pid_t](repeating: 0, count: max(64, Int(proc_listallpids(nil, 0)) + 256))
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard count > 0, count < pids.count else { return false }
        for pid in pids.prefix(count) where pid > 0 {
            switch state(pid) { case .other, .gone: continue; case .unknown: return false; case .mine: break }
            guard inspect(pid, { note(pid, $0) }) || state(pid) == .gone else { return false }
        }
        return true
    }

    private enum Process { case mine, other, gone, unknown }

    private static func state(_ pid: pid_t) -> Process {
        var about = proc_bsdshortinfo()
        errno = 0
        if proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &about, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0 {
            return about.pbsi_status == UInt32(SZOMB) ? .gone : about.pbsi_uid == getuid() ? .mine : .other
        }
        if errno == ESRCH || (kill(pid, 0) != 0 && errno == ESRCH) { return .gone }
        // Someone else's program may refuse to be looked at. One of ours may not.
        return kill(pid, 0) != 0 && errno == EPERM ? .other : .unknown
    }

    /// False when something about the program could not be read.
    private static func inspect(_ pid: pid_t, _ note: (String) -> Void) -> Bool {
        var place = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &place, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return false }
        guard isWhole(&place.pvi_cdir) else { return false }
        note(text(&place.pvi_cdir.vip_path))
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0), stride = MemoryLayout<proc_fdinfo>.stride
        guard size > 0 else { return false }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 32), got = 0
        while true {
            got = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))) / stride
            guard got > 0 else { return false }
            // A full list may have been cut short.
            if got < files.count { break }
            guard files.count < 1 << 20 else { return false }
            files = [proc_fdinfo](repeating: proc_fdinfo(), count: files.count * 2)
        }
        for file in files.prefix(got) where file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            errno = 0
            if proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 {
                guard isWhole(&info.pvip) else { return false }
                note(text(&info.pvip.vip_path))
            }
            else if errno != EBADF && errno != ENOENT { // closed or deleted since the list was made
                // macOS hides which protected files its own agents have open. Those never live in the temporary folder.
                guard errno == EPERM, isSystem(pid) else { return false }
            }
        }
        return true
    }

    /// macOS cuts the start off a path that does not fit, without reporting an error. A path that long only counts when it leads to the very same file.
    static func isWhole(_ info: inout vnode_info_path) -> Bool {
        let path = text(&info.vip_path)
        guard path.utf8.count >= Int(MAXPATHLEN) - 260 else { return true }
        var now = stat()
        return lstat(path, &now) == 0 && UInt64(now.st_ino) == info.vip_vi.vi_stat.vst_ino && UInt32(bitPattern: now.st_dev) == info.vip_vi.vi_stat.vst_dev
    }

    /// True for programs on the sealed system volume.
    private static func isSystem(_ pid: pid_t) -> Bool {
        guard let path = program(pid) else { return false }
        return path.hasPrefix("/System/") || path.hasPrefix("/usr/") && !path.hasPrefix("/usr/local/")
    }

    /// The file a process was started from.
    static func program(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = pid > 0 ? Int(proc_pidpath(pid, &buffer, UInt32(buffer.count))) : 0
        return length > 0 ? String(decoding: buffer.prefix(length).map(UInt8.init(bitPattern:)), as: UTF8.self) : nil
    }

    private static func text<T>(_ value: inout T) -> String {
        withUnsafePointer(to: &value) { $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) } }
    }
}
