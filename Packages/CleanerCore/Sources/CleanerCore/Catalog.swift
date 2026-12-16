import Darwin
import Foundation

public enum Safety: String, Sendable { case safe, review, locked }

public enum CategoryID: String, CaseIterable, Sendable, Identifiable {
    case appCaches, xcode, packages, logs, editors, simulators, nodeModules, trash, docker
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appCaches: "App caches"
        case .xcode: "Xcode build data"
        case .packages: "Package caches"
        case .logs: "Logs"
        case .editors: "Editor caches"
        case .simulators: "Simulators and devices"
        case .nodeModules: "Unused node_modules"
        case .trash: "Trash"
        case .docker: "Docker"
        }
    }

    public var explanation: String {
        switch self {
        case .appCaches: "Temporary files. Apps rebuild them when needed."
        case .xcode: "Your next build will take longer, once."
        case .packages: "Downloaded again on the next install."
        case .logs: "Old activity and crash logs."
        case .editors: "May include your editor's local edit history."
        case .simulators: "Simulator apps and their data will be lost."
        case .nodeModules: "In projects not touched for 90 days."
        case .trash: "Emptying is permanent."
        case .docker: "May hold databases. Clean it from Docker itself."
        }
    }

    public var safety: Safety {
        switch self {
        case .appCaches, .xcode, .packages, .logs: .safe
        case .editors, .simulators, .nodeModules, .trash: .review
        case .docker: .locked
        }
    }
}

public enum Removal: Hashable, Sendable {
    case delete
    /// Simulators are registered with Xcode, so Xcode's own tool has to remove them.
    case simulator(udid: String)
    case none
}

public struct CleanItem: Identifiable, Hashable, Sendable {
    public let category: CategoryID
    public let name: String
    public let path: String
    public var bytes: Int64
    public let removal: Removal
    /// Bundle identifiers of apps that use this data.
    public let owners: [String]
    public var id: String { path }

    public init(category: CategoryID, name: String, path: String, bytes: Int64 = 0, removal: Removal = .delete, owners: [String] = []) {
        self.category = category; self.name = name; self.path = path; self.bytes = bytes; self.removal = removal; self.owners = owners
    }
}

/// Knows which locations hold data that can be rebuilt. Anything not listed here is never offered.
public struct Catalog: Sendable {
    public let home: String
    /// False when macOS would interrupt with a permission prompt for protected folders.
    public let fullAccess: Bool

    public init(home: String, fullAccess: Bool) { self.home = home; self.fullAccess = fullAccess }

    static let packageCaches: [(String, String)] = [
        ("Homebrew", "Library/Caches/Homebrew"), ("npm", ".npm/_cacache"), ("Yarn", "Library/Caches/Yarn"),
        ("Bun", ".bun/install/cache"), ("Gradle", ".gradle/caches"), ("CocoaPods", "Library/Caches/CocoaPods"),
        ("Swift packages", "Library/Caches/org.swift.swiftpm"), ("Composer", "Library/Caches/composer"),
        ("Composer", ".composer/cache"), ("pip", "Library/Caches/pip"), ("uv", ".cache/uv"), ("Go builds", "Library/Caches/go-build"),
        ("Cargo downloads", ".cargo/registry/cache"), ("Playwright browsers", "Library/Caches/ms-playwright"),
        ("Cypress", "Library/Caches/Cypress"),
    ]
    /// Vendor folders that hold several apps' caches, with the app that owns each one.
    static let vendors: [String: [String: String]] = [
        "Google": ["Chrome": "com.google.Chrome"],
        "BraveSoftware": ["Brave-Browser": "com.brave.Browser"],
    ]
    static let owners: [String: [String]] = [
        "Microsoft Edge": ["com.microsoft.edgemac"], "Firefox": ["org.mozilla.firefox"], "Mozilla": ["org.mozilla.firefox"],
        "Docker Desktop": ["com.docker.docker"], "Zed": ["dev.zed.Zed"], "Codex": ["com.openai.codex"],
    ]
    static let smallest: Int64 = 1_000_000

    private func list(_ relative: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: home + "/" + relative)) ?? []).sorted()
    }
    private func exists(_ relative: String) -> Bool { var s = stat(); return lstat(home + "/" + relative, &s) == 0 }

    /// Every candidate except `node_modules`, which the full scan finds. Sizes are not measured yet.
    public func candidates() -> [CleanItem] {
        var items: [CleanItem] = []
        let claimed = Set(Self.packageCaches.map(\.1))
        for (name, path) in Self.packageCaches where exists(path) {
            items.append(CleanItem(category: .packages, name: name, path: home + "/" + path))
        }
        for entry in list("Library/Caches") {
            let relative = "Library/Caches/" + entry
            // Apple's own caches are managed by macOS.
            if entry.hasPrefix(".") || entry.hasPrefix("com.apple.") || claimed.contains(relative) || Self.appleNames.contains(entry) { continue }
            if entry == "JetBrains" || entry == "Google" {
                for sub in list(relative) where !sub.hasPrefix(".") {
                    if entry == "JetBrains" || sub.hasPrefix("AndroidStudio") {
                        items.append(CleanItem(category: .editors, name: sub, path: "\(home)/\(relative)/\(sub)",
                                               owners: entry == "JetBrains" ? ["com.jetbrains."] : ["com.google.android.studio"]))
                    } else if let owner = Self.vendors[entry]?[sub] {
                        items.append(CleanItem(category: .appCaches, name: "Google " + sub, path: "\(home)/\(relative)/\(sub)", owners: [owner]))
                    }
                }
                continue
            }
            if let apps = Self.vendors[entry] {
                for sub in list(relative) where apps[sub] != nil {
                    items.append(CleanItem(category: .appCaches, name: sub.replacingOccurrences(of: "-", with: " "),
                                           path: "\(home)/\(relative)/\(sub)", owners: [apps[sub]!]))
                }
                continue
            }
            items.append(CleanItem(category: .appCaches, name: Self.readable(entry), path: home + "/" + relative,
                                   owners: Self.owners[entry] ?? (entry.contains(".") ? [entry] : [])))
        }
        for entry in list("Library/Developer/Xcode/DerivedData") where !entry.hasPrefix(".") {
            // "MyApp-abcdefghijklmnopqrstuvwxyzab" reads better without its hash.
            let parts = entry.split(separator: "-")
            let name = parts.count > 1 && parts.last!.count == 28 ? parts.dropLast().joined(separator: "-") : entry
            items.append(CleanItem(category: .xcode, name: name, path: "\(home)/Library/Developer/Xcode/DerivedData/\(entry)", owners: ["com.apple.dt.Xcode"]))
        }
        for entry in list("Library/Logs") where !entry.hasPrefix(".") {
            items.append(CleanItem(category: .logs, name: entry == "DiagnosticReports" ? "Crash reports" : Self.readable(entry),
                                   path: "\(home)/Library/Logs/\(entry)"))
        }
        for platform in ["iOS", "watchOS", "tvOS", "visionOS"] {
            for entry in list("Library/Developer/Xcode/\(platform) DeviceSupport") where !entry.hasPrefix(".") {
                items.append(CleanItem(category: .simulators, name: "Device support \(entry)",
                                       path: "\(home)/Library/Developer/Xcode/\(platform) DeviceSupport/\(entry)", owners: ["com.apple.dt.Xcode"]))
            }
        }
        for udid in list("Library/Developer/CoreSimulator/Devices") where UUID(uuidString: udid) != nil {
            let folder = "\(home)/Library/Developer/CoreSimulator/Devices/\(udid)"
            guard let plist = NSDictionary(contentsOfFile: folder + "/device.plist"), let name = plist["name"] as? String else { continue }
            if (plist["state"] as? Int) == 3 { continue } // booted
            let runtime = (plist["runtime"] as? String)?.split(separator: ".").last.map { " (" + $0.replacingOccurrences(of: "-", with: " ", options: [], range: $0.range(of: "-")).replacingOccurrences(of: "-", with: ".") + ")" } ?? ""
            items.append(CleanItem(category: .simulators, name: name + runtime, path: folder, removal: .simulator(udid: udid), owners: ["com.apple.iphonesimulator"]))
        }
        if fullAccess {
            for entry in list(".Trash") where entry != ".DS_Store" {
                items.append(CleanItem(category: .trash, name: entry, path: "\(home)/.Trash/\(entry)"))
            }
            let docker = "Library/Containers/com.docker.docker/Data"
            if exists(docker) { items.append(CleanItem(category: .docker, name: "Docker storage", path: home + "/" + docker, removal: .none)) }
        }
        return items
    }

    static let appleNames: Set<String> = [
        "CloudKit", "GameKit", "GeoServices", "PassKit", "SiriTTS", "Animoji", "EnergyKit", "FamilyCircle", "Metadata",
        "askpermissiond", "familycircled", "PHTPhenotype", "ARFileCache", "LSMImageCache", "AMSDataMigratorTool", "TrickPlay",
    ]

    static func readable(_ entry: String) -> String {
        let parts = entry.split(separator: ".")
        guard parts.count >= 3, ["com", "org", "io", "net", "dev", "app", "co", "us", "ai", "md"].contains(parts[0].lowercased()) else { return entry }
        let generic: Set<String> = ["client", "app", "desktop", "helper", "mac", "macos"]
        let tail = parts.dropFirst(2).filter { !generic.contains($0.lowercased()) }
        let name = (tail.isEmpty ? [parts[1]] : Array(tail)).joined(separator: " ")
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// Projects whose dependencies have not been needed for `days`.
    public func unusedModules(_ found: [String: Int64], days: Int = 90, now: Date = .now) -> [CleanItem] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return found.compactMap { path, bytes in
            let project = (path as NSString).deletingLastPathComponent
            guard bytes >= Self.smallest, FileManager.default.fileExists(atPath: project + "/package.json"),
                  Self.lastActivity(project) < cutoff else { return nil }
            return CleanItem(category: .nodeModules, name: (project as NSString).lastPathComponent, path: path, bytes: bytes)
        }.sorted { $0.bytes > $1.bytes }
    }

    static func lastActivity(_ project: String) -> Date {
        var latest = Date.distantPast
        func check(_ path: String) {
            var s = stat()
            if lstat(path, &s) == 0 { latest = max(latest, Date(timeIntervalSince1970: TimeInterval(s.st_mtimespec.tv_sec))) }
        }
        check(project)
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: project)) ?? [] where entry != ".DS_Store" { check(project + "/" + entry) }
        for entry in [".git/index", ".git/HEAD", ".git/logs/HEAD"] { check(project + "/" + entry) }
        return latest
    }

    /// Folders macOS guards with a permission prompt. Skipped until Full Disk Access is on.
    public var protectedFolders: Set<String> {
        guard !fullAccess else { return [] }
        return Set(["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", ".Trash", "Library/Containers", "Library/Group Containers",
                    "Library/Mobile Documents", "Library/CloudStorage", "Library/Mail", "Library/Messages", "Library/Safari", "Library/Calendars",
                    "Library/Photos", "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
                    "Library/Application Support/com.apple.TCC", "Library/Application Support/MobileSync", "Library/Cookies", "Library/HomeKit",
                    "Library/Daemon Containers", "Library/Reminders", "Library/Metadata/CoreSpotlight", "Library/Suggestions", "Library/Biome",
                    "Library/IdentityServices", "Library/Sharing", "Library/Accounts", "Library/PersonalizationPortrait"].map { home + "/" + $0 })
    }
}
