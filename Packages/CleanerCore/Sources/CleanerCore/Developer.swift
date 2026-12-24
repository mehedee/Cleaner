import Darwin
import Foundation

/// Something a developer tool keeps. Only shown, never removed by Cleaner.
public struct DevItem: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case modules, swift, rust, python, composer, pods, web, archives, android, emulators, models, machines, languages, editorData }
    public let kind: Kind, name: String, path: String
    public var bytes: Int64
    /// The last time the project or item changed.
    public let changed: Date?
    /// The project folder this belongs to, when it belongs to one.
    public let project: String?
    public var id: String { path }
}

/// A command that lets a tool clean up after itself. Cleaner shows it and never runs it.
public struct DevCommand: Identifiable, Sendable {
    public let tool: String, command: String
    /// What running it costs.
    public let loses: String
    public var id: String { command }
}

public enum DevCatalog {
    private static let commands: [(proof: String, DevCommand)] = [
        (".docker", DevCommand(tool: "Docker", command: "docker system prune", loses: "Deletes stopped containers, unused networks, untagged images and the build cache. Volumes stay.")),
        ("Library/Developer/CoreSimulator/Devices", DevCommand(tool: "Simulators", command: "xcrun simctl delete unavailable", loses: "Deletes simulators your Xcode can no longer run, with the apps and data in them.")),
        ("/opt/homebrew/bin/brew", DevCommand(tool: "Homebrew", command: "brew cleanup", loses: "Deletes old versions of what you installed. You can no longer switch back to them offline.")),
        ("/usr/local/bin/brew", DevCommand(tool: "Homebrew", command: "brew cleanup", loses: "Deletes old versions of what you installed. You can no longer switch back to them offline.")),
        ("go/pkg/mod", DevCommand(tool: "Go", command: "go clean -modcache", loses: "Deletes every downloaded module. The next build downloads them again.")),
        ("Library/pnpm/store", DevCommand(tool: "pnpm", command: "pnpm store prune", loses: "Deletes packages no project uses. Going back to an old branch may download them again.")),
        (".local/share/containers", DevCommand(tool: "Podman", command: "podman system prune", loses: "Deletes stopped containers, unused networks and untagged images. Volumes stay.")),
    ]
    /// Commands for the tools found on this Mac.
    public static func commands(home: String) -> [DevCommand] {
        var seen = Set<String>()
        return commands.filter { FileManager.default.fileExists(atPath: $0.proof.hasPrefix("/") ? $0.proof : home + "/" + $0.proof) }.map(\.1).filter { seen.insert($0.id).inserted }
    }

    /// Folder names that may hold build output, with the file next to them (or inside them) that proves it.
    static let folders: [String: (DevItem.Kind, String)] = [
        "node_modules": (.modules, "package.json"), ".build": (.swift, "Package.swift"), "target": (.rust, "Cargo.toml"),
        ".venv": (.python, ""), "venv": (.python, ""), "vendor": (.composer, "composer.json"), "Pods": (.pods, "Podfile"),
        ".next": (.web, "package.json"), ".nuxt": (.web, "package.json"),
    ]

    /// Turns folders found by the scan into items, leaving out lookalikes and anything inside another item.
    public static func projects(_ found: [String: Int64], minimum: Int64 = 5_000_000) -> [DevItem] {
        var kept: [String] = []
        return found.filter { $0.value >= minimum }.sorted { $0.key.count < $1.key.count }.compactMap { path, bytes in
            let project = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
            guard let (kind, proof) = folders[name], !kept.contains(where: { path.hasPrefix($0 + "/") }),
                  FileManager.default.fileExists(atPath: proof.isEmpty ? path + "/pyvenv.cfg" : project + "/" + proof) else { return nil }
            kept.append(path)
            return DevItem(kind: kind, name: name, path: path, bytes: bytes, changed: Catalog.lastActivity(project), project: project)
        }.sorted { $0.bytes > $1.bytes }
    }

    /// Storage that belongs to tools instead of projects. Sizes are left at zero for the caller to fill in.
    public static func tools(home: String, fullAccess: Bool) -> [DevItem] {
        var items: [DevItem] = []
        func add(_ kind: DevItem.Kind, _ name: String, _ relative: String) {
            let path = home + "/" + relative
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return }
            items.append(DevItem(kind: kind, name: name, path: path, bytes: 0, changed: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)), project: nil))
        }
        func list(_ relative: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: home + "/" + relative)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
        func stem(_ name: String) -> String { (name as NSString).deletingPathExtension }

        let archives = "Library/Developer/Xcode/Archives"
        for day in list(archives) { for archive in list(archives + "/" + day) where archive.hasSuffix(".xcarchive") { add(.archives, stem(archive), "\(archives)/\(day)/\(archive)") } }
        for device in list(".android/avd") where device.hasSuffix(".avd") { add(.emulators, stem(device).replacingOccurrences(of: "_", with: " "), ".android/avd/" + device) }
        add(.android, "Android SDK", "Library/Android/sdk")
        for (name, path) in [("Ollama models", ".ollama/models"), ("LM Studio models", ".lmstudio/models"), ("LM Studio models", ".cache/lm-studio/models"), ("Whisper models", ".cache/whisper"),
                             ("GPT4All models", "Library/Application Support/nomic.ai/GPT4All"), ("Jan models", "Library/Application Support/Jan/data")] { add(.models, name, path) }
        for (name, path) in [("OrbStack", ".orbstack"), ("Colima", ".colima"), ("Lima", ".lima"), ("Podman", ".local/share/containers"), ("VirtualBox machines", "VirtualBox VMs"),
                             ("Parallels machines", "Parallels"), ("VMware machines", "Virtual Machines.localized"), ("minikube", ".minikube")] { add(.machines, name, path) }
        // These may hold chats, extension data and edit history.
        for (name, folder) in [("VS Code workspaces", "workspaceStorage"), ("VS Code extension data", "globalStorage"), ("VS Code edit history", "History")] { add(.editorData, name, "\(Editors.codeData)/User/\(folder)") }
        if fullAccess {
            add(.machines, "Docker", "Library/Containers/com.docker.docker/Data")
            add(.machines, "UTM machines", "Library/Containers/com.utmapp.UTM/Data/Documents")
            add(.machines, "OrbStack", "Library/Group Containers/HUAQ24HBR6.dev.orbstack")
        }
        for (name, folder) in [("Node", ".nvm/versions/node"), ("Rust", ".rustup/toolchains"), ("Python", ".pyenv/versions"), ("Ruby", ".rbenv/versions"), ("Java", ".sdkman/candidates/java")] {
            for version in list(folder) { add(.languages, "\(name) \(version.hasPrefix("v") ? String(version.dropFirst()) : version)", folder + "/" + version) }
        }
        return items
    }
}
