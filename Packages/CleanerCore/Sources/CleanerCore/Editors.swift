import Darwin
import Foundation

/// Finds editor versions and extensions that nothing uses any more. The scan and the remover both ask here, so every rule is
/// checked again right before anything goes. Whenever something cannot be read, the answer is that everything is still in use.
struct Editors {
    let home: String
    static let caches = "Library/Caches/JetBrains", settings = "Library/Application Support/JetBrains", logs = "Library/Logs/JetBrains"
    static let extensions = ".vscode/extensions", codeData = "Library/Application Support/Code"

    // MARK: JetBrains

    /// Splits "PhpStorm2026.10" into its product and version. Anything else in those folders is not a version.
    static func version(_ folder: String) -> (product: String, parts: [Int])? {
        guard let match = folder.wholeMatch(of: /([A-Za-z]+)([0-9]{4}(?:\.[0-9]{1,4})+)/) else { return nil }
        return (String(match.1), match.2.split(separator: ".").compactMap { Int($0) })
    }

    static func name(_ folder: String, old: Bool) -> String {
        guard old, let (product, parts) = version(folder) else { return folder }
        return "\(product) \(parts.map(String.init).joined(separator: ".")), old version"
    }

    /// Versions inside `parent` that no installed app uses, never including the newest one of each product there.
    func old(in parent: String) -> Set<String> {
        let found = folders(in: parent).compactMap { name in Self.version(name).map { (name: name, product: $0.product.lowercased(), parts: $0.parts) } }
        guard !found.isEmpty, let installed = installed() else { return [] }
        return Set(found.filter { one in
            !installed.contains(one.name.lowercased()) && found.contains { $0.product == one.product && one.parts.lexicographicallyPrecedes($0.parts) }
        }.map(\.name))
    }

    /// Every folder a version keeps its data in. An open editor may only have something open in one of them.
    func places(of version: String) -> [String] { [Self.caches, Self.settings, Self.logs].map { "\(home)/\($0)/\(version)" } }

    /// The data folder names of all installed JetBrains apps, lowercased. Nil when any app or folder could not be read.
    // shortcut: a Toolbox set to install somewhere else is not searched, add that folder once its settings file can be checked on a real Mac
    private func installed() -> Set<String>? {
        var names = Set<String>()
        for (folder, depth) in (home == NSHomeDirectory() ? [("/Applications", 2)] : []) + [(home + "/Applications", 2), (home + "/" + Self.settings + "/Toolbox/apps", 5)] {
            guard collect(folder, depth, &names) else { return nil }
        }
        return names
    }

    private func collect(_ folder: String, _ depth: Int, _ names: inout Set<String>) -> Bool {
        var info = stat()
        guard stat(folder, &info) == 0 else { return errno == ENOENT }
        guard info.st_mode & S_IFMT == S_IFDIR else { return true }
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return false }
        for entry in entries where !entry.hasPrefix(".") {
            let path = folder + "/" + entry
            guard entry.lowercased().hasSuffix(".app") else {
                if depth > 1, !collect(path, depth - 1, &names) { return false }
                continue
            }
            let id = (NSDictionary(contentsOfFile: path + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String)?.lowercased() ?? "", about = path + "/Contents/Resources/product-info.json"
            // Toolbox installs the editors, it is not one.
            guard !id.hasPrefix("com.jetbrains.toolbox"), id.hasPrefix("com.jetbrains.") || lstat(about, &info) == 0 else { continue }
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: about)), let product = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = product["dataDirectoryName"] as? String, !name.isEmpty else { return false }
            names.insert(name.lowercased())
        }
        return true
    }

    // MARK: VS Code

    /// Extension folders that neither VS Code nor any of its profiles lists, untouched for a week.
    /// Insiders, VSCodium and Cursor are left out until their layout has been checked on a real Mac.
    func unusedExtensions(now: Date = .now) -> [String] {
        guard isFolder(".vscode"), let main = listed(Self.extensions + "/extensions.json", missing: nil) else { return [] }
        let profiles = Self.codeData + "/User/profiles"
        var used = main, info = stat()
        if lstat(home + "/" + profiles, &info) == 0 {
            guard let all = try? FileManager.default.contentsOfDirectory(atPath: home + "/" + profiles) else { return [] }
            for profile in all { guard let names = listed("\(profiles)/\(profile)/extensions.json", missing: []) else { return [] }; used.formUnion(names) }
        } else if errno != ENOENT { return [] }
        return folders(in: Self.extensions).filter { name in
            !used.contains(name.lowercased()) && (!name.hasPrefix(".") || Self.isUnfinished(name)) && Catalog.lastActivity("\(home)/\(Self.extensions)/\(name)") < now.addingTimeInterval(-7 * 86_400)
        }
    }

    /// VS Code unpacks an extension under a dot and a random name, and renames it when done.
    static func isUnfinished(_ name: String) -> Bool { name.hasPrefix(".") && UUID(uuidString: String(name.dropFirst())) != nil }

    /// The folders an extensions.json refers to, lowercased. `missing` when there is no such file, nil when it does not say clearly.
    private func listed(_ relative: String, missing: Set<String>?) -> Set<String>? {
        var info = stat()
        guard lstat(home + "/" + relative, &info) == 0 else { return errno == ENOENT || errno == ENOTDIR ? missing : nil }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: home + "/" + relative)), let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var names = Set<String>()
        for entry in entries {
            let found = [entry["relativeLocation"], (entry["location"] as? [String: Any])?["path"]].compactMap { ($0 as? String).map { ($0 as NSString).lastPathComponent.lowercased() } }.filter { !$0.isEmpty }
            guard !found.isEmpty else { return nil }
            names.formUnion(found)
        }
        return names
    }

    // MARK: Folders

    /// Real folders directly inside, never links.
    private func folders(in relative: String) -> [String] {
        guard isFolder(relative) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: home + "/" + relative)) ?? []).filter { isFolder(relative + "/" + $0) }.sorted()
    }
    func isFolder(_ relative: String) -> Bool { var s = stat(); return lstat(home + "/" + relative, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR }
}
