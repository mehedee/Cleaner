import AppKit
import Observation
import SwiftUI

extension Color {
    init(_ hex: UInt32, _ alpha: Double = 1) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: alpha) }
}

/// One finish for the whole app: surfaces, the main button and six muted data colours.
final class Look: Equatable {
    enum ID: String, CaseIterable, Identifiable { case obsidian, graphite, midnight, porcelain; var id: String { rawValue } }
    let id: ID, name: String, detail: String, dark: Bool
    /// The window, top to bottom, and the light falling on it.
    let base: [Color], light: Color, sheen: Double
    let sidebar: Color, sheet: Color
    let card: LinearGradient, cardRaised: LinearGradient, rim: LinearGradient
    /// The main button, top to bottom, with its text.
    let accent: [Color], onAccent: Color, accentFill: LinearGradient, headline: Color
    let emerald: Color, sapphire: Color, violet: Color, champagne: Color, clay: Color, steel: Color

    /// Built once each and shared, because every view asks for it.
    private init(id: ID, name: String, detail: String, dark: Bool, base: [Color], light: Color, sheen: Double, sidebar: Color, sheet: Color, card: [Color], cardRaised: [Color], rim: [Color],
                 accent: [Color], onAccent: Color, emerald: Color, sapphire: Color, violet: Color, champagne: Color, clay: Color, steel: Color) {
        func vertical(_ colors: [Color]) -> LinearGradient { LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom) }
        self.id = id; self.name = name; self.detail = detail; self.dark = dark; self.base = base; self.light = light; self.sheen = sheen; self.sidebar = sidebar; self.sheet = sheet
        self.card = vertical(card); self.cardRaised = vertical(cardRaised); self.rim = vertical(rim); self.accent = accent; self.onAccent = onAccent
        self.emerald = emerald; self.sapphire = sapphire; self.violet = violet; self.champagne = champagne; self.clay = clay; self.steel = steel
        accentFill = vertical(accent); headline = dark ? accent[0] : Color(0x17181B)
    }
    static func == (a: Look, b: Look) -> Bool { a.id == b.id }
    static func of(_ id: ID) -> Look { switch id { case .obsidian: obsidian; case .graphite: graphite; case .midnight: midnight; case .porcelain: porcelain } }

    static let obsidian = Look(id: .obsidian, name: "Obsidian", detail: "Black, high gloss", dark: true,
        base: [Color(0x17181B), Color(0x0A0B0C), Color(0x040405)], light: Color(0xC9D4E6, 0.12), sheen: 0.055,
        sidebar: Color(0x000000, 0.34), sheet: Color(0x131417, 0.86),
        card: [Color(0xFFFFFF, 0.075), Color(0xFFFFFF, 0.028)], cardRaised: [Color(0xFFFFFF, 0.135), Color(0xFFFFFF, 0.06)], rim: [Color(0xFFFFFF, 0.22), Color(0xFFFFFF, 0.05)],
        accent: [Color(0xFFFFFF), Color(0xC3C8D0)], onAccent: Color(0x0B0C0E),
        emerald: Color(0x4FC3A1), sapphire: Color(0x5B8DEF), violet: Color(0x8E86E8), champagne: Color(0xD9B77E), clay: Color(0xD27C74), steel: Color(0x8A94A3))
    static let graphite = Look(id: .graphite, name: "Graphite", detail: "Satin, champagne", dark: true,
        base: [Color(0x3B3C3F), Color(0x2B2C2E), Color(0x212224)], light: Color(0xE9CF9F, 0.07), sheen: 0,
        sidebar: Color(0x000000, 0.18), sheet: Color(0x2A2B2D, 0.9),
        card: [Color(0xFFFFFF, 0.07), Color(0xFFFFFF, 0.045)], cardRaised: [Color(0xFFFFFF, 0.125), Color(0xFFFFFF, 0.09)], rim: [Color(0xFFFFFF, 0.14), Color(0xFFFFFF, 0.06)],
        accent: [Color(0xEBD2A2), Color(0xC9A567)], onAccent: Color(0x1F1A10),
        emerald: Color(0x86BDA2), sapphire: Color(0x85A4D6), violet: Color(0xA39BD0), champagne: Color(0xDDBB80), clay: Color(0xCF9080), steel: Color(0x999CA2))
    static let midnight = Look(id: .midnight, name: "Midnight", detail: "Deep navy, ice", dark: true,
        base: [Color(0x15244A), Color(0x0B142D), Color(0x060B1B)], light: Color(0x8FB4F5, 0.16), sheen: 0.04,
        sidebar: Color(0x02050F, 0.34), sheet: Color(0x0E1833, 0.88),
        card: [Color(0xB9D0FA, 0.09), Color(0xB9D0FA, 0.04)], cardRaised: [Color(0xB9D0FA, 0.16), Color(0xB9D0FA, 0.085)], rim: [Color(0xCFE0FF, 0.24), Color(0xCFE0FF, 0.07)],
        accent: [Color(0xE3EDFF), Color(0x9DBFF8)], onAccent: Color(0x08122B),
        emerald: Color(0x5CC7B2), sapphire: Color(0x6E9DF5), violet: Color(0x9A90EE), champagne: Color(0xDCC08C), clay: Color(0xD8857F), steel: Color(0x8796B4))
    static let porcelain = Look(id: .porcelain, name: "Porcelain", detail: "Warm white, black", dark: false,
        base: [Color(0xFBFAF8), Color(0xF1EFEC), Color(0xE6E4E0)], light: Color(0xFFFFFF, 0.8), sheen: 0,
        sidebar: Color(0xFFFFFF, 0.45), sheet: Color(0xFBFAF8, 0.9),
        card: [Color(0xFFFFFF, 0.95), Color(0xFFFFFF, 0.72)], cardRaised: [Color(0xFFFFFF), Color(0xFFFFFF)], rim: [Color(0x000000, 0.07), Color(0x000000, 0.12)],
        accent: [Color(0x3C3F45), Color(0x131416)], onAccent: Color(0xFFFFFF),
        emerald: Color(0x1C8265), sapphire: Color(0x2F62C9), violet: Color(0x6058C2), champagne: Color(0xA67C26), clay: Color(0xB5534A), steel: Color(0x66707E))
}

/// What the user can change. Saved as soon as it changes.
@Observable final class Settings {
    static let shared = Settings()
    enum Theme: String, CaseIterable, Identifiable { case automatic, obsidian, graphite, midnight, porcelain; var id: String { rawValue } }
    enum AppIcon: String, CaseIterable, Identifiable { case obsidian, graphite, porcelain, midnight, ember; var id: String { rawValue }; var name: String { rawValue.capitalized }; var asset: String { "Icon" + name } }
    enum IconStyle: String, CaseIterable, Identifiable { case gloss, colour, line; var id: String { rawValue } }

    @ObservationIgnored private let store = UserDefaults.standard

    var theme: Theme { didSet { store.set(theme.rawValue, forKey: "theme"); applyAppearance() } }
    var appIcon: AppIcon { didSet { store.set(appIcon.rawValue, forKey: "appIcon"); applyIcon() } }
    var iconStyle: IconStyle { didSet { store.set(iconStyle.rawValue, forKey: "iconStyle") } }
    var scanOnOpen: Bool { didSet { store.set(scanOnOpen, forKey: "scanOnOpen") } }
    /// How long a project must be untouched before its node_modules is offered.
    var unusedDays: Int { didSet { store.set(unusedDays, forKey: "unusedDays") } }
    var largeMinimum: Int { didSet { store.set(largeMinimum, forKey: "largeMinimum") } }
    var memorySeconds: Int { didSet { store.set(memorySeconds, forKey: "memorySeconds") } }
    private var systemDark = true
    @ObservationIgnored private var watch: NSKeyValueObservation?

    var look: Look {
        switch theme {
        case .automatic: systemDark ? .obsidian : .porcelain
        case .obsidian: .obsidian; case .graphite: .graphite; case .midnight: .midnight; case .porcelain: .porcelain
        }
    }

    private init() {
        func saved<T: RawRepresentable>(_ key: String, _ other: T) -> T where T.RawValue == String { UserDefaults.standard.string(forKey: key).flatMap(T.init) ?? other }
        func number(_ key: String, _ allowed: [Int], _ other: Int) -> Int { let value = UserDefaults.standard.integer(forKey: key); return allowed.contains(value) ? value : other }
        theme = saved("theme", .obsidian); appIcon = saved("appIcon", .obsidian); iconStyle = saved("iconStyle", .gloss)
        scanOnOpen = UserDefaults.standard.object(forKey: "scanOnOpen") as? Bool ?? true
        unusedDays = number("unusedDays", Self.days, 90); largeMinimum = number("largeMinimum", Self.sizes, 100_000_000); memorySeconds = number("memorySeconds", Self.seconds, 2)
    }
    static let days = [30, 60, 90, 180], sizes = [100_000_000, 500_000_000, 1_000_000_000], seconds = [2, 5, 10]

    /// Called once the app object exists.
    func begin() {
        applyAppearance(); applyIcon()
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
    /// Changes the Dock icon while Cleaner is open. The file in Applications is never touched, because that would break its signature.
    private func applyIcon() { NSApp?.applicationIconImage = NSImage(named: appIcon.asset) }
}

extension Look { static var now: Look { Settings.shared.look } }
