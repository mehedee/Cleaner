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
let items = Catalog(home: path, fullAccess: false).candidates()
print("candidates \(items.count) seconds \(String(format: "%.3f", Date().timeIntervalSince(first)))")

if CommandLine.arguments.contains("--list") {
    let remover = Remover(home: path)
    for item in items.map({ i -> CleanItem in var i = i; i.bytes = DiskScanner.measure(i.path); return i }).sorted(by: { $0.bytes > $1.bytes }) where item.bytes >= 1_000_000 {
        let ok = (try? remover.validate(item)) != nil
        print(item.category.safety.rawValue, item.category.rawValue, item.name, item.bytes / 1_000_000, "MB", ok ? "" : "REFUSED", item.path.replacingOccurrences(of: path, with: "~"))
    }
}
