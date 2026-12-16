import Darwin

/// Detects Full Disk Access. macOS has no API for this, so it tries to open places that only open with access on.
/// None of these ever shows a permission prompt.
public enum DiskAccess {
    /// Several places, because macOS moves them between versions and not every Mac has them all.
    public static func probes(home: String) -> [String] {
        ["/Library/Application Support/com.apple.TCC/TCC.db", home + "/Library/Safari", home + "/Library/Mail",
         home + "/Library/Messages", home + "/Library/Application Support/com.apple.TCC/TCC.db"]
    }

    public static func isGranted(probes: [String]) -> Bool {
        probes.contains { path in
            let fd = open(path, O_RDONLY | O_CLOEXEC)
            guard fd >= 0 else { return false }
            close(fd)
            return true
        }
    }
}
