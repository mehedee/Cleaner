import AppKit
import Observation
import SwiftUI

extension Color {
    init(_ hex: UInt32, _ alpha: Double = 1) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: alpha) }
}

/// One theme for the whole app: tinted glass that lets a little of the desktop through. Green only ever means safe, and orange review. Everything else has its own colour.
final class Look: Equatable {
    /// Tells kinds of things apart. Never the only sign: a name or symbol always stands beside it.
    struct Hues {
        let blue: Color, violet: Color, cyan: Color, pink: Color, yellow: Color, slate: Color
        static let dark = Hues(blue: Color(0x6CA8FF), violet: Color(0xB18CFF), cyan: Color(0x4FD0E8), pink: Color(0xFF7EB6), yellow: Color(0xF2D14B), slate: Color(0x9AA3B5))
        static let light = Hues(blue: Color(0x1F6FEB), violet: Color(0x7A4FE0), cyan: Color(0x0B7F9A), pink: Color(0xC9307C), yellow: Color(0x8A6D00), slate: Color(0x667085))
    }
    var hues: Hues { dark ? .dark : .light }

    enum ID: String, CaseIterable, Identifiable { case onyx, graphite, cobalt, frost, bloom; var id: String { rawValue } }
    let id: ID, name: String, detail: String, dark: Bool
    /// The window's tint, top to bottom, a denser layer behind the page so small text stays readable, and what replaces both without transparency.
    let glass: [Color], page: Color, solid: Color
    let sidebar: Color, sheet: Color
    let ink: Color, dim: Color, card: Color, raised: Color, line: Color
    /// The main button, top to bottom, with its text.
    let accent: [Color], onAccent: Color, focus: Color
    /// Text colours, then the fills of bars and blocks.
    let safe: Color, review: Color, safeFill: Color, reviewFill: Color
    let alert: Color
    /// Neutral shades for the Disk Map and whatever has no kind of its own, strongest first.
    let tiles: [Color]
    var accentFill: LinearGradient { LinearGradient(colors: accent, startPoint: .top, endPoint: .bottom) }

    private init(id: ID, name: String, detail: String, dark: Bool, glass: [Color], page: Color, solid: Color, sidebar: Color, sheet: Color, ink: Color, dim: Color, card: Color, raised: Color, line: Color,
                 accent: [Color], onAccent: Color, focus: Color, safe: Color, review: Color, safeFill: Color, reviewFill: Color, alert: Color, tiles: [Color]) {
        self.id = id; self.name = name; self.detail = detail; self.dark = dark; self.glass = glass; self.page = page; self.solid = solid; self.sidebar = sidebar; self.sheet = sheet
        self.ink = ink; self.dim = dim; self.card = card; self.raised = raised; self.line = line; self.accent = accent; self.onAccent = onAccent; self.focus = focus
        self.safe = safe; self.review = review; self.safeFill = safeFill; self.reviewFill = reviewFill; self.alert = alert; self.tiles = tiles
    }
    static func == (a: Look, b: Look) -> Bool { a.id == b.id }
    static func of(_ id: ID) -> Look { switch id { case .onyx: onyx; case .graphite: graphite; case .cobalt: cobalt; case .frost: frost; case .bloom: bloom } }

    static let onyx = Look(id: .onyx, name: "Onyx", detail: "Black glass", dark: true,
        glass: [Color(0x141417, 0.7), Color(0x08080A, 0.74)], page: Color(0x0C0C0E, 0.66), solid: Color(0x131316), sidebar: Color(0x000000, 0.24), sheet: Color(0x1C1C1F, 0.95),
        ink: Color(0xFFFFFF), dim: Color(0xC3C4CA), card: Color(0xFFFFFF, 0.075), raised: Color(0xFFFFFF, 0.15), line: Color(0xFFFFFF, 0.15), accent: [Color(0xFFFFFF), Color(0xE4E5EA)], onAccent: Color(0x0B0B0D), focus: Color(0x6CB0FF),
        safe: Color(0x4CD964), review: Color(0xFF9F45), safeFill: Color(0x4CD964), reviewFill: Color(0xFF9F45), alert: Color(0xFF8A80), tiles: [Color(0x8A8B93), Color(0x696A72), Color(0x53545C), Color(0x404148)])
    static let graphite = Look(id: .graphite, name: "Graphite", detail: "Grey glass, champagne", dark: true,
        glass: [Color(0x3E3F43, 0.72), Color(0x26272A, 0.78)], page: Color(0x2B2C2F, 0.7), solid: Color(0x2D2E31), sidebar: Color(0x000000, 0.26), sheet: Color(0x2D2E31),
        ink: Color(0xF7F5F1), dim: Color(0xC9C7C2), card: Color(0xFFFFFF, 0.06), raised: Color(0xFFFFFF, 0.12), line: Color(0xFFFFFF, 0.11), accent: [Color(0xEBD2A2), Color(0xC9A567)], onAccent: Color(0x1F1A10), focus: Color(0x7FA6F2),
        safe: Color(0x6FD98F), review: Color(0xF5B487), safeFill: Color(0x6FD98F), reviewFill: Color(0xF5B487), alert: Color(0xFF9A90), tiles: [Color(0x8D8F94), Color(0x74767B), Color(0x5F6166), Color(0x4C4E52)])
    static let cobalt = Look(id: .cobalt, name: "Cobalt", detail: "Deep blue glass", dark: true,
        glass: [Color(0x11318C, 0.76), Color(0x071652, 0.8)], page: Color(0x091E68, 0.72), solid: Color(0x0F2A80), sidebar: Color(0x000428, 0.3), sheet: Color(0x0E2670, 0.96),
        ink: Color(0xFFFFFF), dim: Color(0xC8D6FB), card: Color(0xFFFFFF, 0.09), raised: Color(0xFFFFFF, 0.18), line: Color(0xFFFFFF, 0.18), accent: [Color(0xFFFFFF), Color(0xDBE7FF)], onAccent: Color(0x0B2A80), focus: Color(0xA9CCFF),
        safe: Color(0x5BE37A), review: Color(0xFFAD5C), safeFill: Color(0x5BE37A), reviewFill: Color(0xFFAD5C), alert: Color(0xFFA39A), tiles: [Color(0x7F9DF0), Color(0x4A6CD0), Color(0x3A59B8), Color(0x2D489C)])
    static let frost = Look(id: .frost, name: "Frost", detail: "Clear white glass", dark: false,
        glass: [Color(0xFFFFFF, 0.6), Color(0xF6F7FA, 0.64)], page: Color(0xFAFAFC, 0.72), solid: Color(0xF6F7FA), sidebar: Color(0xFFFFFF, 0.36), sheet: Color(0xFFFFFF, 0.95),
        ink: Color(0x111114), dim: Color(0x494B52), card: Color(0xFFFFFF, 0.66), raised: Color(0x000000, 0.075), line: Color(0x000000, 0.09), accent: [Color(0x1A6DF0), Color(0x0A55CC)], onAccent: Color(0xFFFFFF), focus: Color(0x0A63E0),
        safe: Color(0x066527), review: Color(0x964100), safeFill: Color(0x2CC05C), reviewFill: Color(0xFF8C1A), alert: Color(0xA8201A), tiles: [Color(0x8E9097), Color(0xA6A8AE), Color(0xBCBEC3), Color(0xD0D1D5)])
    static let bloom = Look(id: .bloom, name: "Bloom", detail: "Rose glass", dark: false,
        glass: [Color(0xFFCDDB, 0.7), Color(0xFFBED0, 0.74)], page: Color(0xFFE2EA, 0.8), solid: Color(0xFFE9EE), sidebar: Color(0xFFFFFF, 0.36), sheet: Color(0xFFF7F9, 0.96),
        ink: Color(0x2A0D17), dim: Color(0x62394A), card: Color(0xFFFFFF, 0.62), raised: Color(0x961446, 0.1), line: Color(0x78143C, 0.13), accent: [Color(0xDD1F5F), Color(0xB50E45)], onAccent: Color(0xFFFFFF), focus: Color(0xC2185B),
        safe: Color(0x066527), review: Color(0x8F3B00), safeFill: Color(0x2CC05C), reviewFill: Color(0xFF8C1A), alert: Color(0x9C1616), tiles: [Color(0xC98A9C), Color(0xD9A5B3), Color(0xE5BCC7), Color(0xEED1D9)])
}

/// What the user can change. Saved as soon as it changes.
@Observable final class Settings {
    static let shared = Settings()
    enum Theme: String, CaseIterable, Identifiable {
        case automatic, onyx, graphite, cobalt, frost, bloom
        var id: String { rawValue }
        /// Reads a saved choice, including the names used before version 2.
        init(saved: String?) { self = saved.flatMap { Theme(rawValue: ["obsidian": "onyx", "midnight": "cobalt", "porcelain": "frost"][$0] ?? $0) } ?? .onyx }
    }

    @ObservationIgnored private let store = UserDefaults.standard

    var theme: Theme { didSet { store.set(theme.rawValue, forKey: "theme"); applyAppearance() } }
    /// Whether scans are remembered, to show what changed.
    var keepHistory: Bool { didSet { store.set(keepHistory, forKey: "keepHistory") } }
    var updateOnOpen: Bool { didSet { store.set(updateOnOpen, forKey: "updateOnOpen") } }
    var scanOnOpen: Bool { didSet { store.set(scanOnOpen, forKey: "scanOnOpen") } }
    /// How long a project must be untouched before its node_modules is offered.
    var unusedDays: Int { didSet { store.set(unusedDays, forKey: "unusedDays") } }
    var largeMinimum: Int { didSet { store.set(largeMinimum, forKey: "largeMinimum") } }
    var memorySeconds: Int { didSet { store.set(memorySeconds, forKey: "memorySeconds") } }
    private var systemDark = true
    @ObservationIgnored private var watch: NSKeyValueObservation?

    var look: Look {
        switch theme {
        case .automatic: systemDark ? .onyx : .frost
        case .onyx: .onyx; case .graphite: .graphite; case .cobalt: .cobalt; case .frost: .frost; case .bloom: .bloom
        }
    }

    private init() {
        func number(_ key: String, _ allowed: [Int], _ other: Int) -> Int { let value = UserDefaults.standard.integer(forKey: key); return allowed.contains(value) ? value : other }
        theme = Theme(saved: UserDefaults.standard.string(forKey: "theme"))
        keepHistory = UserDefaults.standard.object(forKey: "keepHistory") as? Bool ?? true
        updateOnOpen = UserDefaults.standard.object(forKey: "updateOnOpen") as? Bool ?? true
        scanOnOpen = UserDefaults.standard.object(forKey: "scanOnOpen") as? Bool ?? true
        unusedDays = number("unusedDays", Self.days, 90); largeMinimum = number("largeMinimum", Self.sizes, 100_000_000); memorySeconds = number("memorySeconds", Self.seconds, 2)
    }
    static let days = [30, 60, 90, 180], sizes = [100_000_000, 500_000_000, 1_000_000_000], seconds = [2, 5, 10]

    /// Called once the app object exists.
    func begin() {
        applyAppearance()
        watch = NSApp.observe(\.effectiveAppearance, options: [.initial]) { _, _ in MainActor.assumeIsolated { Settings.shared.readSystem() } }
    }
    private func readSystem() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if theme == .automatic, dark != systemDark { systemDark = dark }
    }
    private func applyAppearance() {
        guard let app = NSApp else { return }
        app.appearance = theme == .automatic ? nil : NSAppearance(named: look.dark ? .darkAqua : .aqua)
        readSystem()
    }
}

extension Look { static var now: Look { Settings.shared.look } }
