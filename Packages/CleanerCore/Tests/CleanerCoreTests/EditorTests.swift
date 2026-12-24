import Darwin
import Foundation
import Testing
@testable import CleanerCore

private let free: @Sendable ([String]) -> [String: Set<String>]? = { _ in [:] }

private extension Sandbox {
    static let caches = "Library/Caches/JetBrains/", settings = "Library/Application Support/JetBrains/", extensions = ".vscode/extensions/", code = "Library/Application Support/Code/User/"

    func text(_ path: String, _ text: String) throws { try file(path, 0); try Data(text.utf8).write(to: URL(fileURLWithPath: home + "/" + path)) }
    func app(_ name: String, id: String = "com.jetbrains.ide", folder: String?, at place: String = "Applications") throws {
        let contents = "\(place)/\(name).app/Contents"
        try file(contents + "/Info.plist", 0)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0).write(to: URL(fileURLWithPath: home + "/" + contents + "/Info.plist"))
        if let folder { try text(contents + "/Resources/product-info.json", #"{"name":"x","dataDirectoryName":"\#(folder)"}"#) }
    }
    /// Caches and settings, the way every JetBrains version keeps them.
    func versions(_ names: String...) throws { for name in names { try file(Self.caches + name + "/index/a"); try file(Self.settings + name + "/options/a.xml") } }
    func extensionFolder(_ name: String, days: Double = 30) throws { try file(Self.extensions + name + "/package.json"); for p in [name + "/package.json", name] { try age(Self.extensions + p, days: days) } }
    func list(_ path: String, _ names: String...) throws {
        try text(path, "[" + names.map { #"{"identifier":{"id":"x"},"version":"1","location":{"$mid":1,"path":"\#(home)/.vscode/extensions/\#($0)","scheme":"file"},"relativeLocation":"\#($0)"}"# }.joined(separator: ",") + "]")
    }
    func items(_ holders: @escaping @Sendable ([String]) -> [String: Set<String>]? = free) -> [CleanItem] { Catalog(home: home, fullAccess: true, holders: holders).candidates() }
    func names(_ category: CategoryID, under folder: String) -> Set<String> { Set(items().filter { $0.category == category && $0.path.hasPrefix(home + "/" + folder) }.map { ($0.path as NSString).lastPathComponent }) }
    func old() -> Set<String> { names(.oldSettings, under: Self.settings) }
    func unused() -> Set<String> { names(.editors, under: Self.extensions) }
    func found(_ path: String) throws -> CleanItem { try #require(items().first { $0.path == home + "/" + path }) }
    var remover: Remover { Remover(home: home, holders: free) }
}

@Suite struct JetBrainsTests {
    @Test func versionPartsAreNumbers() throws {
        let box = try Sandbox()
        try box.versions("PhpStorm2026.2", "PhpStorm2026.10")
        #expect(box.old() == ["PhpStorm2026.2"])
        let cache = try box.found(Sandbox.caches + "PhpStorm2026.2"), newest = try box.found(Sandbox.caches + "PhpStorm2026.10")
        #expect(cache.name == "PhpStorm 2026.2, old version" && cache.category == .editors && cache.category.safety == .review)
        #expect(cache.note?.contains("Local History") == true && newest.note?.contains("Local History") == true)
        #expect(!newest.name.contains("old"))
    }

    @Test func installedAndNewestVersionsAreKept() throws {
        let box = try Sandbox()
        try box.versions("PhpStorm2025.1", "PhpStorm2025.3", "PhpStorm2026.1", "WebStorm2024.3")
        try box.versions("Air", "consentOptions", "PhpStorm2024.1-backup", "bl") // never a version
        #expect(box.old() == ["PhpStorm2025.1", "PhpStorm2025.3"]) // no app installed: the newest of each stays
        try box.app("PhpStorm", folder: "PhpStorm2025.1")
        #expect(box.old() == ["PhpStorm2025.3"])
        try box.app("Other", folder: "phpstorm2025.3", at: Sandbox.settings + "Toolbox/apps/PhpStorm/ch-0/253.1")
        #expect(box.old().isEmpty)
    }

    @Test func newestIsJudgedPerPlace() throws {
        let box = try Sandbox()
        try box.file(Sandbox.caches + "GoLand2026.1/a"); try box.file(Sandbox.settings + "GoLand2025.1/a")
        #expect(box.old().isEmpty) // the only settings there are
    }

    @Test(arguments: ["not json", "{}", #"{"dataDirectoryName":""}"#, nil]) func unreadableAppMeansNothingIsOld(_ info: String?) throws {
        let box = try Sandbox()
        try box.versions("PhpStorm2025.1", "PhpStorm2026.1")
        let item = try box.found(Sandbox.settings + "PhpStorm2025.1"), cache = try box.found(Sandbox.caches + "PhpStorm2025.1")
        try box.app("WebStorm", folder: nil)
        if let info { try box.text("Applications/WebStorm.app/Contents/Resources/product-info.json", info) }
        #expect(box.old().isEmpty)
        #expect(!box.items().contains { $0.name.contains("old version") })
        // Found while it was readable, checked again when it no longer is.
        #expect(throws: RemovalError.notAllowed) { try box.remover.moveOldSettings(item) }
        #expect(throws: RemovalError.changed) { try box.remover.remove(cache) }
        #expect(box.exists(Sandbox.settings + "PhpStorm2025.1/options/a.xml") && box.exists(Sandbox.caches + "PhpStorm2025.1/index/a"))
    }

    @Test func unreadableAppFolderMeansNothingIsOld() throws {
        let box = try Sandbox()
        try box.versions("PhpStorm2025.1", "PhpStorm2026.1"); try box.app("Any", id: "com.example.any", folder: nil)
        #expect(box.old() == ["PhpStorm2025.1"]) // other apps do not matter
        try box.app("JetBrains Toolbox", id: "com.jetbrains.toolbox", folder: nil)
        #expect(box.old() == ["PhpStorm2025.1"]) // Toolbox is not an editor
        chmod(box.home + "/Applications", 0); defer { chmod(box.home + "/Applications", 0o755) }
        #expect(box.old().isEmpty)
    }

    @Test func onlyTheVersionInUseIsBlocked() throws {
        let box = try Sandbox(), home = box.home
        try box.versions("PhpStorm2026.1", "WebStorm2025.1", "WebStorm2026.1"); try box.app("PhpStorm", folder: "PhpStorm2026.1")
        let open: @Sendable ([String]) -> [String: Set<String>]? = { Dictionary(uniqueKeysWithValues: $0.filter { $0.hasSuffix("/PhpStorm2026.1") }.map { ($0, ["/x"]) }) }
        let remover = Remover(home: home, holders: open), current = try box.found(Sandbox.caches + "PhpStorm2026.1"), old = try box.found(Sandbox.caches + "WebStorm2025.1")
        #expect(current.owners.isEmpty && old.owners.isEmpty) // one open editor no longer stands for all of them
        #expect(throws: RemovalError.inUse) { try remover.remove(current) }
        #expect(throws: RemovalError.inUse) { try Remover(home: home, holders: { _ in nil }).remove(old) }
        #expect(throws: RemovalError.inUse) { try Remover(home: home, holders: { _ in nil }).moveOldSettings(box.found(Sandbox.settings + "WebStorm2025.1")) }
        #expect(try remover.remove(old).complete)
        #expect(box.exists(Sandbox.caches + "PhpStorm2026.1") && !box.exists(Sandbox.caches + "WebStorm2025.1"))
    }

    /// A version counts as open when any of its folders is, seen through the real check.
    @Test func openCacheProtectsTheSettingsToo() throws {
        let box = try Sandbox()
        try box.versions("PhpStorm2025.1", "PhpStorm2026.1")
        let item = try box.found(Sandbox.settings + "PhpStorm2025.1")
        let tail = Process(); tail.executableURL = URL(fileURLWithPath: "/usr/bin/tail"); tail.arguments = ["-f", box.home + "/" + Sandbox.caches + "PhpStorm2025.1/index/a"]; tail.standardOutput = Pipe()
        try tail.run(); defer { tail.terminate() }
        usleep(400_000)
        #expect(throws: RemovalError.inUse) { try Remover(home: box.home).moveOldSettings(item) }
        #expect(box.exists(Sandbox.settings + "PhpStorm2025.1"))
    }

    @Test func linkedAndSwappedVersionsAreRefused() throws {
        let outside = try Sandbox(), box = try Sandbox()
        try outside.file("real/a"); try box.versions("PhpStorm2025.1", "PhpStorm2025.2", "PhpStorm2026.1")
        for place in [Sandbox.caches, Sandbox.settings] {
            try box.link(place + "PhpStorm2024.1", to: outside.home + "/real")
            #expect(!box.items().contains { $0.path.hasSuffix("PhpStorm2024.1") })
        }
        #expect(throws: RemovalError.self) { try box.remover.remove(box.item(.editors, Sandbox.caches + "PhpStorm2024.1")) }
        #expect(throws: RemovalError.self) { try box.remover.moveOldSettings(box.item(.oldSettings, Sandbox.settings + "PhpStorm2024.1", .trash)) }
        let cache = try box.found(Sandbox.caches + "PhpStorm2025.1"), settings = try box.found(Sandbox.settings + "PhpStorm2025.1")
        for place in [Sandbox.caches, Sandbox.settings] {
            try FileManager.default.moveItem(atPath: box.home + "/" + place + "PhpStorm2025.1", toPath: box.home + "/" + place + "aside")
            try box.file(place + "PhpStorm2025.1/new")
        }
        #expect(throws: RemovalError.changed) { try box.remover.remove(cache) }
        #expect(throws: RemovalError.changed) { try box.remover.moveOldSettings(settings) }
        #expect(outside.exists("real/a") && box.exists(Sandbox.settings + "PhpStorm2025.1/new") && box.exists(Sandbox.caches + "PhpStorm2025.1/new"))
    }

    @Test func oldSettingsOnlyGoToTheTrashAndComeBack() throws {
        let box = try Sandbox()
        try box.versions("PhpStorm2025.1", "PhpStorm2026.1")
        let item = try box.found(Sandbox.settings + "PhpStorm2025.1")
        #expect(item.removal == .trash && item.category.safety == .review && Goal.pick(1, from: [CleanItem(category: .oldSettings, name: "x", path: item.path, bytes: 5)]).isEmpty)
        #expect(throws: RemovalError.notAllowed) { try box.remover.remove(item) }
        for path in ["PhpStorm2025.1", "PhpStorm2026.1"] { #expect(throws: RemovalError.notAllowed) { try box.remover.remove(box.item(.oldSettings, Sandbox.settings + path)) } }
        for path in ["PhpStorm2026.1", "PhpStorm2025.1/options", "consentOptions", ""] { #expect(throws: RemovalError.self) { try box.remover.moveOldSettings(box.item(.oldSettings, Sandbox.settings + path, .trash)) } }
        let moved = try box.remover.moveOldSettings(item)
        defer { try? FileManager.default.removeItem(atPath: moved.trashPath) } // only this test's own item
        #expect(!box.exists(Sandbox.settings + "PhpStorm2025.1") && FileManager.default.fileExists(atPath: moved.trashPath + "/options/a.xml"))
        try box.remover.restore(moved)
        #expect(box.exists(Sandbox.settings + "PhpStorm2025.1/options/a.xml"))
    }
}

@Suite struct ExtensionTests {
    @Test func onlyUnreferencedFoldersAreOffered() throws {
        let box = try Sandbox()
        for name in ["a.used-1.0.0", "a.used-0.9.0", "b.profile-1.0.0", ".3949ad73-67dd-41cf-9302-1a9cc8cf0930", ".hidden"] { try box.extensionFolder(name) }
        try box.extensionFolder("c.fresh-1.0.0", days: 6)
        try box.list(Sandbox.extensions + "extensions.json", "a.used-1.0.0"); try box.list(Sandbox.code + "profiles/-7a/extensions.json", "b.profile-1.0.0")
        try box.file(Sandbox.code + "profiles/builtin/agents/x") // a profile without a list of its own
        #expect(box.unused() == ["a.used-0.9.0", ".3949ad73-67dd-41cf-9302-1a9cc8cf0930"])
        let item = try box.found(Sandbox.extensions + "a.used-0.9.0")
        #expect(item.category.safety == .review && item.owners == ["com.microsoft.VSCode"])
        for name in ["a.used-1.0.0", "b.profile-1.0.0", "c.fresh-1.0.0", ".hidden", "extensions.json"] { #expect(throws: RemovalError.notAllowed) { try box.remover.remove(box.item(.editors, Sandbox.extensions + name)) } }
        // A profile starts using it after the scan.
        try box.list(Sandbox.code + "profiles/new/extensions.json", "a.used-0.9.0")
        #expect(throws: RemovalError.notAllowed) { try box.remover.remove(item) }
        try FileManager.default.removeItem(atPath: box.home + "/" + Sandbox.code + "profiles/new")
        #expect(try box.remover.remove(item).complete)
        #expect(!box.exists(Sandbox.extensions + "a.used-0.9.0") && box.exists(Sandbox.extensions + "a.used-1.0.0"))
    }

    @Test(arguments: ["{", "{}", "[1]", #"[{"identifier":{"id":"x"}}]"#, nil]) func missingOrBrokenListMeansNothing(_ text: String?) throws {
        let box = try Sandbox()
        try box.extensionFolder("a.a-1.0.0"); try box.extensionFolder("b.b-1.0.0")
        #expect(box.unused().isEmpty)
        if let text { try box.text(Sandbox.extensions + "extensions.json", text) }
        #expect(box.unused().isEmpty)
        #expect(throws: RemovalError.notAllowed) { try box.remover.remove(box.item(.editors, Sandbox.extensions + "a.a-1.0.0")) }
        // The same goes for a profile's list, or a link that leads nowhere.
        try box.list(Sandbox.extensions + "extensions.json", "a.a-1.0.0")
        #expect(box.unused() == ["b.b-1.0.0"])
        if let text { try box.text(Sandbox.code + "profiles/p/extensions.json", text) } else { try box.link(Sandbox.code + "profiles/p/extensions.json", to: "/nowhere") }
        #expect(box.unused().isEmpty)
    }

    @Test func openEditorLinksAndSwapsAreRefused() throws {
        let outside = try Sandbox(), box = try Sandbox(), home = box.home
        try outside.file("real/package.json"); try outside.age("real", days: 30)
        try box.extensionFolder("a.a-1.0.0"); try box.link(Sandbox.extensions + "l.l-1.0.0", to: outside.home + "/real"); try box.age(Sandbox.extensions + "l.l-1.0.0", days: 30)
        try box.list(Sandbox.extensions + "extensions.json")
        #expect(box.unused() == ["a.a-1.0.0"])
        let item = try box.found(Sandbox.extensions + "a.a-1.0.0")
        #expect(throws: RemovalError.self) { try box.remover.remove(box.item(.editors, Sandbox.extensions + "l.l-1.0.0")) }
        // VS Code keeps its data folder open, not the extension itself.
        let open: @Sendable ([String]) -> [String: Set<String>]? = { $0.contains(home + "/Library/Application Support/Code") ? [home + "/Library/Application Support/Code": ["/x"]] : [:] }
        let unknown: @Sendable ([String]) -> [String: Set<String>]? = { _ in nil }
        for holders in [open, unknown] {
            #expect(!box.items(holders).contains { $0.path == item.path })
            #expect(throws: RemovalError.inUse) { try Remover(home: home, holders: holders).remove(item) }
        }
        try FileManager.default.moveItem(atPath: item.path, toPath: home + "/aside"); try box.extensionFolder("a.a-1.0.0")
        #expect(throws: RemovalError.changed) { try box.remover.remove(item) }
        #expect(outside.exists("real/package.json") && box.exists(Sandbox.extensions + "a.a-1.0.0"))
    }
}

@Suite struct NeverOfferedTests {
    @Test func chatsCollectionsAndEditorDataStay() throws {
        let box = try Sandbox(), support = "Library/Application Support/"
        for app in ["Claude", "Codex", "Postman", "Insomnia", "Code"] { try box.chromium(support + app) }
        let never = [".claude/projects/a/chat.jsonl", ".claude/plugins/p/node_modules/a/i.js", ".codex/sessions/a.jsonl", support + "Claude/vm_bundles/claudevm.bundle/rootfs.img", support + "Claude/local-agent-mode-sessions/a",
                     support + "Claude/IndexedDB/a", support + "Insomnia/insomnia.Request.db", support + "Postman/storage/a", support + "Postman/Partitions/p/IndexedDB/a",
                     support + "Code/User/workspaceStorage/a/state.vscdb", support + "Code/User/globalStorage/state.vscdb", support + "Code/User/History/a/b"]
        for path in never { try box.file(path) }
        try box.file(".claude/plugins/p/package.json")
        let catalog = Catalog(home: box.home, fullAccess: true, holders: free), items = catalog.candidates() + catalog.unusedModules([box.home + "/.claude/plugins/p/node_modules": 5_000_000], days: -1)
        for path in never {
            #expect(!items.contains { (box.home + "/" + path).hasPrefix($0.path + "/") || $0.path == box.home + "/" + path }, "\(path)")
            for part in [path, (path as NSString).deletingLastPathComponent] { for category in CategoryID.allCases { #expect(throws: RemovalError.self, "\(part)") { try box.remover.remove(box.item(category, part)) } } }
        }
        for path in never { #expect(box.exists(path)) }
        #expect(Set(DevCatalog.tools(home: box.home, fullAccess: true).filter { $0.kind == .editorData }.map { ($0.path as NSString).lastPathComponent }) == ["workspaceStorage", "globalStorage", "History"])
    }
}
