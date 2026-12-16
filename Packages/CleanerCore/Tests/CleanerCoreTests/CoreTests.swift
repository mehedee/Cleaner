import Darwin
import Foundation
import Testing
@testable import CleanerCore

/// A throwaway home folder. No test touches the real one.
final class Sandbox {
    let home: String
    init() throws {
        let raw = NSTemporaryDirectory() + "cleaner-test-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: raw, withIntermediateDirectories: true)
        home = String(cString: realpath(raw, nil)!)
    }
    deinit { try? FileManager.default.removeItem(atPath: home) }

    @discardableResult func file(_ path: String, _ size: Int = 8192) throws -> String {
        let full = home + "/" + path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: size).write(to: URL(fileURLWithPath: full))
        return full
    }
    func link(_ path: String, to target: String) throws {
        let full = home + "/" + path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: full, withDestinationPath: target)
    }
    func exists(_ path: String) -> Bool { var s = stat(); return lstat(home + "/" + path, &s) == 0 }
    func item(_ category: CategoryID, _ path: String, _ removal: Removal = .delete) -> CleanItem {
        CleanItem(category: category, name: "x", path: home + "/" + path, removal: removal)
    }
    func scan(_ change: (inout DiskScanner.Options) -> Void = { _ in }) -> ScanResult {
        var options = DiskScanner.Options()
        options.home = home
        options.detailMinimum = 0
        change(&options)
        return DiskScanner(options: options).run([ScanRoot(path: home) { _, _ in 0 }])
    }
}

func du(_ path: String) throws -> Int64 {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
    process.arguments = ["-skx", path]
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Int64(String(decoding: data, as: UTF8.self).split(separator: "\t")[0])! * 1024
}

@Suite struct ScannerTests {
    @Test func matchesDu() throws {
        let box = try Sandbox()
        for i in 0..<400 { try box.file("a\(i % 20)/b\(i % 7)/f\(i)", 100 + i * 977) }
        #expect(abs(box.scan().roots[box.home]!.bytes - (try du(box.home))) <= 1024)
    }

    @Test func countsHardLinksOnce() throws {
        let box = try Sandbox()
        let original = try box.file("one/data", 1_000_000)
        try FileManager.default.createDirectory(atPath: box.home + "/two", withIntermediateDirectories: true)
        #expect(Darwin.link(original, box.home + "/two/data") == 0)
        #expect(abs(box.scan().roots[box.home]!.bytes - (try du(box.home))) <= 1024)
    }

    @Test func doesNotFollowLinks() throws {
        let outside = try Sandbox(), box = try Sandbox()
        try outside.file("big", 5_000_000)
        try box.link("shortcut", to: outside.home)
        #expect(box.scan().roots[box.home]!.bytes < 100_000)
    }

    @Test func skipsRequestedFolders() throws {
        let box = try Sandbox()
        try box.file("Documents/secret", 3_000_000)
        try box.file("Work/a", 50_000)
        let home = box.home
        let root = box.scan { $0.skip = [home + "/Documents"] }.roots[home]!
        #expect(root.child("Documents") == nil)
        #expect(root.bytes < 100_000)
    }

    @Test func offersOnlyPersonalLargeFiles() throws {
        let box = try Sandbox()
        for path in ["Movies/trip.mov", "Library/x/cache.bin", ".hidden/a.bin", "App.app/Contents/b", "web/node_modules/p/c.bin", "Pics.photoslibrary/d"] {
            try box.file(path, 2_000_000)
        }
        let found = box.scan { $0.largeFileMinimum = 1_000_000 }
        #expect(found.largeFiles.map(\.name) == ["trip.mov"])
        #expect(abs(found.roots[box.home]!.bytes - (try du(box.home))) <= 1024) // large files are not counted twice
    }

    @Test func findsOutermostNodeModules() throws {
        let box = try Sandbox()
        try box.file("web/node_modules/a/node_modules/b/index.js")
        #expect(Array(box.scan().nodeModules.keys) == [box.home + "/web/node_modules"])
    }

    @Test func cancelStops() throws {
        let box = try Sandbox()
        try box.file("a/b")
        let scanner = DiskScanner(options: .init())
        scanner.cancel()
        #expect(scanner.run([ScanRoot(path: box.home) { _, _ in 0 }]).cancelled)
    }

    @Test func subtractUpdatesEveryParent() throws {
        let leaf = DiskNode(name: "c", bytes: 10)
        let root = DiskNode(name: "r", bytes: 30, children: [DiskNode(name: "b", bytes: 20, children: [leaf])])
        root.subtract(10, at: ["b", "c"])
        #expect(root.bytes == 20 && root.child("b")!.bytes == 10 && root.child("b")!.children.isEmpty)
    }
}

@Suite struct RemoverTests {
    @Test func removesAnApprovedCache() throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.example.app/a/b/c", 500_000)
        try box.file("Library/Caches/com.other.app/keep")
        let outcome = try Remover(home: box.home).remove(box.item(.appCaches, "Library/Caches/com.example.app"))
        #expect(outcome.complete && outcome.bytes >= 500_000)
        #expect(!box.exists("Library/Caches/com.example.app"))
        #expect(box.exists("Library/Caches/com.other.app/keep"))
    }

    @Test func refusesUnapprovedPaths() throws {
        let box = try Sandbox()
        for path in ["Documents/a", "Library/Caches/x/y", "Library/Preferences/p", "Library/Caches/com.apple.Safari/x", ".ssh/id", "Library/Caches/Google/Chrome/z"] { try box.file(path) }
        let remover = Remover(home: box.home)
        let bad: [CleanItem] = [
            box.item(.appCaches, "Documents"), box.item(.appCaches, "Library/Caches"), box.item(.appCaches, "Library/Caches/x/y"),
            box.item(.appCaches, "Library/Caches/../Preferences"), box.item(.appCaches, "Library/Caches/x/../../Preferences"),
            box.item(.appCaches, "Library/Caches/"), box.item(.appCaches, "Library/Caches/."), box.item(.appCaches, "Library/Caches//x"),
            box.item(.appCaches, "Library/Caches/com.apple.Safari"), box.item(.appCaches, "Library/Caches/Google"),
            box.item(.logs, "Library/Caches/x"), box.item(.xcode, ".ssh"), box.item(.packages, ".ssh"), box.item(.trash, "Documents"),
            box.item(.docker, "Library/Caches/x"), box.item(.appCaches, "Library/Caches/x", .none),
            box.item(.simulators, "Documents", .simulator(udid: "Documents")),
            CleanItem(category: .appCaches, name: "x", path: "/Library/Caches/x"), CleanItem(category: .appCaches, name: "x", path: box.home),
        ]
        for item in bad { #expect(throws: RemovalError.self, "\(item.path)") { try remover.remove(item) } }
        for path in ["Documents/a", "Library/Caches/x/y", "Library/Preferences/p", "Library/Caches/com.apple.Safari/x", ".ssh/id", "Library/Caches/Google/Chrome/z"] { #expect(box.exists(path)) }
    }

    @Test func linkedParentFolderIsRefused() throws {
        let outside = try Sandbox(), box = try Sandbox()
        try outside.file("precious/photo")
        try box.link("Library/Caches", to: outside.home)
        #expect(throws: RemovalError.linkedFolder) { try Remover(home: box.home).remove(box.item(.appCaches, "Library/Caches/precious")) }
        #expect(outside.exists("precious/photo"))
    }

    @Test func linksInsideACacheAreRemovedNotFollowed() throws {
        let outside = try Sandbox(), box = try Sandbox()
        try outside.file("photo")
        try box.file("Library/Caches/app/real")
        try box.link("Library/Caches/app/folder", to: outside.home)
        try box.link("Library/Caches/whole", to: outside.home)
        let remover = Remover(home: box.home)
        _ = try remover.remove(box.item(.appCaches, "Library/Caches/app"))
        _ = try remover.remove(box.item(.appCaches, "Library/Caches/whole"))
        #expect(!box.exists("Library/Caches/app") && !box.exists("Library/Caches/whole"))
        #expect(outside.exists("photo"))
    }

    @Test func nodeModulesNeedsAProject() throws {
        let box = try Sandbox()
        try box.file("web/node_modules/a/i.js"); try box.file("web/package.json"); try box.file("web/src/app.js")
        try box.file("loose/node_modules/a/i.js")
        let remover = Remover(home: box.home)
        #expect(throws: RemovalError.notAllowed) { try remover.remove(box.item(.nodeModules, "loose/node_modules")) }
        #expect(throws: RemovalError.notAllowed) { try remover.remove(box.item(.nodeModules, "web/src")) }
        _ = try remover.remove(box.item(.nodeModules, "web/node_modules"))
        #expect(!box.exists("web/node_modules") && box.exists("web/src/app.js"))
    }

    @Test func removesReadOnlyFolders() throws {
        let box = try Sandbox()
        try box.file("Library/Caches/go-build/m/f")
        chmod(box.home + "/Library/Caches/go-build/m", 0o555)
        #expect(try Remover(home: box.home).remove(box.item(.packages, "Library/Caches/go-build")).complete)
        #expect(!box.exists("Library/Caches/go-build"))
    }

    @Test func stopLeavesTheRest() throws {
        let box = try Sandbox()
        try box.file("Library/Logs/app/one")
        let outcome = try Remover(home: box.home).remove(box.item(.logs, "Library/Logs/app"), stop: { true })
        #expect(!outcome.complete && outcome.bytes == 0 && box.exists("Library/Logs/app/one"))
    }

    @Test func trashRefusesChangedOrProtectedFiles() throws {
        let box = try Sandbox()
        let path = try box.file("Movies/a.mov")
        try box.file("Library/a.db")
        let remover = Remover(home: box.home)
        func big(_ path: String, inode: UInt64) -> LargeFile { LargeFile(path: path, bytes: 1, modified: .now, inode: inode, device: box.device) }
        #expect(throws: RemovalError.changed) { try remover.moveToTrash(big(path, inode: 1)) }
        #expect(throws: RemovalError.notAllowed) { try remover.moveToTrash(big(box.home + "/Library/a.db", inode: 1)) }
        #expect(box.exists("Movies/a.mov"))
    }
}

extension Sandbox { var device: Int32 { var s = stat(); lstat(home, &s); return s.st_dev } }

@Suite struct CatalogTests {
    @Test func offersTheRightThings() throws {
        let box = try Sandbox()
        for path in ["Library/Caches/com.example.app/a", "Library/Caches/com.apple.Safari/a", "Library/Caches/JetBrains/PhpStorm2026.1/LocalHistory/a",
                     "Library/Caches/Google/Chrome/a", "Library/Caches/Google/AndroidStudio2026/a", "Library/Caches/Homebrew/a", ".npm/_cacache/a",
                     "Library/Developer/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab/a", "Library/Logs/x.log", ".Trash/old",
                     "Library/Containers/com.docker.docker/Data/disk", "Documents/private"] { try box.file(path) }
        let items = Catalog(home: box.home, fullAccess: true).candidates()
        func names(_ c: CategoryID) -> [String] { items.filter { $0.category == c }.map(\.name) }
        #expect(names(.appCaches) == ["Google Chrome", "Example"])
        #expect(Set(names(.editors)) == ["PhpStorm2026.1", "AndroidStudio2026"])
        #expect(Set(names(.packages)) == ["Homebrew", "npm"])
        #expect(names(.xcode) == ["App"] && names(.trash) == ["old"] && names(.docker).count == 1)
        #expect(!items.contains { $0.path.contains("com.apple") || $0.path.contains("Documents") })
        // Everything offered, apart from Docker, is something the remover accepts.
        for item in items where item.category != .docker { try Remover(home: box.home).validate(item) }
        // Without Full Disk Access, nothing that would trigger a prompt is touched.
        #expect(!Catalog(home: box.home, fullAccess: false).candidates().contains { $0.category == .trash || $0.category == .docker })
    }

    @Test func onlyOldProjectsAreUnused() throws {
        let box = try Sandbox()
        for name in ["old", "new"] { try box.file(name + "/node_modules/a/i"); try box.file(name + "/package.json") }
        let past = Date.now.addingTimeInterval(-200 * 86_400)
        for path in ["old/node_modules", "old/package.json", "old"] { try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: box.home + "/" + path) }
        let found = [box.home + "/old/node_modules": Int64(9_000_000), box.home + "/new/node_modules": Int64(9_000_000)]
        #expect(Catalog(home: box.home, fullAccess: true).unusedModules(found).map(\.name) == ["old"])
    }
}

@Suite struct DiskAccessTests {
    @Test func oneReadableProbeIsEnough() throws {
        let box = try Sandbox()
        let locked = try box.file("locked"), open = try box.file("open")
        chmod(locked, 0)
        // A probe that has moved or stays locked must not hide access that another probe proves.
        #expect(DiskAccess.isGranted(probes: [box.home + "/moved", locked, open]))
        #expect(!DiskAccess.isGranted(probes: [box.home + "/moved", locked]))
    }
}
