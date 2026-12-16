import AppKit
import CleanerCore
import Observation
import SwiftUI

/// One app on the Memory page.
struct MemoryApp: Identifiable {
    let group: MemoryGroup
    /// Nil for things Cleaner never offers to quit.
    let running: NSRunningApplication?
    /// Programs inside it that would stop too, such as a server in a terminal.
    let hosts: Bool
    var started: Double = 0
    /// One particular run of the app, so a pick never carries over to the next time it is opened.
    var id: String { "\(group.id)#\(running?.processIdentifier ?? 0)#\(started)" }
}

/// Follows memory while its page is on screen. It only ever asks apps to quit, the way their own Quit command does.
@Observable final class MemoryModel {
    enum Closing: Equatable { case asked, closed, stillOpen, changed }
    struct Result { let before: MemorySample, after: MemorySample; let closed: Int }

    private(set) var now: MemorySample?
    /// Share of memory in use, newest last, about a minute's worth.
    private(set) var history: [Double] = []
    /// Bytes written to swap each second, between the last two readings.
    private(set) var swapRate: Double = 0
    private(set) var apps: [MemoryApp] = []
    private(set) var others: [MemoryGroup] = []
    private(set) var hidden = 0
    var picked: Set<String> = []
    private(set) var quitList: [MemoryApp] = []
    private(set) var closing: [String: Closing] = [:]
    private(set) var working = false
    private(set) var result: Result?

    @ObservationIgnored private var loop: Task<Void, Never>?
    static let points = 40

    /// Whoever calls this decides whether the page can be seen. Nothing is read while it cannot.
    func watch(_ on: Bool) {
        if !on { loop?.cancel(); loop = nil; return }
        guard loop == nil else { return }
        loop = Task {
            while !Task.isCancelled {
                if NSApp.occlusionState.contains(.visible) { await read() }
                try? await Task.sleep(for: .seconds(Settings.shared.memorySeconds))
            }
        }
    }

    private func read() async {
        let (sample, use) = await AppModel.background { (MemorySample.now(), MemoryUse.read()) }
        guard let sample, !Task.isCancelled else { return }
        if let now, sample.date > now.date { swapRate = Double(max(0, sample.swappedOut - now.swappedOut)) / sample.date.timeIntervalSince(now.date) }
        history = (history + [1 - Double(Self.free(sample)) / Double(max(1, sample.total))]).suffix(Self.points)
        let running = Dictionary(grouping: NSWorkspace.shared.runningApplications.filter { $0.bundleURL != nil && !$0.isTerminated }) { $0.bundleURL!.path }
        var list: [MemoryApp] = [], rest: [MemoryGroup] = []
        for group in use.groups {
            // An app that is open twice is not offered: its sizes are added up, and there is no telling which one was meant.
            if group.isApp, let same = running[group.id], same.count == 1, Self.mayQuit(same[0], group.id), let started = MemoryUse.started(same[0].processIdentifier) {
                list.append(MemoryApp(group: group, running: same[0], hosts: group.parts.contains { Self.commands.contains($0.name) }, started: started))
            } else { rest.append(group) }
        }
        withAnimation(Motion.number) { now = sample; apps = list; others = rest; hidden = use.hidden }
        picked.formIntersection(Set(list.map(\.id)))
    }

    /// Memory macOS can hand out right away: unused, plus cached files it can drop.
    static func free(_ sample: MemorySample) -> Int64 { sample.free + sample.cached }

    private static let commands: Set<String> = ["zsh", "bash", "fish", "node", "bun", "deno", "python3", "python", "php", "ruby", "java", "mysqld", "postgres", "redis-server", "com.apple.Virtualization.VirtualMachine", "qemu-system-aarch64", "claude", "codex"]

    private static func mayQuit(_ app: NSRunningApplication, _ path: String) -> Bool {
        guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier, !id.hasPrefix("com.mehedee.cleaner"), app.processIdentifier != getpid() else { return false }
        guard id != "com.apple.finder", id != "com.apple.dock", id != "com.apple.loginwindow", id != "com.apple.systemuiserver", !path.hasPrefix("/System/Library/") else { return false }
        return app.activationPolicy == .regular || app.activationPolicy == .accessory && !id.hasPrefix("com.apple.")
    }

    // MARK: Quitting

    var chosen: [MemoryApp] { apps.filter { picked.contains($0.id) } }

    /// Fixes the list the confirmation shows, so later readings cannot add to it.
    func prepare() -> Bool { quitList = chosen; return !quitList.isEmpty && !working }

    /// Only a program that is still the very one shown is asked: same process, same start, same app.
    private static func current(_ app: MemoryApp) -> NSRunningApplication? {
        guard let shown = app.running, !shown.isTerminated, let now = NSRunningApplication(processIdentifier: shown.processIdentifier),
              now.bundleIdentifier == shown.bundleIdentifier, MemoryUse.started(now.processIdentifier) == app.started, now.bundleURL == shown.bundleURL, mayQuit(now, app.group.id) else { return nil }
        return now
    }

    func quit(log: @escaping (Activity) -> Void) {
        guard !working, !quitList.isEmpty, let before = MemorySample.now() else { return }
        let list = quitList
        working = true; result = nil; closing = [:]
        Task {
            for app in list {
                guard let target = Self.current(app) else { closing[app.id] = app.running?.isTerminated == true ? .closed : .changed; continue }
                closing[app.id] = target.terminate() ? .asked : .stillOpen
            }
            for _ in 0..<80 {
                try? await Task.sleep(for: .milliseconds(250))
                for app in list where closing[app.id] == .asked && app.running?.isTerminated == true { withAnimation(Motion.move) { closing[app.id] = .closed } }
                if !closing.values.contains(.asked) { break }
            }
            withAnimation(Motion.move) { for app in list where closing[app.id] == .asked { closing[app.id] = .stillOpen } }
            let closed = list.filter { closing[$0.id] == .closed }
            // Helpers take a moment to follow, and macOS a moment to count.
            try? await Task.sleep(for: .seconds(2))
            if let after = MemorySample.now(), !closed.isEmpty { withAnimation(Motion.move) { result = Result(before: before, after: after, closed: closed.count) } }
            picked.subtract(closed.map(\.id))
            working = false
            if !closed.isEmpty { log(Activity(kind: .quit, title: closed.map(\.group.name).formatted(.list(type: .and)), bytes: 0, skipped: list.filter { closing[$0.id] == .stillOpen }.map { "\($0.group.name): still open" })) }
            if loop != nil { await read() }
        }
    }
    func clearResult() { withAnimation(Motion.move) { result = nil; closing = [:] } }
}
