import Darwin
import Foundation

/// The parts of the startup disk that no folder scan can see.
public struct SystemSpace: Sendable {
    public struct Part: Sendable, Equatable { public let name: String; public let bytes: Int64 }
    public var parts: [Part] = []

    public static func read() -> SystemSpace {
        let places = [("macOS", ["/"]), ("Startup and update files", ["/System/Volumes/Preboot", "/System/Volumes/Update"]), ("Swap and sleep", ["/System/Volumes/VM"])]
        return SystemSpace(parts: places.compactMap { name, paths in
            let bytes = paths.compactMap(used).reduce(0, +)
            return bytes > 0 ? Part(name: name, bytes: bytes) : nil
        })
    }

    /// Space used by one volume alone. Volumes on the same disk share their free space, so the usual numbers do not tell them apart.
    static func used(_ mount: String) -> Int64? {
        // A path that is not its own volume would report the volume it sits on.
        var here = statfs()
        guard statfs(mount, &here) == 0, withUnsafePointer(to: &here.f_mntonname, { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }) == mount else { return nil }
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.volattr = attrgroup_t(truncatingIfNeeded: ATTR_VOL_INFO) | attrgroup_t(truncatingIfNeeded: ATTR_VOL_SPACEUSED)
        var buffer = [UInt8](repeating: 0, count: 64)
        guard getattrlist(mount, &want, &buffer, buffer.count, 0) == 0 else { return nil }
        return buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) >= 12 ? $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) : nil }
    }
}
