import Foundation

/// How big each top-level folder was after one scan. No file names.
public struct ScanRecord: Codable, Sendable, Equatable {
    public let date: Date, used: Int64, fullAccess: Bool
    /// Sizes by place on the map, such as "Home/Downloads". The places never overlap.
    public let folders: [String: Int64]
    public init(date: Date, used: Int64, fullAccess: Bool, folders: [String: Int64]) { self.date = date; self.used = used; self.fullAccess = fullAccess; self.folders = folders }
}

public struct Growth: Sendable, Equatable {
    public struct Change: Sendable, Equatable, Identifiable { public let key: String; public let bytes: Int64; public var id: String { key } }
    public let since: Date, net: Int64
    /// Largest change first, up or down.
    public let changes: [Change]
}

/// Remembers one scan a day for 90 days, on this Mac only.
public struct ScanHistory: Sendable {
    public static let days = 90.0
    private struct File: Codable { var version = 1; var scans: [ScanRecord] }
    private let path: String
    public init(home: String) { path = home + "/Library/Application Support/Cleaner/history.json" }

    /// A damaged file, or one from a newer version, counts as empty.
    public func load() -> [ScanRecord] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let file = try? JSONDecoder().decode(File.self, from: data), file.version == 1 else { return [] }
        return file.scans
    }

    /// Saves this scan and compares it with the last one from an earlier day that could see the same folders.
    public func add(_ now: ScanRecord) -> Growth? {
        let calendar = Calendar.current, limit = now.date.addingTimeInterval(-Self.days * 86_400)
        let earlier = load().filter { $0.date >= limit && $0.date < now.date && !calendar.isDate($0.date, inSameDayAs: now.date) }.sorted { $0.date < $1.date }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? JSONEncoder().encode(File(scans: earlier + [now])).write(to: URL(fileURLWithPath: path), options: .atomic)
        guard let last = earlier.last(where: { $0.fullAccess == now.fullAccess }) else { return nil }
        let changes = Set(last.folders.keys).union(now.folders.keys).map { Growth.Change(key: $0, bytes: (now.folders[$0] ?? 0) - (last.folders[$0] ?? 0)) }
        return Growth(since: last.date, net: now.used - last.used, changes: changes.filter { $0.bytes != 0 }.sorted { (abs($0.bytes), $1.key) > (abs($1.bytes), $0.key) })
    }

    public func clear() { try? FileManager.default.removeItem(atPath: path) }
}

/// Picks what to clean when someone needs a certain amount of space.
public enum Goal {
    /// Safe items first, then items that need a look. Never the Trash, which holds the user's own files, or anything that only moves there.
    public static func pick(_ bytes: Int64, from items: [CleanItem]) -> [CleanItem] {
        var need = bytes, picked: [CleanItem] = []
        for level in [Safety.safe, .review] {
            var left = items.filter { $0.category.safety == level && $0.category != .trash && $0.category != .oldSettings }.sorted { $0.bytes > $1.bytes }
            while need > 0, !left.isEmpty {
                // The smallest one that is enough on its own, otherwise the biggest.
                let next = left.remove(at: left.lastIndex { $0.bytes >= need } ?? 0)
                picked.append(next); need -= next.bytes
            }
        }
        return picked
    }
}
