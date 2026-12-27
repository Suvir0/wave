import SwiftUI
import WaveCore

@main
struct WaveApp: App {
    @State private var model = AppModel()
    var body: some Scene {
        Window("Wave", id: "main") {
            RootView().environment(model).task { await model.start() }.frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1240, height: 780).windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Playlist…") { model.prompt = .create([]) }.keyboardShortcut("n")
                Button("Add Music Folders…") { model.chooseFolders() }.keyboardShortcut("o")
            }
            CommandGroup(after: .appInfo) {
                if model.account == .signedIn, !model.isSample { Button("Refresh Library") { model.loadLibrary() }; Button("Disconnect Tidal Library") { model.disconnectLibrary() } }
                else if !model.isSample { Button("Connect Tidal Library…") { model.connectLibrary() }.disabled(model.auth == nil) }
            }
            CommandGroup(after: .textEditing) { Button("Find in Playlist") { model.findInPlaylist() }.keyboardShortcut("f").disabled(model.openPlaylist == nil) }
            CommandGroup(after: .toolbar) {
                Button("Command Bar") { model.isCommandBarOpen.toggle() }.keyboardShortcut("k")
                Button("Now Playing") { withAnimation(.smooth(duration: 0.4)) { model.isStageOpen.toggle() } }.keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Lyrics") { model.toggle(.lyrics) }.keyboardShortcut("l")
                Button("Queue") { model.toggle(.queue) }.keyboardShortcut("u")
                Toggle("Floating Lyrics", isOn: $model.prefs.floatingLyrics).keyboardShortcut("l", modifiers: [.command, .shift])
                Toggle("Lock Floating Lyrics", isOn: $model.prefs.floatingLocked).disabled(!model.prefs.floatingLyrics)
                Button(model.isAmbientOpen ? "Close Ambient Mode" : "Ambient Mode") { model.overlays.toggleAmbient() }.keyboardShortcut("a", modifiers: [.command, .shift])
                Menu("Theme") { ForEach(model.allThemes) { t in Toggle(t.name, isOn: Binding { model.prefs.themeID == t.id } set: { _ in model.use(t, everything: false) }) } }
                Picker("Light or Dark", selection: $model.theme) { ForEach(ThemeChoice.allCases) { Text($0.rawValue).tag($0) } }
            }
            CommandMenu("Playback") {
                Button(model.player.isPlaying ? "Pause" : "Play") { model.playPause() }.keyboardShortcut("p")
                Button("Next") { model.engine.next() }.keyboardShortcut(.rightArrow)
                Button("Previous") { model.engine.previous() }.keyboardShortcut(.leftArrow)
                Divider()
                Button("Volume Up") { model.nudgeVolume(1) }.keyboardShortcut(.upArrow)
                Button("Skip Ahead") { model.skip(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Button("Skip Back") { model.skip(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("Volume Down") { model.nudgeVolume(-1) }.keyboardShortcut(.downArrow)
                Divider()
                Button("Shuffle") { model.engine.toggleShuffle() }.keyboardShortcut("s")
                Button("Repeat") { model.engine.setRepeat(model.player.repeatMode.next) }.keyboardShortcut("r")
                Button("Like") { model.engine.toggleLike() }.keyboardShortcut("d")
                Menu("Sleep Timer") { SleepMenu().environment(model) }
                Button("Save Queue…") { model.showWave(); model.folderPrompt = .queue }.disabled(model.player.queue.isEmpty)
                Button("Share…") { if let t = model.player.current { model.share = .song(t) } }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(model.player.current == nil)
            }
        }
        Settings { SettingsView().environment(model) }
        MenuBarExtra(isInserted: $model.prefs.menuBar) { MenuBarPlayer().environment(model) } label: { MenuBarLabel().environment(model) }.menuBarExtraStyle(.window)
        Window("Mini Player", id: "mini") { MiniPlayer().environment(model) }
            .windowStyle(.hiddenTitleBar).windowResizability(.contentSize).windowLevel(model.prefs.miniOnTop ? .floating : .normal)
            .defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled)
    }
}
