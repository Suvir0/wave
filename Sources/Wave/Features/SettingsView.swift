import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import WaveCore

/// Pages on the left, settings on the right. Everything takes effect at once.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    enum Page: String, CaseIterable, Identifiable {
        case themes = "Themes", colors = "Colors and Glass", text = "Text and Shapes", sidebar = "Sidebar", home = "Home", songs = "Songs", player = "Player", stage = "Full Window", lyrics = "Lyrics", desktop = "Menu Bar and Pop-ups", ambient = "Ambient and Mini", playback = "Playback", files = "Files and Sources", shortcuts = "Shortcuts", discord = "Discord", lastfm = "Last.fm", library = "Library and Stats", performance = "Performance", backup = "Backup and Reset"
        var id: String { rawValue }
        var symbol: String {
            switch self { case .themes: "paintpalette"; case .colors: "circle.lefthalf.filled"; case .text: "textformat"; case .sidebar: "sidebar.left"; case .home: "house"; case .songs: "music.note.list"; case .player: "play.circle"; case .stage: "rectangle.inset.filled"; case .lyrics: "quote.bubble"; case .desktop: "menubar.rectangle"; case .ambient: "sparkles.tv"; case .playback: "speaker.wave.2"; case .files: "internaldrive"; case .shortcuts: "command"; case .discord: "gamecontroller"; case .lastfm: "dot.radiowaves.left.and.right"; case .library: "music.note.house"; case .performance: "gauge.with.needle"; case .backup: "arrow.counterclockwise" }
        }
        /// What people might type to find it.
        var words: String {
            switch self {
            case .themes: "theme import export create edit share dark light black gray graphite wavetheme"
            case .colors: "accent highlight color album glow background picture wallpaper photo blur dim glass clear frosted solid tint contrast"
            case .text: "font size rounded serif mono corners covers cards animation speed motion"
            case .sidebar: "order hide icons pinned playlists covers row height"
            case .home: "start page greeting order hide sections shortcuts made for you recently played added"
            case .songs: "row height album artist length time explicit lines stripes covers click double"
            case .player: "seek bar wave thickness buttons order width height docked floating quality time left volume shuffle repeat cover round square"
            case .stage: "now playing cover size side round title background moving hide controls"
            case .lyrics: "size font weight align center spacing word highlight blur brightness position timing accent lift"
            case .desktop: "menu bar floating lyrics song card popup corner seconds"
            case .ambient: "clock 24 hour screen saver mini player always on top"
            case .playback: "smart shuffle sleep fade volume step skip seconds space bar mouse wheel scrolling smooth"
            case .files: "local music folders navidrome subsonic server connect api key flac mp3 quality lossless prefer first source tidal swap match copies"
            case .shortcuts: "hotkeys keyboard global"
            case .discord: "rich presence status application id"
            case .lastfm: "scrobble api key"
            case .library: "tidal connect refresh history stats delete"
            case .performance: "cpu memory battery power saver frame rate resources tidal login quit"
            case .backup: "export import reset defaults"
            }
        }
    }
    @State private var page: Page = ProcessInfo.processInfo.arguments.firstIndex(of: "--settings").flatMap { i in Page.allCases.first { "\($0)" == ProcessInfo.processInfo.arguments.dropFirst(i + 1).first } } ?? .themes
    @State private var search = ""
    @State private var asks = false
    @State private var asksReset = false
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        let words = search.lowercased().split(separator: " "), found = Page.allCases.filter { p in words.allSatisfy { "\(p.rawValue) \(p.words)".lowercased().contains($0) } }
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) { Image(systemName: "magnifyingglass").foregroundStyle(Color.inkSoft); TextField("Search settings", text: $search).textFieldStyle(.plain).onSubmit { if let f = found.first { page = f } } }
                    .font(.system(size: 12)).padding(.horizontal, 10).frame(height: 28).background(Color.hover, in: .capsule).padding(.horizontal, 10)
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(found) { p in SidebarRow(selected: p == page) { page = p } label: { Image(systemName: p.symbol).font(.system(size: 13, weight: .medium)).frame(width: 22); Text(p.rawValue).lineLimit(1) } }
                        if found.isEmpty { Text("No settings found").font(.system(size: 12)).foregroundStyle(Color.inkSoft).padding(.top, 20) }
                    }.padding(.horizontal, 8).padding(.bottom, 10)
                }
            }.padding(.top, 12).frame(width: 232).background(Color.raised)
            Color.hairline.frame(width: 1)
            Group { if page == .themes { ThemesPage() } else { Form { content }.formStyle(.grouped).scrollContentBackground(.hidden) } }.id(page).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 880, height: 640).background(Color.canvas).foregroundStyle(Color.ink).tint(Color.accent == Color.ink ? Color(white: 0.5) : Color.accent)
        .environment(\.cornerScale, model.prefs.cornerScale).navigationTitle(page.rawValue)
    }

    @ViewBuilder private var content: some View {
        @Bindable var model = model
        let p = model.prefs
        switch page {
        case .themes: EmptyView()
        case .colors:
            Section {
                choice("Highlight color", $model.prefs.accentSource)
                if p.accentSource == .custom { ColorPicker("My color", selection: Binding { Hex(p.accentColor)?.color ?? .red } set: { model.prefs.accentColor = Hex($0).faded(1).text }, supportsOpacity: false) }
                Toggle("Stronger gray text", isOn: $model.prefs.strongText)
            } footer: { note("The highlight color is used for play buttons, the seek bar and anything switched on. Album cover takes it from the song that's playing.") }
            Section {
                slider("Album colors", \.glowAmount, percent)
            } header: { Text("Background") } footer: { note("Lights the player, side panel and album pages with the colors of the cover.") }
            Section {
                Toggle("Use a picture", isOn: Binding { p.picture } set: { $0 && model.backdrop == nil ? model.choosePicture() : (model.prefs.picture = $0) }).onChange(of: p.picture) { model.blurPicture() }
                if p.picture {
                    slider("Dim", \.pictureDim, percent); slider("Blur", \.pictureBlur, percent)
                    HStack { Button("Choose Another…") { model.choosePicture() }; Button("Remove Picture") { model.removePicture() } }
                }
            } footer: { note("Wave keeps its own copy of the picture on this Mac. It isn't included when you share a theme.") }
            Section("Glass") { choice("Style", $model.prefs.glass); slider("Tint", \.glassTint, percent).disabled(p.glass == .solid) }
        case .text:
            Section("Font") {
                choice("Font", $model.prefs.font)
                if p.font == .custom { Picker("Installed fonts", selection: $model.prefs.fontName) { Text("Choose a font").tag(""); ForEach(NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }, id: \.self) { Text($0).tag($0) } } }
                slider("Text size", \.textScale, percent)
            }
            Section("Shapes") {
                slider("Corners", \.cornerScale, { $0 < 0.02 ? "Square" : percent($0) })
                slider("Cover size", \.cardWidth, points)
            }
            Section("Animation") {
                Toggle("Animate changes", isOn: $model.prefs.animates)
                slider("Speed", \.animationSpeed, percent).disabled(!p.animates)
            }
        case .sidebar:
            Section { OrderRows(order: $model.prefs.sidebarOrder, hidden: $model.prefs.sidebarHidden, kept: "Home") } header: { Text("Pages") } footer: { note("Untick a page to hide it. Hidden pages can still be opened from the command bar.") }
            Section("Show") {
                Toggle("Pinned items", isOn: $model.prefs.sidebarPins); Toggle("Playlists", isOn: $model.prefs.sidebarPlaylists)
                Toggle("Icons", isOn: $model.prefs.sidebarIcons); Toggle("Covers", isOn: $model.prefs.sidebarCovers)
                slider("Row height", \.sidebarRow, points)
            }
        case .home:
            Section { Picker("Open Wave to", selection: $model.prefs.startPage) { ForEach(Preferences.StartPage.allCases, id: \.self) { Text($0.rawValue).tag($0) } } }
            Section { OrderRows(order: $model.prefs.homeOrder, hidden: $model.prefs.homeHidden) } header: { Text("Sections") }
            Section("Greeting") {
                Toggle("Show a greeting", isOn: $model.prefs.showsGreeting)
                TextField("Greeting", text: $model.prefs.greeting, prompt: Text("Good morning, afternoon or evening")).disabled(!p.showsGreeting)
            }
            Section("How many") { slider("Playlist shortcuts", \.tileCount, count, step: 1); slider("Covers in each row", \.shelfCount, count, step: 1) }
        case .songs:
            Section("Show") {
                Toggle("Cover", isOn: $model.prefs.rowCovers); Toggle("Artist", isOn: $model.prefs.rowArtist); Toggle("Album", isOn: $model.prefs.rowAlbum)
                Toggle("Length", isOn: $model.prefs.rowTime); Toggle("Explicit mark", isOn: $model.prefs.rowExplicit)
            }
            Section("Rows") { slider("Height", \.rowHeight, points, step: 1); Toggle("Lines between songs", isOn: $model.prefs.rowLines); Toggle("Shade every other song", isOn: $model.prefs.rowStripes) }
            Section { choice("Play a song with", $model.prefs.click) } footer: { note("Clicking a song's cover always plays it.") }
        case .player:
            Section("Shape") {
                choice("Style", $model.prefs.playerStyle)
                slider("Height", \.playerHeight, points, step: 1); slider("Width", \.playerWidth, points).disabled(p.playerStyle == .docked)
                choice("Cover", $model.prefs.playerCover)
            }
            Section("Seek bar") {
                choice("Style", Binding { p.seekBar } set: { v in model.prefs.seekBar = v; if v == .waveform { model.prefs.measuresWaveform = true } })
                slider("Thickness", \.seekThickness, { String(format: "%.1f pt", $0) }); slider("Wave speed", \.seekSpeed, percent).disabled(p.seekBar == .line || p.seekBar == .waveform)
                Toggle("Round handle", isOn: $model.prefs.seekKnob).disabled(p.seekBar == .waveform)
            }
            if p.seekBar == .waveform {
                Section {
                    Toggle("Measure songs as they play", isOn: $model.prefs.measuresWaveform)
                    if p.measuresWaveform, model.waveforms.hearsNothing {
                        LabeledContent("Wave can't hear Tidal yet") { Button("Open Privacy Settings") { if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") { NSWorkspace.shared.open(u) } } }
                    }
                } footer: { note("A song's waveform fills in the first time you hear it, then it's kept on this Mac. Wave listens only to Tidal and saves only how loud each moment is, never the sound. macOS asks you to allow this. Your own files don't need it, because Wave reads their shape directly.") }
            }
            Section("Show") {
                Toggle("Shuffle and repeat", isOn: $model.prefs.playerModes); Toggle("Times", isOn: $model.prefs.playerTimes)
                Toggle("Time left instead of song length", isOn: $model.prefs.showsRemaining).disabled(!p.playerTimes)
                Toggle("Sound quality", isOn: $model.prefs.showsQuality); Toggle("Volume slider always visible", isOn: $model.prefs.showsVolume)
            }
            Section { OrderRows(order: $model.prefs.buttonOrder, hidden: $model.prefs.buttonsHidden) } header: { Text("Buttons") } footer: { note("In a narrow window, the first four and Speakers show, without Share and Volume.") }
        case .stage:
            Section("Cover") {
                slider("Size", \.stageCover, percent); Toggle("On the right", isOn: $model.prefs.stageCoverRight); Toggle("Round", isOn: $model.prefs.stageRound)
                Toggle("Shrink when paused", isOn: $model.prefs.stageShrinks); Toggle("Song and artist", isOn: $model.prefs.stageText); Toggle("Album name", isOn: $model.prefs.stageAlbum).disabled(!p.stageText)
            }
            Section { choice("Background", $model.prefs.stageBackdrop); Toggle("Hide controls when the pointer rests", isOn: $model.prefs.stageHides) } footer: { note("Moving colors uses more of your graphics chip.") }
        case .lyrics:
            Section("Text") {
                slider("Size", \.lyricScale, percent); slider("Size in the side panel", \.lyricSideScale, percent)
                Picker("Font", selection: $model.prefs.lyricFace) { ForEach(Preferences.LyricFace.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Weight", selection: $model.prefs.lyricWeight) { ForEach(Preferences.Weight.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                choice("Align", $model.prefs.lyricAlign); slider("Space between lines", \.lyricSpacing, percent)
            }
            Section("The line being sung") {
                Toggle("Highlight word by word", isOn: $model.prefs.lyricWords); Toggle("Lift words as they're sung", isOn: $model.prefs.lyricLift).disabled(!p.lyricWords)
                Toggle("Use the highlight color", isOn: $model.prefs.lyricAccent); slider("Height in the window", \.lyricPosition, { $0 < 0.28 ? "High" : $0 > 0.47 ? "Low" : "Middle" })
            }
            Section("The other lines") { slider("Brightness", \.lyricDim, percent); slider("Blur", \.lyricBlur, { $0 < 0.03 ? "None" : percent($0) }) }
            Section {
                slider("Timing", \.lyricOffset, { abs($0) < 0.05 ? "On time" : String(format: "%.1f s %@", abs($0), $0 > 0 ? "earlier" : "later") })
                Button("Reset Timing") { model.prefs.lyricOffset = 0 }.disabled(p.lyricOffset == 0)
            } footer: { note("This applies to every speaker. AirPlay's delay is matched for you, and the Speakers button in the player can fine-tune each one.") }
        case .desktop:
            Section("Menu bar") { Toggle("Player in the menu bar", isOn: $model.prefs.menuBar); choice("Next to the icon", $model.prefs.menuBarText).disabled(!p.menuBar) }
            Section("Floating lyrics") {
                Toggle("Show the current line above other windows", isOn: $model.prefs.floatingLyrics)
                Group { Toggle("Next line", isOn: $model.prefs.floatingNext); choice("Background", $model.prefs.floatingBacking); slider("Size", \.floatingScale, percent); Toggle("Let clicks pass through", isOn: $model.prefs.floatingLocked) }.disabled(!p.floatingLyrics)
            }
            Section {
                Toggle("Show a card when the song changes", isOn: $model.prefs.songPopup)
                Group { Picker("Corner", selection: $model.prefs.popupCorner) { ForEach(Preferences.Corner.allCases, id: \.self) { Text($0.rawValue).tag($0) } }; slider("Stays for", \.popupSeconds, seconds, step: 1); Button("Show One Now") { model.overlays.showCard() }.disabled(model.player.current == nil) }.disabled(!p.songPopup)
            } header: { Text("Song card") } footer: { note("Only while you're in another app.") }
        case .ambient:
            Section {
                Toggle("Cover", isOn: $model.prefs.ambientCover); Toggle("Clock", isOn: $model.prefs.ambientClock); choice("Clock style", $model.prefs.clockStyle).disabled(!p.ambientClock)
                Toggle("Lyrics", isOn: $model.prefs.ambientLyrics); Toggle("Moving colors", isOn: $model.prefs.ambientMoves); slider("Size", \.ambientScale, percent)
                Button(model.isAmbientOpen ? "Close Ambient Mode" : "Open Ambient Mode") { model.overlays.toggleAmbient() }
            } header: { Text("Ambient mode") } footer: { note("Fills your other display when you have one. Press Escape to close it.") }
            Section("Mini player") { slider("Size", \.miniSize, points); Toggle("Keep above other windows", isOn: $model.prefs.miniOnTop) }
        case .playback:
            Section {
                Toggle("Smart shuffle", isOn: $model.prefs.smartShuffle)
                Toggle("Fade out when the sleep timer ends", isOn: $model.prefs.sleepFades)
            } footer: { note("Smart shuffle spreads each artist out and leaves songs you heard in the last two days for later. It works with the Shuffle buttons on pages. The shuffle button in the player is Tidal's own.") }
            Section("Controls") {
                Toggle("Space bar plays and pauses", isOn: $model.prefs.spacePlays)
                slider("Volume step", \.volumeStep, { "\(Int($0))%" }, step: 1); slider("Skip ahead and back by", \.skipSeconds, seconds, step: 5)
            }
            Section("Mouse wheel") { Toggle("Smooth scrolling", isOn: $model.prefs.glides); slider("Scroll distance", \.glideDistance, { percent($0 / 40) }).disabled(!p.glides) }
        case .files: FilesSettings()
        case .shortcuts:
            Section { ForEach(Preferences.HotKeyAction.allCases, id: \.self) { HotKeyField(action: $0) } } footer: { note("These work in every app. Click one, then press the keys. Escape cancels.") }
            Section { HStack { Button("Use Suggested") { model.prefs.hotKeys = HotKeys.suggested }; Button("Clear All") { model.prefs.hotKeys = [:] }.disabled(p.hotKeys.isEmpty) } }
        case .discord: DiscordSettings()
        case .lastfm: LastFMSettings().task { if model.lastFMUser == nil, !model.isSample { model.lastFMUser = await model.lastFM.user } }
        case .library:
            Section("Tidal") {
                LabeledContent("Library", value: model.account == .signedIn ? "Connected" : "Not connected")
                if model.account == .signedIn, !model.isSample { HStack { Button("Refresh Library") { model.loadLibrary() }.disabled(model.isLoadingLibrary); Button("Disconnect") { model.disconnectLibrary() } } }
                else if !model.isSample { Button("Connect…") { model.connectLibrary() }.disabled(model.auth == nil) }
            }
            Section {
                LabeledContent("Recently played", value: model.recent.count == 1 ? "1 song" : "\(model.recent.count) songs")
                Button("Clear History") { model.clearRecent() }.disabled(model.recent.isEmpty)
            } footer: { note("This history is kept only on this Mac.") }
            Section {
                Toggle("Keep listening stats", isOn: $model.prefs.keepsStats)
                LabeledContent("Saved", value: model.plays.count == 1 ? "1 play" : "\(model.plays.count.formatted()) plays")
                Button("Delete Stats…") { asks = true }.disabled(model.plays.isEmpty)
                    .confirmationDialog("Delete all listening stats?", isPresented: $asks) { Button("Delete Stats", role: .destructive) { model.clearPlays() } } message: { Text("You can't undo this.") }
            } footer: { note("Stats are kept only on this Mac. Last.fm gets your plays only if you connect it.") }
        case .performance:
            UsageRows()
            Section {
                choice("Motion", $model.prefs.power); Toggle("Use Power saver in Low Power Mode", isOn: $model.prefs.savesOnBattery)
            } footer: { note("Power saver keeps the seek bar and moving backgrounds still, skips blur in lyrics and fills in words less often.") }
            Section {
                Toggle("Rest Tidal's window while it's in the background", isOn: $model.prefs.restsTidal)
            } footer: { note("Tidal redraws its progress bar nonstop, even when you can't see it. This hides the bar until you switch to Tidal.") }
            Section {
                Toggle("Show songs in the Dynamic Island and Control Center", isOn: $model.prefs.inIsland)
                if model.islandNeedsRestart {
                    LabeledContent("Tidal has to restart for this") { Button("Restart Tidal") { model.restartTidal() } }
                }
            } footer: { note("Off keeps the Mac smooth if it lags while music plays. The play keys on your keyboard and headphones need this on. Shortcuts you set in Wave work either way.") }
            Section { slider("Memory for covers", \.coverMemory, { "\(Int($0)) MB" }, step: 8) } footer: { note("More keeps covers ready when you scroll back. Wave lets go of them when its windows are out of sight.") }
            Section("Starting and quitting") {
                Toggle("Open Wave when I log in", isOn: $atLogin).disabled(model.isSample).onChange(of: atLogin) { login(atLogin) }
                Toggle("Quit Tidal when I quit Wave", isOn: $model.prefs.quitsTidal)
            }
        case .backup:
            Section { HStack { Button("Export Settings…") { exportSettings() }; Button("Import Settings…") { importSettings() } } } footer: { note("Saves every choice you've made here in one file. Your accounts, shortcuts and stats aren't in it. Themes are exported one at a time from Themes.") }
            Section { Button("Reset All Settings…") { asksReset = true }
                .confirmationDialog("Reset all settings?", isPresented: $asksReset) { Button("Reset Settings", role: .destructive) { model.theme = .system; model.prefs.reset() } } message: { Text("Your themes, accounts, shortcuts and stats stay.") } }
        }
    }

    // MARK: Pieces
    private func note(_ t: String) -> some View { Text(t).frame(maxWidth: .infinity, alignment: .leading) }
    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    private func points(_ v: Double) -> String { "\(Int(v.rounded())) pt" }
    private func count(_ v: Double) -> String { "\(Int(v))" }
    private func seconds(_ v: Double) -> String { "\(Int(v)) s" }
    private func choice<T: RawRepresentable & CaseIterable & Hashable>(_ title: String, _ value: Binding<T>) -> some View where T.RawValue == String, T.AllCases: RandomAccessCollection {
        Picker(title, selection: value) { ForEach(T.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
    }
    /// A slider over the setting's own range. The arrow puts it back to normal.
    private func slider(_ title: String, _ key: WritableKeyPath<Preferences, Double> & Sendable, _ shown: (Double) -> String, step: Double? = nil) -> some View {
        let range = Preferences.ranges[key]!, now = model.prefs[keyPath: key], usual = Preferences()[keyPath: key]
        let value = Binding { now } set: { v in model.prefs[keyPath: key] = step.map { (v / $0).rounded() * $0 } ?? v }
        return LabeledContent(title) { HStack(spacing: 8) {
            Slider(value: value, in: range).frame(width: 200).accessibilityLabel(title).accessibilityValue(shown(now))
            Text(shown(now)).monospacedDigit().foregroundStyle(.secondary).frame(width: 76, alignment: .trailing)
            Button { model.prefs[keyPath: key] = usual } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 10, weight: .semibold)) }.buttonStyle(.plain).foregroundStyle(.secondary).help("Back to \(shown(usual))").accessibilityLabel("Reset \(title)").opacity(abs(now - usual) < 0.001 ? 0 : 1).disabled(abs(now - usual) < 0.001)
        } }
    }
    private func login(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { atLogin = SMAppService.mainApp.status == .enabled; model.notice = Notice(text: "macOS didn't allow that. Check Login Items in System Settings.") }
    }
    private func exportSettings() {
        let p = NSSavePanel(); p.allowedContentTypes = [.json]; p.nameFieldStringValue = "Wave settings.json"
        p.begin { r in if r == .OK, let u = p.url { do { try model.prefs.settingsFile().write(to: u) } catch { tell("Couldn't save the settings there.") } } }
    }
    private func importSettings() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.json]
        p.begin { r in guard r == .OK, let u = p.url else { return }; var new = model.prefs; if let d = try? Data(contentsOf: u), new.read(settingsFile: d) { model.prefs = new } else { tell("That file doesn't have Wave settings in it.") } }
    }
}
@MainActor func tell(_ text: String) { let a = NSAlert(); a.messageText = text; if let w = NSApp.keyWindow { a.beginSheetModal(for: w) } else { a.runModal() } }

/// Rows that can be hidden and moved up or down.
private struct OrderRows: View {
    @Binding var order: [String]
    @Binding var hidden: [String]
    /// One that can't be hidden.
    var kept: String?
    var body: some View {
        ForEach(Array(order.enumerated()), id: \.element) { n, name in
            HStack(spacing: 4) {
                Toggle(name, isOn: Binding { !hidden.contains(name) } set: { if $0 { hidden.removeAll { $0 == name } } else { hidden.append(name) } }).toggleStyle(.checkbox).disabled(name == kept)
                Spacer()
                move("chevron.up", "Move \(name) up", n, -1); move("chevron.down", "Move \(name) down", n, 1)
            }
        }
    }
    private func move(_ symbol: String, _ label: String, _ n: Int, _ way: Int) -> some View {
        Button { withAnimation(.smooth(duration: 0.2)) { order.swapAt(n, n + way) } } label: { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 20).contentShape(.rect) }
            .buttonStyle(.plain).disabled(!order.indices.contains(n + way)).foregroundStyle(order.indices.contains(n + way) ? .secondary : .quaternary).help(label).accessibilityLabel(label)
    }
}

private struct UsageRows: View {
    @State private var now: Usage?
    @State private var isSeen = true
    var body: some View {
        Section {
            row("Wave", now?.wave); row("Tidal, which plays the music", now?.tidal)
        } header: { Text("Right now") } footer: { Text("Processor use is out of one core. This window's own meter adds a little.").frame(maxWidth: .infinity, alignment: .leading) }
        .background { SeenReader(isSeen: $isSeen) }
        .task(id: isSeen) { while isSeen, !Task.isCancelled { let u = await Usage.measure(); if !Task.isCancelled { now = u } } }
    }
    private func row(_ t: String, _ r: Usage.Reading?) -> some View { LabeledContent(t) { Text(r.map { "\(Int(($0.cpu * 100).rounded()))% processor,  \(Int($0.memory)) MB memory" } ?? "Measuring…").monospacedDigit() } }
}
