import CleanerCore
import Foundation

// Developer tool: times a read-only scan and prints its total.
let path = CommandLine.arguments.dropFirst().first ?? NSHomeDirectory()
var options = DiskScanner.Options()
options.home = path
options.skip = Catalog(home: path, fullAccess: CommandLine.arguments.contains("--all")).protectedFolders
let start = Date()
let result = DiskScanner(options: options).run([ScanRoot(path: path) { _, _ in 0 }])
print("bytes \(result.roots[path]?.bytes ?? 0) files \(result.files) unreadable \(result.unreadable) seconds \(String(format: "%.2f", Date().timeIntervalSince(start)))")
let first = Date()
let temp = Catalog.systemTemp()
let items = Catalog(home: path, fullAccess: false, temp: temp).candidates()
print("candidates \(items.count) seconds \(String(format: "%.3f", Date().timeIntervalSince(first)))")

if CommandLine.arguments.contains("--list") {
    let remover = Remover(home: path, temp: temp)
    for item in items.map({ i -> CleanItem in var i = i; i.bytes = DiskScanner.measure(i.path); return i }).sorted(by: { $0.bytes > $1.bytes }) where item.bytes >= 1_000_000 {
        let ok = (try? remover.validate(item)) != nil
        print(item.category.safety.rawValue, item.category.rawValue, item.name, item.bytes / 1_000_000, "MB", ok ? "" : "REFUSED", item.path.replacingOccurrences(of: path, with: "~"))
    }
}

if CommandLine.arguments.contains("--apps") {
    let uninstaller = Uninstaller(home: path), start = Date(), apps = uninstaller.apps()
    print("apps \(apps.count) seconds \(String(format: "%.2f", Date().timeIntervalSince(start)))")
    for app in apps {
        let found = uninstaller.footprint(of: app, among: apps)
        print("\(app.name) [\(app.bundleID)] \(app.protection.map { "PROTECTED \($0) \(app.services)" } ?? "") \(app.cask.map { "brew:" + $0 } ?? "") \(app.copies.isEmpty ? "" : "copies")")
        for item in found.items { print("    \(item.certain ? "   " : "?? ")\(item.kind.rawValue) \(item.bytes / 1000) KB \(item.path.replacingOccurrences(of: path, with: "~"))") }
        for note in found.notes { print("    note: \(note)") }
    }
}

if CommandLine.arguments.contains("--system") {
    for part in SystemSpace.read().parts { print(part.name, part.bytes / 1_000_000, "MB") }
    let m = MemorySample.now()!, gb = { (v: Int64) in String(format: "%.2f", Double(v) / 1_073_741_824) }
    print("memory", gb(m.total), "app", gb(m.app), "wired", gb(m.wired), "compressed", gb(m.compressed), "cached", gb(m.cached), "free", gb(m.free), "swap", gb(m.swapUsed), m.pressure, m.available)
    let start = Date(), use = MemoryUse.read()
    print("groups", use.groups.count, "hidden", use.hidden, "ms", Int(Date().timeIntervalSince(start) * 1000))
    for group in use.groups.prefix(12) { print(" ", group.name, gb(group.bytes), group.count, group.isApp) }
    for item in DevCatalog.projects(result.artifacts).prefix(40) { print(item.kind, item.bytes / 1_000_000, "MB") }
    for item in DevCatalog.tools(home: path, fullAccess: false) { print(item.kind, item.name, DiskScanner.measure(item.path) / 1_000_000, "MB") }
}
