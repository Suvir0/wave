import SwiftUI
import UniformTypeIdentifiers
import WaveCore

/// Every theme as a small drawing of Wave, plus ways to make, share and add them.
struct ThemesPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @State private var editing: Theme?
    /// The theme to go back to if a new one is cancelled.
    @State private var previous: String?
    @State private var asking: Theme?
    @State private var deleting: Theme?
    @State private var isOver = false
    var body: some View {
        @Bindable var model = model
        // A width from outside, for the reason given in Page.
        GeometryReader { g in ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Picker("Mode", selection: $model.theme) { ForEach(ThemeChoice.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                        .disabled(model.prefs.lightThemeID.isEmpty && !model.theme(dark: true).hasBoth)
                    Spacer()
                    Button("New Theme") { previous = model.prefs.themeID; let t = model.copy(model.theme(dark: scheme == .dark)); model.use(t, everything: false); editing = t }.buttonStyle(GlassButtonStyle(isMain: true, height: 30))
                    Button("Import…") { choose() }.buttonStyle(GlassButtonStyle(height: 30))
                    Button("Paste") { paste() }.buttonStyle(GlassButtonStyle(height: 30)).help("Add a theme copied as text")
                }
                grid(Theme.builtIn)
                if !model.themes.isEmpty { Text("Yours").font(.system(size: 13, weight: .semibold)); grid(model.themes) }
                Text("Drop a .wavetheme file here to add it. Right-click a theme to edit, copy or share it.").font(.system(size: 12)).foregroundStyle(Color.inkSoft)
                Picker("In light mode, use", selection: $model.prefs.lightThemeID) { Text("The same theme").tag(""); Divider(); ForEach(model.allThemes) { Text($0.name).tag($0.id) } }.fixedSize()
            }.padding(22).frame(width: g.size.width)
        } }
        .overlay { if isOver { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accent, lineWidth: 2).padding(6).allowsHitTesting(false) } }
        .dropDestination(for: URL.self) { urls, _ in for u in urls.prefix(20) { add { try model.importTheme(at: u) } }; return !urls.isEmpty } isTargeted: { isOver = $0 }
        .sheet(item: $editing, onDismiss: { previous = nil }) { ThemeEditor(theme: $0, previous: previous) }
        .confirmationDialog("“\(asking?.name ?? "")” also changes other settings", isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } }, presenting: asking) { t in
            Button("Use Everything") { model.use(t) }; Button("Colors Only") { model.use(t, everything: false) }
        } message: { t in Text("It comes with \(t.settings?.count == 1 ? "1 setting" : "\(t.settings?.count ?? 0) settings"), such as fonts, corners or lyrics. Using everything replaces yours.") }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { t in Button("Delete Theme", role: .destructive) { model.delete(t) } } message: { _ in Text("The theme file moves to the Trash.") }
    }
    private func grid(_ all: [Theme]) -> some View {
        LazyVGrid(columns: [.init(.adaptive(minimum: 136), spacing: 14)], spacing: 16) { ForEach(all) { t in
            let isOn = model.theme(dark: scheme == .dark).id == t.id
            Button { pick(t) } label: {
                VStack(spacing: 7) {
                    ThemePicture(palette: t.palette(dark: scheme == .dark)).frame(height: 88).clipShape(.rect(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.hairline)).padding(3)
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(isOn ? Color.accent : .clear, lineWidth: 2))
                    Text(t.name).font(.system(size: 12, weight: isOn ? .semibold : .regular)).lineLimit(1)
                }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel(t.name).accessibilityAddTraits(isOn ? .isSelected : []).help(t.author.map { "By \($0)" } ?? t.name)
            .contextMenu {
                if model.themes.contains(t) { Button("Edit…") { model.use(t, everything: false); editing = t } }
                Button("Make a Copy") { _ = model.copy(t) }; Divider()
                Button("Export…") { export(t) }; Button("Copy as Text") { if let d = try? t.file() { Share.copy(String(decoding: d, as: UTF8.self)) } }
                if model.themes.contains(t) { Divider(); Button("Delete…") { deleting = t } }
            }
        } }
    }
    private func pick(_ t: Theme) {
        if scheme == .light, !model.prefs.lightThemeID.isEmpty { model.prefs.lightThemeID = t.id; return }
        if t.settings?.isEmpty == false { asking = t } else { model.use(t) }
    }
    private func add(_ make: () throws -> Theme) { do { pick(try make()) } catch { tell(error.localizedDescription) } }
    private func choose() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.waveTheme, .json]; p.allowsMultipleSelection = true; p.prompt = "Add"
        p.begin { r in if r == .OK { for u in p.urls { add { try model.importTheme(at: u) } } } }
    }
    private func paste() { let s = NSPasteboard.general.string(forType: .string) ?? ""; add { try model.importTheme(Data(s.utf8)) } }
    private func export(_ t: Theme) {
        let p = NSSavePanel(); p.allowedContentTypes = [.waveTheme]; p.nameFieldStringValue = t.name.replacing(/[\/:]/, with: "-") + "." + Theme.fileExtension
        p.begin { r in if r == .OK, let u = p.url { do { try t.file().write(to: u) } catch { tell("Couldn't save the theme there.") } } }
    }
}

/// A tiny drawing of Wave in a theme's colors.
struct ThemePicture: View {
    var palette: Palette
    var body: some View {
        let c = palette.full()
        Canvas { g, s in
            func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ k: Hex) { g.fill(Path(roundedRect: .init(x: x, y: y, width: w, height: h), cornerRadius: r), with: .color(k.color)) }
            g.fill(Path(CGRect(origin: .zero, size: s)), with: .linearGradient(Gradient(colors: [c.background.color, c.backgroundEnd.color]), startPoint: .zero, endPoint: .init(x: 0, y: s.height)))
            let side = s.width * 0.26
            if c.sidebar.a > 0 { box(0, 0, side, s.height, 0, c.sidebar) }
            for (i, w) in [0.6, 0.45, 0.55, 0.4].enumerated() { box(8, 12 + Double(i) * 10, side * w, 3.5, 1.75, i == 0 ? c.text : c.secondaryText.faded(0.7)) }
            box(side + 8, 12, s.width * 0.3, 6, 3, c.text)
            let w = (s.width - side - 32) / 3
            for i in 0..<3 { box(side + 8 + Double(i) * (w + 8), 26, w, w, 4, c.surface) }
            let y = s.height - 20
            box(side + 8, y, s.width - side - 16, 13, 6.5, c.surface); g.fill(Path(ellipseIn: .init(x: side + 12, y: y + 2.5, width: 8, height: 8)), with: .color(c.accent.color))
            var wave = Path(); for x in stride(from: 0.0, to: s.width - side - 46, by: 1) { let pt = CGPoint(x: side + 26 + x, y: y + 6.5 + sin(x * 0.55) * 1.6); if x == 0 { wave.move(to: pt) } else { wave.addLine(to: pt) } }
            g.stroke(wave, with: .color(c.accent.color), lineWidth: 1.4)
        }.accessibilityHidden(true)
    }
}

/// Changes show in Wave as they're made.
struct ThemeEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State var theme: Theme
    /// Set for a new theme, which goes away again when cancelled.
    var previous: String?
    @State private var isDark = true
    @State private var before: Theme?
    var body: some View {
        let has = isDark ? theme.dark != nil : theme.light != nil, now = theme.palette(dark: isDark)
        VStack(spacing: 0) {
            Form {
                Section { TextField("Name", text: $theme.name); TextField("Made by", text: Binding { theme.author ?? "" } set: { theme.author = $0.isEmpty ? nil : $0 }, prompt: Text("Optional")) }
                Section {
                    Picker("Colors for", selection: $isDark) { Text("Dark mode").tag(true); Text("Light mode").tag(false) }.pickerStyle(.segmented)
                    Toggle("This theme has a \(isDark ? "dark" : "light") mode", isOn: Binding { has } set: { on in let p = on ? now : nil; if isDark { theme.dark = p } else { theme.light = p } }).disabled(has && !theme.hasBoth)
                    ThemePicture(palette: now).frame(width: 220, height: 130).clipShape(.rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline)).frame(maxWidth: .infinity)
                    if !now.isReadable { Label("Text is hard to read on this background.", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
                }
                if has {
                    Section("Main colors") { always("Background", \.background); always("Text", \.text); maybe("Highlight", \.accent, \.accent) }
                    Section { maybe("Fade the background to", \.backgroundEnd, \.backgroundEnd); maybe("Panels and covers", \.surface, \.surface); maybe("Sidebar", \.sidebar, \.surface); maybe("Glass", \.glass, \.glass); maybe("Gray text", \.secondaryText, \.secondaryText); maybe("Text on the highlight", \.onAccent, \.onAccent); maybe("Lines", \.line, \.line) } header: { Text("Fine-tuning") } footer: { Text("Anything left off is worked out from the main colors.").frame(maxWidth: .infinity, alignment: .leading) }
                }
                Section {
                    Toggle("Include my other settings", isOn: Binding { theme.settings != nil } set: { theme.settings = $0 ? model.prefs.look : nil })
                    if let s = theme.settings { LabeledContent("Included", value: s.count == 1 ? "1 setting" : "\(s.count) settings"); Button("Update to How Wave Looks Now") { theme.settings = model.prefs.look } }
                } footer: { Text("Adds the fonts, corners, player, lyrics and other choices you've changed, so the whole look travels with the theme.").frame(maxWidth: .infinity, alignment: .leading) }
            }.formStyle(.grouped)
            HStack { Button("Cancel") { if let previous { model.delete(theme); model.prefs.themeID = previous } else if let before { model.save(before) }; dismiss() }.keyboardShortcut(.cancelAction); Spacer(); Button("Done") { theme.name = theme.name.trimmingCharacters(in: .whitespaces); model.save(theme); dismiss() }.keyboardShortcut(.defaultAction).disabled(theme.name.trimmingCharacters(in: .whitespaces).isEmpty) }.padding(16)
        }.frame(width: 500, height: 580)
        .onAppear { before = theme; isDark = scheme == .dark }.onChange(of: theme) { if !theme.name.isEmpty { model.save(theme) } }
    }
    private func palette(_ change: (inout Palette) -> Void) { var p = theme.palette(dark: isDark); change(&p); if isDark { theme.dark = p } else { theme.light = p } }
    private func always(_ t: String, _ k: WritableKeyPath<Palette, Hex>) -> some View {
        ColorPicker(t, selection: Binding { theme.palette(dark: isDark)[keyPath: k].color } set: { c in palette { $0[keyPath: k] = Hex(c).faded(1) } }, supportsOpacity: false)
    }
    private func maybe(_ t: String, _ k: WritableKeyPath<Palette, Hex?>, _ auto: KeyPath<Palette.Full, Hex>) -> some View {
        let p = theme.palette(dark: isDark), own = p[keyPath: k]
        return HStack {
            Toggle(t, isOn: Binding { own != nil } set: { on in let start = p.full()[keyPath: auto]; palette { $0[keyPath: k] = on ? start : nil } }); Spacer()
            ColorPicker(t, selection: Binding { own?.color ?? .gray } set: { c in palette { $0[keyPath: k] = Hex(c) } }).labelsHidden().disabled(own == nil).opacity(own == nil ? 0 : 1)
        }.toggleStyle(.checkbox)
    }
}
