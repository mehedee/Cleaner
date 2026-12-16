import Darwin
import Foundation
import Testing
import os
@testable import CleanerCore

extension Sandbox {
    /// A pretend app in the throwaway home.
    @discardableResult func app(_ path: String, id: String?, name: String? = nil, extra: [String: Any] = [:]) throws -> String {
        try file(path + "/Contents/MacOS/run")
        var plist = extra
        plist["CFBundleIdentifier"] = id; plist["CFBundleName"] = name
        #expect((plist as NSDictionary).write(toFile: home + "/" + path + "/Contents/Info.plist", atomically: true))
        return home + "/" + path
    }
    func plist(_ path: String, _ value: [String: Any]) throws { try file(path); #expect((value as NSDictionary).write(toFile: home + "/" + path, atomically: true)) }
    var uninstaller: Uninstaller { Uninstaller(home: home, appFolders: [home + "/Applications"], systemLibrary: home + "/SystemLibrary", brew: [home + "/Caskroom"]) }
    func age(_ path: String, days: Double) throws {
        var times = [timeval(tv_sec: Int(Date.now.timeIntervalSince1970 - days * 86_400), tv_usec: 0)]; times.append(times[0])
        #expect(lutimes(home + "/" + path, &times) == 0)
    }
    func identity(_ path: String) -> FileIdentity { var s = stat(); lstat(home + "/" + path, &s); return FileIdentity(inode: UInt64(s.st_ino), device: s.st_dev) }
}

@Suite struct UninstallerTests {
    func relative(_ box: Sandbox, _ list: [Leftover]) -> Set<String> { Set(list.map { String($0.path.dropFirst(box.home.count + 1)) }) }

    @Test func matchesOnlyExactIdentifiers() throws {
        let box = try Sandbox()
        try box.app("Applications/Tool.app", id: "com.acme.tool")
        try box.app("Applications/Tool.app/Contents/PlugIns/Share.appex", id: "com.acme.tool.share")
        let mine = ["Library/Caches/com.acme.tool/a", "Library/Caches/com.acme.tool.ShipIt/a", "Library/Preferences/com.acme.tool.plist", "Library/Containers/com.acme.tool.share/a",
                    "Library/Preferences/ByHost/com.acme.tool.\(UUID().uuidString).plist", "Library/Application Support/com.acme.tool/a", "Library/HTTPStorages/com.acme.tool.binarycookies"]
        let notMine = ["Library/Preferences/com.acme.toolbox.plist", "Library/Preferences/com.acme.tool.beta.plist", "Library/Containers/com.acme.tool.other/a", "Library/Application Support/com.acme/a",
                       "Library/Preferences/ByHost/com.acme.tool.extra.plist", "Library/Group Containers/group.com.acme.tool/a", "Library/Caches/COM.ACME.TOOL2/a"]
        for path in mine + notMine { try box.file(path) }
        let apps = box.uninstaller.apps(), found = box.uninstaller.footprint(of: apps[0], among: apps)
        #expect(found.items.allSatisfy { $0.certain })
        #expect(relative(box, found.items) == Set(mine.map { $0.hasSuffix("/a") ? String($0.dropLast(2)) : $0 }))
        #expect(found.notes.contains { $0.contains("group.com.acme.tool") })
    }

    @Test func nameMatchesAreOnlyHints() throws {
        let box = try Sandbox()
        try box.app("Applications/Tool.app", id: "com.acme.tool")
        try box.app("Applications/Google.app", id: "com.acme.google")
        for path in ["Library/Application Support/Tool/a", "Library/Application Support/Google/a", "Library/Logs/Tool/a"] { try box.file(path) }
        let apps = box.uninstaller.apps()
        let tool = box.uninstaller.footprint(of: apps.first { $0.name == "Tool" }!, among: apps).items
        #expect(tool.count == 2 && tool.allSatisfy { !$0.certain })
        #expect(box.uninstaller.footprint(of: apps.first { $0.name == "Google" }!, among: apps).items.isEmpty)
        // Two apps claiming the same name: neither gets it.
        try box.app("Applications/Sub/Other.app", id: "com.other.x", name: "Tool")
        let both = box.uninstaller.apps()
        #expect(both.count == 3 && both.allSatisfy { box.uninstaller.footprint(of: $0, among: both).items.isEmpty })
    }

    @Test func anotherCopyKeepsTheData() throws {
        let box = try Sandbox()
        try box.app("Applications/Tool.app", id: "com.acme.tool"); try box.app("Applications/Old/Tool 2.app", id: "com.acme.tool")
        try box.file("Library/Preferences/com.acme.tool.plist")
        let apps = box.uninstaller.apps(), found = box.uninstaller.footprint(of: apps[0], among: apps)
        #expect(found.items.isEmpty && found.notes.count == 1)
        // A copy macOS knows about outside the usual folders counts too.
        try FileManager.default.removeItem(atPath: box.home + "/Applications/Old")
        let elsewhere = try box.app("Work/build/Tool.app", id: "com.acme.tool")
        #expect(box.uninstaller.apps { _ in [elsewhere] }[0].copies == [elsewhere])
    }

    @Test func protectsWhatItShould() throws {
        let box = try Sandbox()
        try box.app("Applications/Mail.app", id: "com.apple.mail"); try box.app("Applications/Cleaner.app", id: "com.mehedee.cleaner")
        try box.app("Applications/Broken.app", id: nil); try box.app("Applications/Dot.app", id: "."); try box.app("Applications/Docker.app", id: "com.docker.docker")
        let daemon = try box.app("Applications/Daemon.app", id: "com.acme.daemon"); try box.app("Applications/Helper.app", id: "com.acme.helper", extra: ["SMPrivilegedExecutables": ["com.acme.root": "x"]])
        try box.plist("SystemLibrary/LaunchDaemons/z.plist", ["Label": "unrelated.label", "ProgramArguments": [daemon + "/Contents/MacOS/run"]])
        try box.file("SystemLibrary/PrivilegedHelperTools/com.acme.root"); try box.file("Library/Containers/com.docker.docker/Data/vms/disk")
        let apps = box.uninstaller.apps(), kinds = Dictionary(uniqueKeysWithValues: apps.map { ($0.name, $0.protection) })
        #expect(kinds == ["Mail": .apple, "Cleaner": .cleaner, "Broken": .unreadable, "Dot": .unreadable, "Docker": .services, "Daemon": .services, "Helper": .services])
        for app in apps {
            #expect(throws: RemovalError.notAllowed) { try box.uninstaller.moveApp(app) }
            #expect(box.uninstaller.footprint(of: app, among: apps).items.isEmpty)
        }
        for path in ["Library/Containers/com.docker.docker", "Library/Containers/COM.docker.docker/Data", "Library/Containers", "Library"] { #expect(Uninstaller.isProtected(path)) }
        #expect(!Uninstaller.isProtected("Library/Containers/com.docker.dockerx"))
    }

    @Test func refusesAChangedOrMisplacedApp() throws {
        let box = try Sandbox()
        try box.app("Applications/Tool.app", id: "com.acme.tool")
        let app = box.uninstaller.apps()[0]
        // Same path, different app.
        try FileManager.default.moveItem(atPath: app.path, toPath: box.home + "/kept.app")
        try box.app("Applications/Tool.app", id: "com.other.tool")
        #expect(throws: RemovalError.changed) { try box.uninstaller.check(app) }
        let strict = Uninstaller(home: box.home, appFolders: [box.home + "/Elsewhere"])
        #expect(throws: RemovalError.notAllowed) { try strict.check(app) }
    }

    @Test func leftoversWaitForTheApp() throws {
        let box = try Sandbox()
        try box.app("Applications/Tool.app", id: "com.acme.tool"); try box.file("Library/Preferences/com.acme.tool.plist")
        let apps = box.uninstaller.apps(), items = box.uninstaller.footprint(of: apps[0], among: apps).items
        let early = box.uninstaller.moveLeftovers(items, of: apps[0], among: [])
        #expect(early.moved.isEmpty && early.problems.count == 1 && box.exists("Library/Preferences/com.acme.tool.plist"))
    }

    @Test func movesAndPutsBack() throws {
        let box = try Sandbox()
        let token = "cleaner-test-" + UUID().uuidString.lowercased(), id = "test.cleaner." + token
        try box.app("Applications/\(token).app", id: id)
        try box.file("Library/Preferences/\(id).plist"); try box.file("Library/Application Support/\(id)/db"); try box.file("Library/Caches/\(id)/c"); try box.file("Library/Caches/keep/c")
        let uninstaller = box.uninstaller, apps = uninstaller.apps(), items = uninstaller.footprint(of: apps[0], among: apps).items
        #expect(items.count == 3)
        let app = try uninstaller.moveApp(apps[0])
        var all = [app]
        defer { for t in all { try? FileManager.default.removeItem(atPath: t.trashPath) } } // only this test's own items
        // A folder replaced since it was shown is left alone.
        let cache = box.home + "/Library/Caches/\(id)"
        try FileManager.default.moveItem(atPath: cache, toPath: box.home + "/moved"); try box.file("Library/Caches/\(id)/new")
        let result = uninstaller.moveLeftovers(items, of: apps[0], among: [])
        all += result.moved
        #expect(result.moved.count == 2 && result.problems.count == 1)
        #expect(!box.exists("Applications/\(token).app") && !box.exists("Library/Preferences/\(id).plist") && box.exists("Library/Caches/\(id)/new") && box.exists("Library/Caches/keep/c"))
        let remover = Remover(home: box.home)
        for t in all { try remover.restore(t) }
        #expect(box.exists("Applications/\(token).app/Contents/MacOS/run") && box.exists("Library/Application Support/\(id)/db"))
        #expect(throws: RemovalError.missing) { try remover.restore(app) }
    }

    @Test func findsTheHomebrewName() throws {
        let box = try Sandbox()
        let path = try box.app("Applications/Tool.app", id: "com.acme.tool")
        try box.link("Caskroom/acme-tool/1.0/Tool.app", to: path)
        #expect(box.uninstaller.apps()[0].cask == "acme-tool")
    }
}

@Suite struct OwnFileTests {
    @Test func refusesProtectedPlaces() throws {
        let box = try Sandbox()
        for path in ["Documents/a", "projects/web/package.json", "projects/web/node_modules/lib/i.js", "Library/Preferences/a", ".ssh/id", "Pictures/P.photoslibrary/db/x", "Applications/T.app/Contents/x", "old/.git/config"] { try box.file(path) }
        let outside = try Sandbox(); try outside.file("x/y"); try box.link("shortcut", to: outside.home)
        let remover = Remover(home: box.home)
        for path in ["", "/", "Documents", "documents", "Projects", "Library", "library/Preferences", ".ssh", ".ssh/id", "old/.git", "Pictures/P.photoslibrary/db", "Applications/T.app", "Applications/T.app/Contents",
                     "projects/web/node_modules/lib", "shortcut", "shortcut/x", "Documents/../Documents/a", "Documents//a", "missing"] {
            #expect(throws: RemovalError.self, "\(path)") { try remover.checkOwn(box.home + "/" + path) }
        }
        for path in ["/", box.home, "/Applications", "/usr/bin/true", outside.home + "/x"] { #expect(throws: RemovalError.self) { try remover.checkOwn(path) } }
        for path in ["Documents/a", "projects/web", "old", "Pictures/P.photoslibrary"] { _ = try remover.checkOwn(box.home + "/" + path) }
    }

    @Test func movesAFolderAndPutsItBack() throws {
        let box = try Sandbox()
        let name = "cleaner-test-" + UUID().uuidString
        try box.file("Documents/\(name)/deep/file"); try box.file("Documents/keep")
        let remover = Remover(home: box.home), path = box.home + "/Documents/" + name, identity = try remover.checkOwn(path)
        #expect(throws: RemovalError.changed) { try remover.trashOwn(path, expecting: FileIdentity(inode: 1, device: identity.device), bytes: 1) }
        let moved = try remover.trashOwn(path, expecting: identity, bytes: 1)
        defer { try? FileManager.default.removeItem(atPath: moved.trashPath) }
        #expect(!box.exists("Documents/" + name) && box.exists("Documents/keep"))
        // Something new in the old place is never overwritten.
        try box.file("Documents/\(name)/new")
        #expect(throws: RemovalError.self) { try remover.restore(moved) }
        #expect(box.exists("Documents/\(name)/new"))
        try FileManager.default.removeItem(atPath: path)
        // Something else under the Trash name is never put back.
        let fake = Remover.Trashed(path: path, trashPath: moved.trashPath, bytes: 1, inode: 1, device: identity.device)
        #expect(throws: RemovalError.changed) { try remover.restore(fake) }
        try remover.restore(moved)
        #expect(box.exists("Documents/\(name)/deep/file"))
    }
}

@Suite struct TemporaryTests {
    @Test func appCachesNeedAKnownApp() throws {
        let box = try Sandbox()
        for path in ["minecraft/saves/Cache/level.dat", "minecraft/Cache/x", "Slack/Cache/x", "Slack/Code Cache/x", "Slack/Local Storage/x", "Slack/storage/Cache/x"] { try box.file("Library/Application Support/" + path) }
        let names = Catalog(home: box.home, fullAccess: true).candidates().map(\.name)
        #expect(names == ["Slack, Cache", "Slack, Code Cache"])
        let remover = Remover(home: box.home), root = "Library/Application Support/"
        for path in ["minecraft/Cache", "minecraft/saves/Cache", "Slack", "Slack/Local Storage", "Slack/storage/Cache"] {
            #expect(throws: RemovalError.notAllowed, "\(path)") { try remover.remove(box.item(.appCaches, root + path)) }
        }
        // Open apps hold a lock naming their process.
        try box.link(root + "Slack/SingletonLock", to: "my-mac-\(getpid())")
        #expect(throws: RemovalError.inUse) { try remover.remove(box.item(.appCaches, root + "Slack/Cache")) }
        try FileManager.default.removeItem(atPath: box.home + "/" + root + "Slack/SingletonLock")
        _ = try remover.remove(box.item(.appCaches, root + "Slack/Cache"))
        #expect(!box.exists(root + "Slack/Cache") && box.exists(root + "Slack/Local Storage/x"))
    }

    @Test func toolCachesSkipSignIns() throws {
        let box = try Sandbox()
        for path in ["huggingface/hub/model", "huggingface/token", "gh/x", "yt-dlp/x", "uv/x"] { try box.file(".cache/" + path) }
        let items = Catalog(home: box.home, fullAccess: true).candidates()
        #expect(Set(items.filter { $0.category == .temporary }.map(\.path)) == [box.home + "/.cache/huggingface/hub", box.home + "/.cache/yt-dlp"])
        #expect(items.filter { $0.path.hasSuffix("/uv") }.count == 1)
        #expect(throws: RemovalError.notAllowed) { try Remover(home: box.home).remove(box.item(.temporary, ".cache/huggingface")) }
    }

    /// Change times cannot be set back, so age is judged from a pretend "now".
    @Test func temporaryItemsMustBeIdle() throws {
        let box = try Sandbox(), later = Date.now.addingTimeInterval(3 * 86_400), temp = box.home
        try box.file("old/a/b"); try box.file("com.apple.thing/a"); try box.file("build.lock"); try box.file("shut/in/a"); try box.file("mixed/a")
        chmod(temp + "/shut/in", 0); defer { chmod(temp + "/shut/in", 0o700) }
        mkfifo(temp + "/mixed/pipe", 0o600)
        #expect(Catalog.isAbandoned(temp, "old", now: later))
        #expect(!Catalog.isAbandoned(temp, "old"))
        for name in ["com.apple.thing", "build.lock", "shut", "mixed", "missing", "..", "", "old/a"] { #expect(!Catalog.isAbandoned(temp, name, now: later), "\(name)") }
        let soon = Date.now.addingTimeInterval(86_400 * 4)
        var times = [timeval(tv_sec: Int(soon.timeIntervalSince1970), tv_usec: 0)]; times.append(times[0])
        #expect(lutimes(temp + "/old/a/b", &times) == 0)
        #expect(!Catalog.isAbandoned(temp, "old", now: later)) // one fresh file deep inside is enough
    }

    @Test func temporaryRemovalStaysInItsFolder() throws {
        let box = try Sandbox(), temp = try Sandbox()
        try temp.file("fresh/a"); try temp.file("x/y/z")
        let remover = Remover(home: box.home, temp: temp.home)
        func item(_ path: String, _ c: CategoryID = .temporary) -> CleanItem { CleanItem(category: c, name: "x", path: temp.home + path) }
        for bad in [item("/x/y"), item("/.."), item("/"), item(""), item("/x", .appCaches), item("/x", .trash)] { #expect(throws: RemovalError.self) { try remover.remove(bad) } }
        #expect(throws: RemovalError.inUse) { try remover.remove(item("/fresh")) }
        #expect(throws: RemovalError.notAllowed) { try Remover(home: box.home).remove(item("/fresh")) }
        #expect(temp.exists("fresh/a") && temp.exists("x/y/z"))
    }

    @Test func noticesOpenFiles() throws {
        let box = try Sandbox(), path = try box.file("busy/log")
        let handle = open(path, O_RDONLY); defer { close(handle) }
        try box.file("idle/log")
        #expect(OpenFiles.names(in: box.home) == ["busy"])
    }
}

@Suite struct TreeTests {
    @Test func movesBranches() {
        let root = DiskNode(name: "r", bytes: 30, children: [DiskNode(name: "a", bytes: 30, children: [DiskNode(name: "b", bytes: 20), DiskNode(name: "c", bytes: 10)])])
        let taken = root.remove(at: ["a", "b"])
        #expect(taken?.bytes == 20 && root.bytes == 10 && root.child("a")!.bytes == 10)
        #expect(root.remove(at: ["a", "zzz"]) == nil && root.bytes == 10)
        root.insert(taken!, at: [".Trash"])
        #expect(root.bytes == 30 && root.child(".Trash")!.child("b")!.bytes == 20)
    }

    @Test func listsSmallItems() throws {
        let box = try Sandbox()
        try box.file("big/a", 100_000); try box.file("small/deep/b", 9000); try box.file("c.txt", 5000)
        let rest = DiskScanner.rest(of: box.home, without: ["big"])
        #expect(Set(rest.map(\.name)) == ["small", "c.txt"])
        #expect(rest.first { $0.name == "small" }?.child("deep")?.child("b") != nil)
    }
}

/// Cases found in the independent review of 1.1.
@Suite struct ReviewTests {
    @Test func locksDeepInsideCount() throws {
        let box = try Sandbox(), later = Date.now.addingTimeInterval(3 * 86_400)
        try box.file("session/database.lock"); try box.file("blocks/blocks.js"); try box.file("closed/a"); chmod(box.home + "/closed/a", 0)
        try box.file("twin/a"); #expect(link(box.home + "/twin/a", box.home + "/elsewhere") == 0)
        #expect(Catalog.isAbandoned(box.home, "blocks", now: later))
        try box.file("lockfile"); try box.file("chat/lockfile-v2"); try box.file("db/data.lock.1")
        for name in ["session", "closed", "twin", "lockfile", "chat", "db"] { #expect(!Catalog.isAbandoned(box.home, name, now: later), "\(name)") }
    }

    @Test func aReplacementIsNotDeleted() throws {
        let box = try Sandbox()
        try box.file(".Trash/old"); try box.file("Library/Caches/com.example/a")
        let trash = box.item(.trash, ".Trash/old"), cache = box.item(.appCaches, "Library/Caches/com.example")
        try FileManager.default.moveItem(atPath: box.home + "/.Trash/old", toPath: box.home + "/kept"); try box.file(".Trash/old")
        #expect(throws: RemovalError.changed) { try Remover(home: box.home).remove(trash) }
        #expect(box.exists(".Trash/old"))
        // A cache its app rebuilt in the meantime is still a cache.
        try FileManager.default.moveItem(atPath: box.home + "/Library/Caches/com.example", toPath: box.home + "/kept2"); try box.file("Library/Caches/com.example/b")
        _ = try Remover(home: box.home).remove(cache)
        #expect(!box.exists("Library/Caches/com.example"))
    }

    @Test func aRenamedJetBrainsAppKeepsToItsOwnFolders() throws {
        let box = try Sandbox()
        try box.app("Applications/PyCharm.app", id: "com.jetbrains.PhpStorm")
        try box.file("Library/Caches/JetBrains/PyCharm2026.1/a"); try box.file("Library/Caches/JetBrains/PhpStorm2026.1/a")
        let apps = box.uninstaller.apps()
        #expect(box.uninstaller.footprint(of: apps[0], among: apps).items.map { ($0.path as NSString).lastPathComponent } == ["PhpStorm2026.1"])
    }

    @Test func lateChangesStopAnUninstall() throws {
        let box = try Sandbox()
        try box.app("Applications/Tool.app", id: "com.acme.tool"); try box.file("Library/Preferences/com.acme.tool.plist")
        let apps = box.uninstaller.apps(), items = box.uninstaller.footprint(of: apps[0], among: apps).items
        try box.plist("SystemLibrary/LaunchDaemons/com.acme.tool.helper.plist", ["Label": "com.acme.tool.helper"])
        #expect(throws: RemovalError.self) { try box.uninstaller.moveApp(apps[0]) }
        #expect(box.exists("Applications/Tool.app"))
        // Moved to a backup folder, not the Trash: nothing is found, and the copy keeps its settings.
        try FileManager.default.moveItem(atPath: apps[0].path, toPath: box.home + "/Backup.app")
        #expect(box.uninstaller.findInTrash(apps[0]) == nil)
        let result = box.uninstaller.moveLeftovers(items, of: apps[0], among: [], copies: { [box.home + "/Backup.app"] })
        #expect(result.moved.isEmpty && box.exists("Library/Preferences/com.acme.tool.plist"))
        // Moved by hand, with the background service still installed.
        let late = box.uninstaller.moveLeftovers(items, of: apps[0], among: [])
        #expect(late.moved.isEmpty && late.problems.count == 1 && box.exists("Library/Preferences/com.acme.tool.plist"))
        try FileManager.default.createDirectory(atPath: box.home + "/.Trash", withIntermediateDirectories: true)
        try FileManager.default.moveItem(atPath: box.home + "/Backup.app", toPath: box.home + "/.Trash/Tool 2.app")
        #expect(box.uninstaller.findInTrash(apps[0])?.trashPath == box.home + "/.Trash/Tool 2.app")
    }

    /// A second copy that appears halfway stops the rest.
    @Test func everyMoveChecksForCopies() throws {
        let box = try Sandbox()
        try box.app("Applications/Tool.app", id: "com.acme.tool")
        try box.file("Library/Preferences/com.acme.tool.plist"); try box.file("Library/Application Support/com.acme.tool/a")
        let apps = box.uninstaller.apps(), items = box.uninstaller.footprint(of: apps[0], among: apps).items
        #expect(items.count == 2)
        try FileManager.default.moveItem(atPath: apps[0].path, toPath: box.home + "/gone.app")
        try box.app("Elsewhere/Tool.app", id: "com.acme.tool")
        var asked = 0
        let result = box.uninstaller.moveLeftovers(items, of: apps[0], among: [], copies: { asked += 1; return [box.home + "/Elsewhere/Tool.app"] })
        #expect(asked == 1 && result.moved.isEmpty && result.problems.count == 1)
        try box.app("Applications/Tool 2.app", id: "com.acme.tool")
        #expect(box.uninstaller.moveLeftovers(items, of: apps[0], among: []).moved.isEmpty)
        #expect(box.exists("Library/Preferences/com.acme.tool.plist") && box.exists("Library/Application Support/com.acme.tool/a"))
    }

    /// Nothing was there when the list was made, so whatever is there now was never approved.
    @Test func somethingNeverSeenIsNotDeleted() throws {
        let box = try Sandbox()
        try box.file("app/package.json")
        let unseen = box.item(.nodeModules, "app/node_modules")
        try box.file("app/node_modules/mine")
        #expect(throws: RemovalError.changed) { try Remover(home: box.home).remove(unseen) }
        #expect(box.exists("app/node_modules/mine"))
    }

    /// Swaps the item at the last moment, between the check and the deletion.
    @Test func aLateSwapIsNotDeleted() throws {
        for folder in [false, true] {
            let box = try Sandbox(), path = folder ? ".Trash/old/a" : ".Trash/old"
            try box.file(path)
            let item = box.item(.trash, ".Trash/old"), home = box.home, once = OSAllocatedUnfairLock(initialState: false)
            let swap: @Sendable () -> Bool = {
                if once.withLock({ let done = $0; $0 = true; return !done }) {
                    rename(home + "/.Trash/old", home + "/kept")
                    if folder { mkdir(home + "/.Trash/old", 0o755) }
                    FileManager.default.createFile(atPath: home + "/" + path, contents: Data("new".utf8))
                }
                return false
            }
            #expect(throws: RemovalError.changed) { try Remover(home: box.home).remove(item, stop: swap) }
            #expect(box.exists(path) && box.exists("kept"))
        }
    }

    @Test func aLockedFolderIsNotMissing() throws {
        let box = try Sandbox()
        let path = try box.file("Holder/in/a.txt"), seen = try Remover(home: box.home).checkOwn(path)
        chmod(box.home + "/Holder/in", 0o400); defer { chmod(box.home + "/Holder/in", 0o700) }
        do { _ = try Remover(home: box.home).trashOwn(path, expecting: seen, bytes: 1); Issue.record("moved") }
        catch { #expect((error as? RemovalError)?.canRetry == true, "\(error)") }
    }
}

@Suite struct DeveloperTests {
    @Test func findsBuildOutputByItsProject() throws {
        let box = try Sandbox()
        try box.file("rust/Cargo.toml"); try box.file("rust/target/debug/a", 6_000_000)
        try box.file("photos/target/a", 6_000_000)
        try box.file("py/.venv/pyvenv.cfg"); try box.file("py/.venv/lib/a", 6_000_000)
        try box.file("web/package.json"); try box.file("web/node_modules/a/vendor/b", 6_000_000)
        try box.file("app/Package.swift"); try box.file("app/.build/a", 6_000_000)
        let items = DevCatalog.projects(box.scan().artifacts)
        #expect(Set(items.map(\.kind)) == [.rust, .python, .modules, .swift] && items.count == 4)
    }

    @Test func listsToolStorage() throws {
        let box = try Sandbox()
        try box.file("Library/Developer/Xcode/Archives/2026-01-02/App.xcarchive/a"); try box.file(".ollama/models/a"); try box.file(".nvm/versions/node/v22.1.0/a")
        try box.file("Library/Containers/com.docker.docker/Data/a")
        #expect(DevCatalog.tools(home: box.home, fullAccess: false).map(\.name) == ["App", "Ollama models", "Node 22.1.0"])
        #expect(DevCatalog.tools(home: box.home, fullAccess: true).contains { $0.name == "Docker" })
    }
}

@Suite struct MemoryTests {
    @Test func addsUp() throws {
        let now = try #require(MemorySample.now())
        #expect(now.total > 0 && now.app + now.wired + now.compressed + now.cached + now.free <= now.total + now.total / 10 && (0...1).contains(now.available))
    }

    @Test func groupsHelpersWithTheirApp() {
        let paths: [pid_t: String] = [1: "/Applications/A.app/Contents/MacOS/A", 2: "/Applications/A.app/Contents/Frameworks/H.app/Contents/MacOS/H", 3: "/usr/local/bin/node", 4: "/usr/sbin/tool"]
        let groups = MemoryUse.group([.init(pid: 1, owner: 1, path: paths[1]!, bytes: 5), .init(pid: 2, owner: 2, path: paths[2]!, bytes: 7), .init(pid: 3, owner: 1, path: paths[3]!, bytes: 9), .init(pid: 4, owner: 4, path: paths[4]!, bytes: 2)], paths)
        #expect(groups.map(\.name) == ["A", "tool"] && groups[0].bytes == 21 && groups[0].count == 3 && groups[0].parts.map(\.name) == ["node", "H", "A"] && !groups[1].isApp)
    }

    @Test func measuresThisProcess() { #expect(MemoryUse.read().groups.contains { $0.pids.contains(getpid()) && $0.bytes > 0 }) }
}
