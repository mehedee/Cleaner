import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Bindable private var settings = Settings.shared

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Settings") { Text("Cleaner \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.system(size: 12)).foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    section("Appearance") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 12)], spacing: 14) { ForEach(Settings.Theme.allCases) { swatch($0) } }.padding(.vertical, 16)
                    }
                    section("App icon", "Changes the Dock icon while Cleaner is open. Finder keeps the Obsidian icon.") {
                        HStack(spacing: 14) { ForEach(Settings.AppIcon.allCases) { icon($0) }; Spacer(minLength: 0) }.padding(.vertical, 14)
                    }
                    section("Icons inside the app") {
                        HStack(spacing: 12) { ForEach(Settings.IconStyle.allCases) { style($0) } }.padding(.vertical, 16)
                    }
                    section("Scanning") {
                        line("Scan when Cleaner opens") { Toggle("Scan when Cleaner opens", isOn: $settings.scanOnOpen).labelsHidden().toggleStyle(.switch).tint(.mint1) }
                        Divider().opacity(0.5)
                        line("Offer node_modules when a project is untouched for") { menu($settings.unusedDays, Settings.days) { "\($0) days" } }
                        Divider().opacity(0.5)
                        line("Show large files") { menu($settings.largeMinimum, Settings.sizes, FilesView.title) }
                        Divider().opacity(0.5)
                        line("Update the Memory page every") { menu($settings.memorySeconds, Settings.seconds) { "\($0) seconds" } }
                    }
                    section("Access") {
                        line(model.fullAccess ? "Full Disk Access is on" : "Documents, Downloads, the Trash and app data are left out") {
                            if model.fullAccess { Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Color.mint1).accessibilityHidden(true) }
                            else { Button("Scan more folders") { model.present(.access) }.buttonStyle(PillButton()) }
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 28)
            }
        }
        .onChange(of: settings.unusedDays) { model.refreshModules() }
    }

    private func section<Content: View>(_ title: String, _ note: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }.padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading).card(16)
            if let note { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 4) }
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
                    else { Miniature(look: .porcelain); Miniature(look: .obsidian).mask { GeometryReader { space in Path { p in p.move(to: CGPoint(x: space.size.width * 0.58, y: 0)); p.addLine(to: CGPoint(x: space.size.width, y: 0)); p.addLine(to: CGPoint(x: space.size.width, y: space.size.height)); p.addLine(to: CGPoint(x: space.size.width * 0.42, y: space.size.height)); p.closeSubpath() } } } }
                }
                .frame(height: 78).clipShape(shape).overlay { ring(shape, on) }
                VStack(spacing: 1) { Text(look?.name ?? "Automatic").font(.system(size: 13, weight: on ? .semibold : .regular)); Text(look?.detail ?? "Follows macOS").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func icon(_ icon: Settings.AppIcon) -> some View {
        let on = settings.appIcon == icon
        return Button { settings.appIcon = icon } label: {
            VStack(spacing: 4) {
                Image(icon.asset).resizable().interpolation(.high).frame(width: 76, height: 76).padding(4).background { if on { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.primary.opacity(0.1)) } }.overlay { if on { ring(RoundedRectangle(cornerRadius: 18, style: .continuous), true) } }
                Text(icon.name).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func style(_ style: Settings.IconStyle) -> some View {
        let on = settings.iconStyle == style, shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { settings.iconStyle = style } label: {
            VStack(spacing: 10) {
                HStack(spacing: 8) { ForEach([Segment.cleanable, .apps, .library], id: \.self) { IconTile(symbol: $0.symbol, color: $0.color).picture(style) } }
                Text(style == .gloss ? "Gloss" : style == .colour ? "Colour" : "Line").font(.system(size: 13, weight: on ? .semibold : .regular))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14).background(.primary.opacity(on ? 0.08 : 0.03), in: shape).overlay { ring(shape, on) }.contentShape(Rectangle())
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
                Capsule().fill(look.headline).frame(width: 30, height: 6)
                HStack(spacing: 1.5) { ForEach(Array([look.emerald, look.sapphire, look.violet, look.champagne, look.clay].enumerated()), id: \.offset) { i, color in RoundedRectangle(cornerRadius: 2).fill(color).frame(width: [8, 16, 12, 9, 7][i]) } }.frame(height: 10)
                Spacer(minLength: 0)
                HStack { Spacer(minLength: 0); Capsule().fill(look.accentFill).frame(width: 26, height: 10) }
            }
            .padding(.vertical, 4)
        }
        .padding(7).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { LinearGradient(colors: look.base, startPoint: .top, endPoint: .bottom).overlay { RadialGradient(colors: [look.light, look.light.opacity(0)], center: .topLeading, startRadius: 0, endRadius: 110) } }
        .accessibilityHidden(true)
    }
    private var text: Color { look.dark ? .white : .black }
}
