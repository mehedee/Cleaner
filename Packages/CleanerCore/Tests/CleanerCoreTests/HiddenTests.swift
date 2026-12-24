import Darwin
import Foundation
import Testing
@testable import CleanerCore

private let free: @Sendable ([String]) -> [String: Set<String>]? = { _ in [:] }

extension Sandbox {
    /// A folder laid out the way Chromium apps lay out theirs.
    func chromium(_ folder: String) throws {
        for file in ["Local State", "Preferences", "Cookies", "IndexedDB/db/1", "Local Storage/leveldb/1", "Cache/Cache_Data/f", "Code Cache/js/f", "GPUCache/f", "component_crx_cache/f",
                     "Service Worker/CacheStorage/a/f", "Service Worker/ScriptCache/f", "Crashpad/completed/a.dmp"] { try self.file(folder + "/" + file) }
    }
    func relative(_ items: [CleanItem], _ category: CategoryID) -> Set<String> { Set(items.filter { $0.category == category }.map { String($0.path.dropFirst(home.count + 1)) }) }
}

@Suite struct HiddenStorageTests {
    let support = "Library/Application Support"

    @Test func findsCachesOnlyInProvenFolders() throws {
        let box = try Sandbox()
        try box.chromium(support + "/Widget"); try box.chromium(support + "/Widget/Partitions/main"); try box.chromium(support + "/Maker/Browser/Default")
        try box.file(support + "/Game/Cache/saved-game"); try box.file(support + "/Game/Preferences") // one marker is not proof
        try box.file(support + "/com.apple.thing/Cache/x")
        try box.file(support + "/Widget/logs/old/a.log"); try box.file(support + "/Widget/logs/new/a.log")
        for path in ["old/a.log", "old"] { try box.age(support + "/Widget/logs/" + path, days: 9) }
        let items = Catalog(home: box.home, fullAccess: true, holders: free).candidates()
        let hidden = box.relative(items, .hidden)
        #expect(hidden.isSuperset(of: ["Widget/Cache", "Widget/Code Cache", "Widget/GPUCache", "Widget/Service Worker/ScriptCache", "Widget/Partitions/main/Cache", "Maker/Browser/Default/Cache"].map { support + "/" + $0 }))
        #expect(!hidden.contains { $0.contains("Game") || $0.contains("com.apple") })
        #expect(box.relative(items, .offline).contains(support + "/Widget/Service Worker/CacheStorage"))
        #expect(box.relative(items, .temporary).contains(support + "/Widget/component_crx_cache") && !hidden.contains { $0.hasSuffix("crx_cache") })
        #expect(box.relative(items, .logs) == Set(["Widget/Crashpad/completed", "Widget/Partitions/main/Crashpad/completed", "Maker/Browser/Default/Crashpad/completed", "Widget/logs/old"].map { support + "/" + $0 }))
        for never in ["IndexedDB", "Local Storage", "Cookies", "Preferences"] { #expect(!items.contains { $0.path.contains("/" + never) }) }
        for item in items { try Remover(home: box.home, holders: free).validate(item) }
    }

    @Test func removerProvesItAgain() throws {
        let box = try Sandbox()
        try box.chromium(support + "/Widget"); try box.file(support + "/Game/Cache/saved-game")
        let remover = Remover(home: box.home, holders: free)
        for path in ["Widget/IndexedDB", "Widget/Local Storage", "Widget/Cookies", "Widget", "Game/Cache", "Widget/Cache/Cache_Data", "Widget/Service Worker"] {
            for category in [CategoryID.hidden, .offline, .logs] { #expect(throws: RemovalError.self, "\(path)") { try remover.remove(box.item(category, support + "/" + path)) } }
        }
        // Offline data must not pass as a safe cache.
        #expect(throws: RemovalError.notAllowed) { try remover.remove(box.item(.hidden, support + "/Widget/Service Worker/CacheStorage")) }
        #expect(throws: RemovalError.notAllowed) { try remover.remove(box.item(.hidden, support + "/Widget/component_crx_cache")) }
        #expect(box.exists(support + "/Game/Cache/saved-game") && box.exists(support + "/Widget/Cookies"))
        #expect(try remover.remove(box.item(.hidden, support + "/Widget/Cache")).complete)
        #expect(!box.exists(support + "/Widget/Cache") && box.exists(support + "/Widget/Code Cache"))
    }

    @Test func openOrUncheckableAppsAreLeftAlone() throws {
        let box = try Sandbox()
        try box.chromium(support + "/Widget")
        let item = box.item(.hidden, support + "/Widget/Cache")
        #expect(throws: RemovalError.inUse) { try Remover(home: box.home, holders: { [$0[0]: ["/x"]] }).remove(item) }
        #expect(throws: RemovalError.inUse) { try Remover(home: box.home, holders: { _ in nil }).remove(item) }
        #expect(Catalog(home: box.home, fullAccess: true, holders: { _ in nil }).candidates().isEmpty)
        // Really open, by another program, somewhere else in the same app folder.
        let cat = Process(); cat.executableURL = URL(fileURLWithPath: "/usr/bin/tail"); cat.arguments = ["-f", box.home + "/" + support + "/Widget/Cookies"]; cat.standardOutput = Pipe()
        try cat.run(); defer { cat.terminate() }
        usleep(400_000)
        #expect(throws: RemovalError.inUse) { try Remover(home: box.home).remove(item) }
        #expect(box.exists(support + "/Widget/Cache"))
    }

    @Test func linkedDataFolderIsRefused() throws {
        let outside = try Sandbox(), box = try Sandbox()
        try outside.chromium("Widget")
        try box.link(support + "/Widget", to: outside.home + "/Widget")
        #expect(Catalog(home: box.home, fullAccess: true, holders: free).candidates().isEmpty)
        #expect(throws: RemovalError.self) { try Remover(home: box.home, holders: free).remove(box.item(.hidden, support + "/Widget/Cache")) }
        #expect(outside.exists("Widget/Cache"))
    }

    @Test func containers() throws {
        let box = try Sandbox(), inside = "Data/Library/Caches"
        for id in ["net.example.chat", "com.apple.Notes", "com.docker.docker"] { try box.file("Library/Containers/\(id)/\(inside)/images/a") }
        try box.file("Library/Containers/net.example.chat/Data/Documents/a")
        for id in ["group.net.example.chat", "group.com.apple.notes"] { try box.file("Library/Group Containers/\(id)/Library/Caches/images/a") }
        let items = Catalog(home: box.home, fullAccess: true, holders: free).candidates()
        #expect(box.relative(items, .hidden) == ["Library/Containers/net.example.chat/\(inside)/images"])
        #expect(box.relative(items, .offline) == ["Library/Group Containers/group.net.example.chat/Library/Caches/images"])
        #expect(!Catalog(home: box.home, fullAccess: false, holders: free).candidates().contains { $0.path.contains("Containers") })
        let remover = Remover(home: box.home, holders: free)
        for path in ["com.apple.Notes/\(inside)/images", "com.docker.docker/\(inside)/images", "net.example.chat/Data/Documents", "net.example.chat/\(inside)"] {
            #expect(throws: RemovalError.notAllowed, "\(path)") { try remover.remove(box.item(.hidden, "Library/Containers/" + path)) }
        }
        for item in items where item.category != .docker { #expect(try remover.remove(item).complete) }
        #expect(box.exists("Library/Containers/net.example.chat/\(inside)"))
    }

    @Test func compilerCacheIsOneExactPath() throws {
        let box = try Sandbox(), temp = box.home + "/T"
        try box.file("T/x"); try box.file("C/clang/ModuleCache/a"); try box.file("C/clang/other"); try box.file("C/com.apple.x/a")
        let home = try Sandbox(), remover = Remover(home: home.home, temp: temp, holders: free)
        let items = Catalog(home: home.home, fullAccess: true, temp: temp, holders: free).candidates().filter { $0.category == .compiler }
        #expect(items.map(\.path) == [box.home + "/C/clang/ModuleCache"])
        for path in ["C/clang", "C/clang/other", "C/com.apple.x", "C/clang/ModuleCache/a", "T/x"] { #expect(throws: RemovalError.self, "\(path)") { try remover.remove(box.item(.compiler, path)) } }
        #expect(try remover.remove(items[0]).complete)
        #expect(!box.exists("C/clang/ModuleCache") && box.exists("C/clang/other"))
    }
}

@Suite struct UnfinishedTests {
    /// Leaves things the way a crash between the rename and the end of the delete would.
    private func crash(_ box: Sandbox, _ path: String, _ category: CategoryID) throws -> String {
        let item = box.item(category, path), staged = ".cleaner-" + UUID().uuidString
        let now = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(staged)
        var entry = Unfinished(item: item, staged: staged, identity: try #require(FileIdentity(of: item.path)))
        entry.pid = 0
        Remover(home: box.home).note(entry)
        #expect(rename(item.path, box.home + "/" + now) == 0)
        return now
    }

    @Test func leftoverIsFoundAndFinished() throws {
        let box = try Sandbox(), remover = Remover(home: box.home)
        try box.file("web/node_modules/a/i.js", 400_000)
        let staged = try crash(box, "web/node_modules", .nodeModules), found = remover.unfinished()
        #expect(found.map(\.path) == [box.home + "/web/node_modules"] && found.map(\.now) == [box.home + "/" + staged])
        let outcome = try remover.finish(found[0])
        #expect(outcome.complete && outcome.bytes >= 400_000 && !box.exists(staged) && box.exists("web"))
        #expect(remover.unfinished().isEmpty)
    }

    @Test func onlyWhatTheJournalNames() throws {
        let box = try Sandbox(), remover = Remover(home: box.home), stray = "web/.cleaner-" + UUID().uuidString
        try box.file(stray + "/mine")
        #expect(remover.unfinished().isEmpty) // looks right, but Cleaner has no record of it
        try box.file("web/node_modules/a")
        let staged = try crash(box, "web/node_modules", .nodeModules), entry = remover.unfinished()[0]
        try FileManager.default.removeItem(atPath: box.home + "/" + staged); try box.file(staged + "/new")
        #expect(throws: RemovalError.changed) { try remover.finish(entry) } // something else took the name
        #expect(remover.unfinished().isEmpty && box.exists(staged + "/new") && box.exists(stray + "/mine"))
        var bad = entry; bad.staged = "node_modules"
        remover.note(bad)
        #expect(remover.unfinished().isEmpty)
    }

    @Test func normalAndStoppedRunsLeaveNoRecord() throws {
        let box = try Sandbox(), remover = Remover(home: box.home)
        try box.file("Library/Caches/a/1"); try box.file("Library/Logs/b/1")
        let done = try remover.remove(box.item(.appCaches, "Library/Caches/a"))
        let stopped = try remover.remove(box.item(.logs, "Library/Logs/b"), stop: { true })
        #expect(done.touched && !stopped.touched && remover.unfinished().isEmpty && box.exists("Library/Logs/b/1"))
    }

    @Test func partlyEmptiedTrashIsReported() throws {
        let box = try Sandbox(), count = Counter()
        for i in 0..<6 { try box.file(".Trash/old/\(i)") }
        let outcome = try Remover(home: box.home).remove(box.item(.trash, ".Trash/old"), stop: { count.next() > 6 })
        #expect(outcome.touched && !outcome.complete && box.exists(".Trash/old"))
    }

    private final class Counter: @unchecked Sendable { private var n = 0; func next() -> Int { n += 1; return n } }
}

@Suite struct HistoryTests {
    private func record(_ daysAgo: Double, _ folders: [String: Int64], access: Bool = true) -> ScanRecord {
        ScanRecord(date: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86_400), used: folders.values.reduce(0, +), fullAccess: access, folders: folders)
    }

    @Test func comparesWithAnEarlierDay() throws {
        let box = try Sandbox(), history = ScanHistory(home: box.home), now = record(0, ["Home/Downloads": 9_000_000_000, "Home/Projects": 1_000_000_000, "New": 2_000_000_000])
        #expect(history.add(now) == nil) // nothing to compare with yet
        history.clear()
        _ = history.add(record(40, ["Home/Downloads": 1])); _ = history.add(record(3, ["Home/Downloads": 5_000_000_000, "Home/Projects": 3_000_000_000, "Gone": 1_000_000_000]))
        _ = history.add(record(0.01, ["Home/Downloads": 1]))
        let growth = try #require(history.add(now))
        #expect(growth.since == record(3, [:]).date && growth.net == 3_000_000_000)
        #expect(growth.changes.map(\.key) == ["Home/Downloads", "Home/Projects", "New", "Gone"] || Set(growth.changes.map(\.key)) == ["Home/Downloads", "Home/Projects", "New", "Gone"])
        #expect(growth.changes.first?.key == "Home/Downloads")
        #expect(history.load().count == 3) // one for each day
    }

    @Test func neverComparesDifferentAccessOrOldData() throws {
        let box = try Sandbox(), history = ScanHistory(home: box.home)
        _ = history.add(record(2, ["a": 1], access: false)); _ = history.add(record(100, ["a": 1]))
        #expect(history.add(record(0, ["a": 5_000_000_000])) == nil)
        #expect(!history.load().contains { $0.date < record(91, [:]).date })
    }

    @Test func brokenFileIsIgnoredAndClearWorks() throws {
        let box = try Sandbox(), history = ScanHistory(home: box.home)
        try box.file("Library/Application Support/Cleaner/history.json", 50)
        #expect(history.load().isEmpty)
        _ = history.add(record(0, ["a": 1])); #expect(history.load().count == 1)
        history.clear(); #expect(history.load().isEmpty)
    }
}

@Suite struct GoalTests {
    @Test func safestFirstAndNeverTheTrash() {
        func item(_ c: CategoryID, _ name: String, _ bytes: Int64) -> CleanItem { CleanItem(category: c, name: name, path: "/x/" + name, bytes: bytes) }
        let items = [item(.nodeModules, "modules", 50), item(.appCaches, "a", 10), item(.xcode, "b", 30), item(.trash, "trash", 500), item(.docker, "docker", 900)]
        #expect(Set(Goal.pick(35, from: items).map(\.name)) == ["a", "b"])
        #expect(Goal.pick(25, from: items).map(\.name) == ["b"])
        #expect(Set(Goal.pick(60, from: items).map(\.name)) == ["a", "b", "modules"])
        #expect(!Goal.pick(5000, from: items).contains { $0.name == "trash" || $0.name == "docker" })
        #expect(Goal.pick(0, from: items).isEmpty)
    }
}

@Suite struct CommandTests {
    @Test func onlyForToolsThatAreThere() throws {
        let box = try Sandbox()
        #expect(!DevCatalog.commands(home: box.home).contains { $0.tool == "Go" })
        try box.file("go/pkg/mod/x")
        #expect(DevCatalog.commands(home: box.home).filter { $0.tool == "Go" }.map(\.command) == ["go clean -modcache"])
    }
}
