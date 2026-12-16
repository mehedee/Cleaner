import Darwin
import Foundation

/// How memory is used at one moment.
public struct MemorySample: Sendable {
    public enum Pressure: Int32, Sendable { case normal = 1, warning = 2, critical = 4 }
    public var total: Int64 = 0, app: Int64 = 0, wired: Int64 = 0, compressed: Int64 = 0, cached: Int64 = 0
    public var swapUsed: Int64 = 0
    /// Everything written to swap since the Mac started, for working out a rate.
    public var swappedOut: Int64 = 0
    public var pressure = Pressure.normal
    /// Share of memory macOS can still hand out, 0 to 1.
    public var available = 1.0
    public var date = Date()
    public var free: Int64 { max(0, total - app - wired - compressed - cached) }

    public static func now() -> MemorySample? {
        var stats = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let code = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) } }
        guard code == KERN_SUCCESS else { return nil }
        let page = Int64(sysconf(_SC_PAGESIZE))
        func bytes<T: BinaryInteger>(_ pages: T) -> Int64 { Int64(pages) * page }
        var sample = MemorySample()
        sample.total = Int64(ProcessInfo.processInfo.physicalMemory)
        sample.wired = bytes(stats.wire_count)
        sample.compressed = bytes(stats.compressor_page_count)
        sample.cached = bytes(stats.external_page_count) + bytes(stats.purgeable_count)
        sample.app = max(0, bytes(stats.internal_page_count) - bytes(stats.purgeable_count))
        sample.swappedOut = bytes(stats.swapouts)
        sample.swapUsed = Int64(number("vm.swapusage", xsw_usage())?.xsu_used ?? 0)
        sample.pressure = number("kern.memorystatus_vm_pressure_level", Int32(1)).flatMap(Pressure.init) ?? .normal
        sample.available = number("kern.memorystatus_level", Int32(100)).map { Double($0) / 100 } ?? 1
        return sample
    }

    private static func number<T: BitwiseCopyable>(_ name: String, _ start: T) -> T? {
        var value = start, size = MemoryLayout<T>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
}

/// An app with everything running on its behalf, or one program that belongs to no app.
public struct MemoryGroup: Identifiable, Sendable {
    public struct Part: Identifiable, Sendable { public let name: String; public var bytes: Int64; public var count: Int; public var id: String { name } }
    /// The app's location, or the program's name when there is no app.
    public let id: String
    public let name: String
    public let isApp: Bool
    public var bytes: Int64 = 0, count = 0
    public var pids: [pid_t] = []
    public var parts: [Part] = []
}

/// Reads what each program uses. It never looks at command lines, which can hold passwords.
public enum MemoryUse {
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    /// The app macOS shows as responsible for a program. Missing on some versions, then only the program's own location is used.
    private static let responsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Responsible.self) }

    struct Program { let pid: pid_t, owner: pid_t, path: String, bytes: Int64 }

    /// Groups sorted by size, and how many programs macOS would not let us measure.
    public static func read() -> (groups: [MemoryGroup], hidden: Int) {
        var pids = [pid_t](repeating: 0, count: max(64, Int(proc_listallpids(nil, 0)) + 256))
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var programs: [Program] = [], paths: [pid_t: String] = [:], hidden = 0
        for pid in pids.prefix(max(0, count)) where pid > 0 {
            paths[pid] = OpenFiles.program(pid) ?? ""
            var usage = rusage_info_v4()
            let code = withUnsafeMutablePointer(to: &usage) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
            guard code == 0 else { hidden += 1; continue }
            programs.append(Program(pid: pid, owner: responsible?(pid) ?? pid, path: paths[pid] ?? "", bytes: Int64(clamping: usage.ri_phys_footprint)))
        }
        return (group(programs, paths), hidden)
    }

    static func group(_ programs: [Program], _ paths: [pid_t: String]) -> [MemoryGroup] {
        var groups: [String: MemoryGroup] = [:], parts: [String: [String: MemoryGroup.Part]] = [:]
        for program in programs where !program.path.isEmpty {
            let app = bundle(paths[program.owner] ?? "") ?? bundle(program.path)
            let key = app ?? program.path, name = ((app ?? program.path) as NSString).lastPathComponent
            let shown = app == nil ? name : (name as NSString).deletingPathExtension
            groups[key, default: MemoryGroup(id: key, name: shown, isApp: app != nil)].bytes += program.bytes
            groups[key]!.count += 1
            groups[key]!.pids.append(program.pid)
            let part = (program.path as NSString).lastPathComponent
            parts[key, default: [:]][part, default: .init(name: part, bytes: 0, count: 0)].bytes += program.bytes
            parts[key]![part]!.count += 1
        }
        return groups.values.map { group in
            var group = group
            group.parts = parts[group.id]!.values.sorted { $0.bytes > $1.bytes }
            return group
        }.sorted { $0.bytes > $1.bytes }
    }

    /// When a process started, to the microsecond. A process number is reused after a while, this pair is not.
    public static func started(_ pid: pid_t) -> Double? {
        var info = proc_bsdinfo()
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    }

    /// The outermost app around a program: "/Applications/A.app/Contents/Helpers/B.app/…" belongs to A.
    static func bundle(_ path: String) -> String? { path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } }
}
