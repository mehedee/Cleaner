import AppKit
import CleanerCore
import SwiftUI

/// What the map knows about the block that is selected or under the pointer.
struct MapDetail {
    let path: [String], name: String, bytes: Int64, share: Double, parent: String
    let file: String?
    let opens: Bool
    /// What Clean would offer here.
    let clean: [CleanItem]
    let trash: Result<FileIdentity, Error>
    /// Set when this block is something Cleaner recognises but must not clean now.
    let note: String?
}

extension AppModel {
    /// Stands for the blocks too small to draw. Not a valid file name, so it can never be mistaken for one.
    static let small = "/small"
    static let shownTiles = 36

    static func label(_ name: String) -> String { name == small ? "Smaller items" : name }

    // MARK: Places

    /// Where a file sits in the map.
    func mapComponents(_ path: String) -> [String]? {
        func parts(_ root: String) -> [String] { path.dropFirst(root.count).split(separator: "/").map(String.init) }
        if path == home || path.hasPrefix(home + "/") { return ["Home"] + parts(home) }
        if path == "/Applications" || path.hasPrefix("/Applications/") { return ["Applications"] + parts("/Applications") }
        for root in ["/Library", "/opt", "/private", "/usr/local", "/Users/Shared"] where path == root || path.hasPrefix(root + "/") { return ["System and other", root] + parts(root) }
        return nil
    }

    /// The real location of a block, or nil for blocks that only stand for a sum.
    func mapFile(_ path: [String]) -> String? {
        guard let first = path.first, path.last != Self.small else { return nil }
        let rest = path.dropFirst().filter { $0 != Self.small }
        switch first {
        case "Home": return ([home] + rest).joined(separator: "/")
        case "Applications": return (["/Applications"] + rest).joined(separator: "/")
        default: guard let root = rest.first, root.hasPrefix("/") else { return nil }; return rest.joined(separator: "/")
        }
    }

    func mapNode(_ path: [String]) -> DiskNode? {
        var node = tree
        for (i, name) in path.enumerated() {
            node = name == Self.small ? smallItems[Array(path.prefix(i))] : node?.child(name)
        }
        return node
    }

    func keepMapPlace() {
        func nearest(_ path: [String]) -> [String] { var path = path; while !path.isEmpty, mapNode(path) == nil { path.removeLast() }; return path }
        let place = nearest(mapPath)
        if place != mapPath { mapPath = place }
        if let picked = mapSelection, mapNode(picked) == nil { mapSelection = nil }
        mapBack = mapBack.filter { mapNode($0) != nil }
        mapForward = mapForward.filter { mapNode($0) != nil }
    }

    // MARK: Moving around

    func mapGo(_ path: [String], select: [String]? = nil) {
        guard path != mapPath else { mapSelection = select; return }
        if path.last == Self.small, smallItems[path.dropLast()] == nil { loadSmall(path); return }
        guard let node = mapNode(path), path.isEmpty || !node.children.isEmpty else { return }
        mapBack.append(mapPath); mapForward = []
        if mapBack.count > 100 { mapBack.removeFirst() }
        mapPath = path; mapSelection = select
    }
    func mapStep(back: Bool) {
        guard let next = back ? mapBack.popLast() : mapForward.popLast() else { return }
        if back { mapForward.append(mapPath) } else { mapBack.append(mapPath) }
        mapSelection = nil; mapPath = next
    }
    func mapUp() { if !mapPath.isEmpty { mapGo(Array(mapPath.dropLast()), select: mapPath) } }

    /// The scan keeps no detail for small things, so they are listed when asked for.
    private func loadSmall(_ path: [String]) {
        let folder = Array(path.dropLast())
        guard !mapLoading, let file = mapFile(folder), let node = mapNode(folder) else { return }
        mapLoading = true
        let known = Set(node.children.prefix(Self.shownTiles).map(\.name)), skip = Catalog(home: home, fullAccess: fullAccess).protectedFolders, version = treeVersion
        Task {
            let found = await Self.background { DiskScanner.rest(of: file, without: known, skip: skip) }
            mapLoading = false
            guard version == treeVersion, !found.isEmpty else { return }
            smallItems[folder] = DiskNode(name: Self.small, bytes: found.reduce(0) { $0 + $1.bytes }, children: found)
            if mapPath == folder { mapGo(path) }
        }
    }

    /// A flat copy of the map's names, so a search never touches the live tree.
    nonisolated struct Index: Sendable {
        nonisolated struct Entry: Sendable { let name: String; let bytes: Int64; let parent: Int }
        let version: Int, entries: [Entry]
        func path(_ i: Int) -> [String] { var path: [String] = [], i = i; while i >= 0 { path.append(entries[i].name); i = entries[i].parent }; return path.reversed() }
    }

    func mapSearch(_ text: String) async -> [(path: [String], bytes: Int64)] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count > 1, let tree else { return [] }
        if searchIndex?.version != treeVersion {
            var entries: [Index.Entry] = [], queue = tree.children.map { ($0, -1) }, next = 0
            while next < queue.count {
                let (node, parent) = queue[next]
                entries.append(.init(name: node.name, bytes: node.bytes, parent: parent))
                for child in node.children { queue.append((child, next)) }
                next += 1
            }
            searchIndex = Index(version: treeVersion, entries: entries)
        }
        let index = searchIndex!
        return await Self.background {
            index.entries.indices.filter { index.entries[$0].name.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
                .sorted { index.entries[$0].bytes > index.entries[$1].bytes }.prefix(40).map { (path: index.path($0), bytes: index.entries[$0].bytes) }
        }
    }

    // MARK: Cleaning from the map

    /// Bytes Cleaner can free one and two levels below `path`, keyed by the names leading there. Safe ones and ones to review are kept apart.
    func mapCleanable(_ path: [String]) -> (safe: [[String]: Int64], review: [[String]: Int64]) {
        let place = path.filter { $0 != Self.small }
        var safe: [[String]: Int64] = [:], review: [[String]: Int64] = [:]
        for item in items where item.isCleanable && !isBusy(item) {
            guard let parts = mapComponents(item.path), parts.count > place.count, parts.starts(with: place) else { continue }
            for depth in 1...2 where parts.count >= place.count + depth {
                let key = Array(parts[place.count..<place.count + depth])
                if item.category.safety == .safe { safe[key, default: 0] += item.bytes } else { review[key, default: 0] += item.bytes }
            }
        }
        return (safe, review)
    }

    /// `checked` also asks the disk whether the block may be moved, so leave it off while the pointer is only passing by.
    func mapDetail(_ path: [String], checked: Bool = true) -> MapDetail? {
        guard !path.isEmpty else { return nil }
        let up = Array(path.dropLast()), parent = mapNode(up)
        let bytes: Int64, opens: Bool
        if path.last == Self.small, smallItems[up] == nil {
            guard let parent else { return nil }
            bytes = parent.bytes - parent.children.prefix(Self.shownTiles).reduce(0) { $0 + $1.bytes }
            opens = mapFile(up) != nil
        } else { guard let node = mapNode(path) else { return nil }; bytes = node.bytes; opens = !node.children.isEmpty }
        let file = mapFile(path)
        var clean: [CleanItem] = [], note: String?
        if let file {
            let inside = items.filter { $0.path.hasPrefix(file + "/") && $0.isCleanable }
            if let exact = items.first(where: { $0.path == file }) {
                if exact.category.safety == .locked { note = exact.category.explanation }
                else if !exact.isCleanable { note = "\(exact.name). Move it to the Trash from Reclaim." }
                else if isBusy(exact) { note = "Open now. Quit the app to clean this." } else { clean = [exact] }
            } else {
                let free = inside.filter { !isBusy($0) }, safe = free.filter { $0.category.safety == .safe }
                clean = safe.isEmpty ? free : safe
                if clean.isEmpty, !inside.isEmpty { note = "Apps using these files are open now." }
            }
        }
        let trash = Result { () throws -> FileIdentity in
            guard checked, let file, clean.first?.path != file else { throw RemovalError.notAllowed }
            return try Remover(home: home).checkOwn(file)
        }
        if note == nil, case .failure(RemovalError.cloud) = trash { note = RemovalError.cloud.errorDescription }
        return MapDetail(path: path, name: Self.label(path.last!), bytes: bytes, share: Double(bytes) / Double(max(1, parent?.bytes ?? bytes)),
                         parent: up.last.map(Self.label) ?? "this Mac", file: file, opens: opens, clean: clean, trash: trash, note: note)
    }

    func mapTrash(_ detail: MapDetail) {
        guard let file = detail.file, case .success(let identity) = detail.trash, beginChange() else { return }
        let remover = Remover(home: home), bytes = detail.bytes
        Task {
            defer { endChange() }
            switch await Self.background({ Result { try remover.trashOwn(file, expecting: identity, bytes: bytes) } }) {
            case .success(let moved): mapSelection = nil; record([moved], title: moved.name); notify("\(moved.name) moved. Empty the Trash to free space.", undo: true)
            case .failure(let error): notify("\(detail.name) was not moved. \(error.localizedDescription).", undo: false)
            }
        }
    }
}
