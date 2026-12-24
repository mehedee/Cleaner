import CleanerCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Bindable private var settings = Settings.shared
    @Bindable private var updater = Updater.shared
    @State private var scans = 0

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Settings") { Text("Cleaner \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.system(size: 12)).foregroundStyle(Look.now.dim) }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    section("Appearance", "Every theme lets a little of your desktop through. Turn on Reduce transparency in System Settings to make them solid.") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 14) { ForEach(Settings.Theme.allCases) { swatch($0) } }.padding(.vertical, 16)
                    }
                    section("Scanning") {
                        line("Scan when Cleaner opens") { Toggle("Scan when Cleaner opens", isOn: $settings.scanOnOpen).labelsHidden().toggleStyle(.switch).tint(Look.now.focus) }
                        Rule()
                        line("Remember scans to show what changed") { Toggle("Remember scans to show what changed", isOn: $settings.keepHistory).labelsHidden().toggleStyle(.switch).tint(Look.now.focus) }
                        Rule()
                        line("Offer node_modules when a project is untouched for") { menu($settings.unusedDays, Settings.days) { "\($0) days" } }
                        Rule()
                        line("Show large files") { menu($settings.largeMinimum, Settings.sizes, FilesView.title) }
                        Rule()
                        line("Update the Memory page every") { menu($settings.memorySeconds, Settings.seconds) { "\($0) seconds" } }
                    }
                    section("Updates", "Checks contact GitHub. Cleaner always asks before it installs an update.") {
                        line("Check for updates when Cleaner opens") { Toggle("Check for updates when Cleaner opens", isOn: $settings.updateOnOpen).labelsHidden().toggleStyle(.switch).tint(Look.now.focus) }
                        Rule()
                        line("Check once a day while Cleaner is open") { Toggle("Check once a day while Cleaner is open", isOn: $updater.daily).labelsHidden().toggleStyle(.switch).tint(Look.now.focus).disabled(!updater.ready) }
                        Rule()
                        line(updater.status) { Button("Check now") { updater.check() }.buttonStyle(PillButton()).disabled(!updater.ready) }
                    }
                    section("Scan history", "Folder names and sizes only, kept on this Mac for 90 days.") {
                        line(scans == 0 ? "No scans saved" : "\(scans) \(scans == 1 ? "scan" : "scans") saved, one for each day") { Button("Clear history") { model.clearHistory(); countScans() }.buttonStyle(PillButton()).disabled(scans == 0) }
                    }
                    section("Access") {
                        line(model.fullAccess ? "Full Disk Access is on" : "Documents, Downloads, the Trash and app data are left out") {
                            if model.fullAccess { Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).accessibilityHidden(true) }
                            else { Button("Scan more folders") { model.present(.access) }.buttonStyle(PillButton()) }
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 28)
            }
        }
        .onAppear(perform: countScans).onChange(of: model.tab) { countScans() }
        .onChange(of: settings.unusedDays) { model.refreshModules() }
    }

    private func countScans() { scans = ScanHistory(home: model.home).load().count }

    private func section<Content: View>(_ title: String, _ note: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Look.now.dim).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }.padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading).card(16)
            if let note { Text(note).font(.system(size: 12)).foregroundStyle(Look.now.dim).padding(.leading, 4) }
        }
    }
    private func line<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View { HStack { Text(title); Spacer(); control() }.frame(height: 48) }
    private func menu(_ value: Binding<Int>, _ options: [Int], _ name: @escaping (Int) -> String) -> some View {
        Menu { Picker("", selection: value) { ForEach(options, id: \.self) { Text(name($0)).tag($0) } }.pickerStyle(.inline).labelsHidden() } label: { Text(name(value.wrappedValue)) }.menuStyle(.borderlessButton).fixedSize()
    }

    private func ring<S: InsettableShape>(_ shape: S, _ on: Bool) -> some View { shape.strokeBorder(on ? AnyShapeStyle(Look.now.accentFill) : AnyShapeStyle(.primary.opacity(0.14)), lineWidth: on ? 2.5 : 0.75) }

    private func swatch(_ theme: Settings.Theme) -> some View {
        let on = settings.theme == theme, look = Look.ID(rawValue: theme.rawValue).map(Look.of), shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { FrameRate.boost(); settings.theme = theme } label: {
            VStack(spacing: 8) {
                ZStack {
                    if let look { Miniature(look: look) }
                    else { Miniature(look: .frost); Miniature(look: .onyx).mask { GeometryReader { space in Path { p in p.move(to: CGPoint(x: space.size.width * 0.58, y: 0)); p.addLine(to: CGPoint(x: space.size.width, y: 0)); p.addLine(to: CGPoint(x: space.size.width, y: space.size.height)); p.addLine(to: CGPoint(x: space.size.width * 0.42, y: space.size.height)); p.closeSubpath() } } } }
                }
                .frame(height: 78).clipShape(shape).overlay { ring(shape, on) }
                VStack(spacing: 1) { Text(look?.name ?? "Automatic").font(.system(size: 13, weight: on ? .semibold : .regular)); Text(look?.detail ?? "Follows macOS").font(.system(size: 11)).foregroundStyle(Look.now.dim).lineLimit(1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A tiny Cleaner window in one finish.
private struct Miniature: View {
    let look: Look
    var body: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 4) { ForEach(0..<4, id: \.self) { i in Capsule().fill(text.opacity(i == 0 ? 0.75 : 0.3)).frame(width: i == 0 ? 20 : 15, height: 3) }; Spacer(minLength: 0) }
                .padding(6).frame(width: 34).background(text.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(look.ink).frame(width: 30, height: 6)
                HStack(spacing: 1.5) { ForEach(Array([look.safeFill, look.reviewFill, look.hues.blue, look.hues.violet, look.hues.cyan].enumerated()), id: \.offset) { i, color in RoundedRectangle(cornerRadius: 2).fill(color).frame(width: [8, 16, 12, 9, 7][i]) } }.frame(height: 10)
                Spacer(minLength: 0)
                HStack { Spacer(minLength: 0); Capsule().fill(look.accentFill).frame(width: 26, height: 10) }
            }
            .padding(.vertical, 4)
        }
        .padding(7).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { LinearGradient(colors: [Color(0x7CC4FF), Color(0xFF5D7A), Color(0x2F7DFF)], startPoint: .topLeading, endPoint: .bottomTrailing).overlay { LinearGradient(colors: look.glass, startPoint: .top, endPoint: .bottom) }.overlay { look.page.opacity(0.6) } }
        .accessibilityHidden(true)
    }
    private var text: Color { look.dark ? .white : .black }
}
