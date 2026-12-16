import Darwin

/// Finds what running programs have open, so temporary files still in use are left alone.
enum OpenFiles {
    /// Names directly inside `folder` that a process of this user has open or is working in.
    static func names(in folder: String) -> Set<String> {
        var names = Set<String>()
        let prefix = folder + "/", short = prefix.hasPrefix("/private/") ? String(prefix.dropFirst(8)) : prefix
        func note(_ path: String) {
            for start in [prefix, short] where path.hasPrefix(start) { names.insert(String(path.dropFirst(start.count).prefix { $0 != "/" })) }
        }
        var pids = [pid_t](repeating: 0, count: max(64, Int(proc_listallpids(nil, 0)) + 64))
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        for pid in pids.prefix(max(0, count)) where pid > 0 {
            var place = proc_vnodepathinfo()
            if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &place, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 { note(text(&place.pvi_cdir.vip_path)) }
            let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard size > 0 else { continue }
            var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 16)
            let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * MemoryLayout<proc_fdinfo>.stride))
            for file in files.prefix(max(0, Int(got)) / MemoryLayout<proc_fdinfo>.stride) where file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                if proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 { note(text(&info.pvip.vip_path)) }
            }
        }
        return names
    }

    private static func text<T>(_ value: inout T) -> String {
        withUnsafePointer(to: &value) { $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) } }
    }
}
