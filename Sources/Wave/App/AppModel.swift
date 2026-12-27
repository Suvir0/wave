import Network
import SwiftUI
import WaveCore

enum Route: Hashable {
    case home, search, songs, albums, artists, playlists, stats, files, server
    case collection(WaveCore.Collection)
    case artist(Artist)
    /// Playlists change their song count, so pages are recognized by ID.
    var collectionID: String? { if case .collection(let c) = self { c.id } else { nil } }
}
enum SidePanel: String { case lyrics, queue }

struct Library: Codable {
    var tracks: [Track] = [], albums: [WaveCore.Collection] = [], playlists: [WaveCore.Collection] = [], mixes: [WaveCore.Collection] = [], artists: [Artist] = []
    var isEmpty: Bool { tracks.isEmpty && albums.isEmpty && playlists.isEmpty && mixes.isEmpty && artists.isEmpty }
    static let sample = Library(tracks: SampleLibrary.tracks, albums: SampleLibrary.albums, playlists: SampleLibrary.playlists, mixes: SampleLibrary.mixes, artists: SampleLibrary.artists)
}

@MainActor @Observable
final class AppModel {
    let player = Player()
    let speakers = Speakers()
    let waveforms: Waveforms
    var status = EngineStatus.connecting
    var root: Route = .home { didSet { if root != oldValue { path = []; find = nil } } }
    /// What's being looked for in a playlist. `turn` goes up each time the field should take the keyboard.
    var find: (list: String, text: String, turn: Int)?
    var path: [Route] = []
    var panel: SidePanel?
    var isStageOpen = false
    var stagePanel: SidePanel? = .lyrics
    var isCommandBarOpen = false
    var lyrics: Lyrics?
    var isFindingLyrics = false
    var searchText = ""
    var theme: ThemeChoice { didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme"); if hasStarted { NSApp.appearance = appearance } } }
    var prefs: Preferences { didSet { if prefs != oldValue { prefsChanged(from: oldValue) } } }
    var share: ShareItem?
    /// Themes made or added by the person.
    var themes: [Theme] = []
    /// The background picture, ready to show.
    var backdrop: CGImage?
    var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    var power: Preferences.Power { isLowPower && prefs.savesOnBattery ? .saver : prefs.power }
    var pace: Pace { Pace(power) }
    @ObservationIgnored var sharp: CGImage?
    @ObservationIgnored var blurring: Task<Void, Never>?
    @ObservationIgnored var coverTask: Task<Void, Never>?
    @ObservationIgnored var coverAccent: Hex?
    @ObservationIgnored var saving: [String: Task<Void, Never>] = [:]
    var discordStatus = DiscordPresence.Status.off
    var library = Library() { didSet { libraryVersion += 1 } }
    var account = Account.restoring { didSet { if account != oldValue { finder.search = account == .signedIn ? api.map { api in { try await api.match($0, strictly: $1) } } : nil; if account == .signedOut { finder.forgetTidal() } } } }
    /// Songs in the music folders on this Mac.
    var files = FileLibrary() { didSet { filesVersion += 1 } }
    /// Songs on the person's own server.
    var server = FileLibrary() { didSet { serverVersion += 1 } }
    /// The server's songs that aren't also files here.
    var serverExtras = SearchResults() { didSet { serverVersion += 1 } }
    var serverLogin: ServerLogin?
    var serverState = ServerState.off
    var serverLikes: Set<String> = []
    @ObservationIgnored var serverVersion = 0
    @ObservationIgnored var serverMusic = ServerMusic()
    @ObservationIgnored var isServerAway = false
    @ObservationIgnored var serverTask: Task<Void, Never>?
    @ObservationIgnored var serverCheck: Task<Void, Never>?
    @ObservationIgnored var fromServer: (track: String, song: String)?
    @ObservationIgnored let serverPath = NWPathMonitor()
    @ObservationIgnored let musicServer: MusicServer
    /// Playlists and likes kept in Wave.
    var mine = OwnLists() { didSet { if mine != oldValue { mineVersion += 1; saveMine() } } }
    /// Set while the music folders are being read.
    var scan: Scan?
    var unreadable = 0
    @ObservationIgnored var libraryVersion = 0
    @ObservationIgnored var filesVersion = 0
    @ObservationIgnored var mineVersion = 0
    @ObservationIgnored var merged: (key: String, library: Library)?
    @ObservationIgnored var lastFound = FileScanner.Found()
    @ObservationIgnored var scanTask: Task<Void, Never>?
    @ObservationIgnored let finder: SourceFinder
    @ObservationIgnored let scanner: FileScanner
    @ObservationIgnored let watcher = FolderWatcher()
    @ObservationIgnored let nowPlaying = NowPlaying()
    /// Every liked release behind a song in the library, since a dead release and its replacement show as one.
    var likedReleases: [String: Set<String>] = [:]
    var isLoadingLibrary = false
    var contents: [String: Contents] = [:]
    var found: SearchResults?
    var suggestions: [String] = []
    var searchError: String?
    var notice: Notice?
    var prompt: PlaylistPrompt?
    var recent: [Track] = AppModel.savedRecent()
    var plays: [Play] = []
    var local = LocalLibrary() { didSet { if local != oldValue { saveLocal() } } }
    /// The playlist being checked for repeats.
    var cleaning: WaveCore.Collection?
    var folderPrompt: FolderPrompt?
    var sleep: Sleep?
    var lastFMUser: String?
    var lastFMProblem: String?
    var isSettled = true
    var isAmbientOpen = false
    @ObservationIgnored var meter = PlayMeter()
    @ObservationIgnored var sleepTask: Task<Void, Never>?
    @ObservationIgnored var volumeBeforeSleep: Double?
    @ObservationIgnored lazy var lastFM = LastFM(file: Files.scrobbles)
    @ObservationIgnored lazy var overlays = Overlays(model: self)
    /// Opens the main window again after it was closed.
    @ObservationIgnored var openMain: () -> Void = {}
    @ObservationIgnored private(set) var hasStarted = false
    @ObservationIgnored let auth: TidalAuth?
    @ObservationIgnored let api: TidalAPI?
    @ObservationIgnored let signInWindow = SignInWindow()
    @ObservationIgnored var libraryTask: Task<Void, Never>?
    @ObservationIgnored var loads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var libraryEdits = 0
    @ObservationIgnored var playTurn = UUID()
    @ObservationIgnored let engine: MixedEngine
    var tidalApp: TidalAppEngine? { engine.tidal as? TidalAppEngine }
    @ObservationIgnored private let lyricsSource = LRCLIB()
    /// The last song and heart Tidal confirmed.
    @ObservationIgnored private var confirmed: (id: String, liked: Bool)?
    @ObservationIgnored private var warming: Task<Void, Never>?
    @ObservationIgnored private var lyricsTask: Task<Void, Never>?
    @ObservationIgnored lazy var discord = DiscordPresence { [weak self] s in Task { @MainActor in self?.discordStatus = s } }
    @ObservationIgnored private var discordSetup: [String] = []
    @ObservationIgnored private var discordShown: (id: String, start: Date, playing: Bool)?
    /// Made-up music and a silent player, for design work: `Wave --sample`.
    let isSample: Bool

    init() {
        isSample = ProcessInfo.processInfo.arguments.contains("--sample")
        let args = ProcessInfo.processInfo.arguments
        func arg(_ n: String) -> String? { args.firstIndex(of: n).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        var p = Preferences(saved: isSample ? arg("--prefs").map { Data($0.utf8) } : UserDefaults.standard.data(forKey: "preferences"))
        if isSample, let folder = arg("--files") { p.musicFolders = [folder] }
        finder = SourceFinder(rules: SourceRules(p))
        waveforms = Waveforms(isSample: isSample)
        engine = MixedEngine(tidal: isSample ? MockEngine() : TidalAppEngine(), files: FilePlayer())
        musicServer = MusicServer(file: isSample ? nil : Files.server)
        scanner = FileScanner(store: isSample ? nil : Files.folder)
        auth = isSample ? nil : Self.clientID().map { TidalAuth(clientID: $0) }
        api = auth.map { TidalAPI(auth: $0) }
        if isSample { library = .sample; account = .signedIn; local = .sample; plays = SampleLibrary.plays }
        else { local = Self.savedLocal(); plays = Self.savedPlays(); mine = Self.savedMine() }
        theme = ThemeChoice(rawValue: arg("--theme") ?? UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system
        prefs = p
        themes = isSample ? [] : Self.savedThemes()
        if let t = arg("--look") { prefs.themeID = t }
        root = switch prefs.startPage { case .home: .home; case .search: .search; case .songs: .songs; case .albums: .albums; case .artists: .artists; case .playlists: .playlists; case .stats: .stats; case .files: .files }
        applyLook()
        switch arg("--screen") {
        case "stage": isStageOpen = true
        case "queue": panel = .queue
        case "lyrics": panel = .lyrics
        case "album": path = [.collection(SampleLibrary.albums[0])]
        case "songs": root = .songs
        case "albums": root = .albums
        case "search": root = .search; searchText = "glass"
        case "stats": root = .stats
        case "files": root = .files
        case "server": root = .server
        case "repeats": cleaning = SampleLibrary.playlists[0]
        case "recap": share = .recap(ListeningStats(plays, .year), Self.recapTitle(.year))
        case "command": isCommandBarOpen = true
        case "share": share = .song(SampleLibrary.tracks[1])
        case "sharelyrics": share = .lyrics(SampleLibrary.tracks[1], SampleLibrary.lyrics, 1)
        case "sharelist": share = .collection(SampleLibrary.playlists[1], SampleLibrary.tracks)
        default: break
        }
    }

    func start() async {
        guard !hasStarted else { return }; hasStarted = true // The window can be closed and opened again.
        NSApp.appearance = appearance
        HotKeys.shared.run = { [weak self] in self?.run($0) }
        applyPrefs(); startLastFM(); blurPicture(); watchKeys()
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled } }
        // With every window covered, minimized or closed, covers can be loaded again later.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { if !NSApp.occlusionState.contains(.visible) { ImageStore.shared.empty() } } }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.finishListening(); self?.waveforms.finish(); if let v = self?.volumeBeforeSleep { self?.engine.setVolume(v) }; if self?.prefs.quitsTidal == true { self?.engine.quitPlayer() } } }
       ; WheelGlide.shared.start()
        engine.onSnapshot = { [weak self] new in
            guard let self else { return }
            let old = self.player.current
            self.player.update(new)
            if new.isSettled, new.isPlaying, let now = new.current, now.id != old?.id || self.recent.first?.id != now.id { self.remember(now) }
            // Liking the current song goes through the player, so the library follows it.
            if !self.isSample, self.account == .signedIn, !self.isLoadingLibrary, let now = new.current, now.isTidals, new.isSettled, let was = self.confirmed, was.id == now.id, new.isLiked != was.liked { self.setLiked(new.isLiked, now) }
            if new.isSettled { self.confirmed = new.current.map { ($0.id, new.isLiked) } }
            if new.current?.id != old?.id || new.current?.title != old?.title { self.loadLyrics() }
            if new.current?.artwork != old?.artwork { self.followCover() }
            if new.isSettled { self.tellDiscord(); self.listen(to: new); self.followServerPlay(new); self.overlays.songChanged() }
            self.followWaveform(settled: new.isSettled)
            if new.isSettled { self.nowPlaying.follow(self.player, isOn: self.prefs.inIsland && self.engine.file != nil) }
            if self.isSettled != new.isSettled { self.isSettled = new.isSettled }
        }
        engine.onStatus = { [weak self] in self?.status = $0 }
        engine.onFailure = { [weak self] in self?.notice = Notice(text: $0) }
        speakers.onChange = { [weak self] in self?.matchSpeaker() }; speakers.start(); matchSpeaker()
        engine.isLiked = { [weak self] in self?.isLiked($0) ?? false }
        engine.choose = { [finder] in finder.choice($0) }; engine.look = { [finder] in await finder.look($0) }
        engine.likeByHand = { [weak self] in self?.toggleLike($0) }
        nowPlaying.run = { [weak self] in self?.run($0) }; nowPlaying.seek = { [weak self] in self?.engine.seek(to: $0) }
        engine.onServerTrouble = { [weak self] in self?.checkServer() }
        Task { await startFiles() }
        Task { await startServer() }
        async let restored: Void = restoreAccount()
        await engine.start()
        await restored
        #if DEBUG
        if !isSample, ProcessInfo.processInfo.arguments.contains("--self-check") { await selfCheck() }
        #endif
        guard isSample else { return }
        engine.enqueue(SampleLibrary.tracks, at: .now, startingAt: 1)
        if ProcessInfo.processInfo.arguments.contains("--paused") { engine.pause() }
        engine.seek(to: 9)
    }

    private func loadLyrics() {
        lyricsTask?.cancel(); lyrics = nil; isFindingLyrics = false
        guard let track = player.current, !track.title.isEmpty else { return }
        let file = file(for: track)?.url, far = serverLogin.flatMap { l in serverSong(for: track)?.remote.map { ($0.id, l) } }
        if isSample, file == nil, far == nil { lyrics = SampleLibrary.lyrics; return }
        lyricsTask = Task {
            // Words kept with the file come first.
            if let file, let own = await MusicFile.lyrics(for: file) { if !Task.isCancelled { lyrics = own }; return }
            if let far, let own = await musicServer.lyrics(far.0, far.1) { if !Task.isCancelled { lyrics = own }; return }
            if isSample || Task.isCancelled { return }
            if let ready = await lyricsSource.ready(for: track) { if !Task.isCancelled { lyrics = ready }; return }
            isFindingLyrics = true
            try? await Task.sleep(for: .milliseconds(250)) // Skipping quickly shouldn't send a request per song.
            guard !Task.isCancelled else { return }
            let found = await lyricsSource.lyrics(for: track)
            guard !Task.isCancelled, player.current?.id == track.id else { return }
            lyrics = found; isFindingLyrics = false
            // Have the next song's words ready before it starts.
            try? await Task.sleep(for: .seconds(4))
            let next = player.currentIndex + 1
            if !Task.isCancelled, player.queue.indices.contains(next) { _ = await lyricsSource.lyrics(for: player.queue[next].track) }
        }
    }
    /// Starts loading a page when the pointer rests on its link, so it's there by the time it's clicked.
    func warm(_ c: WaveCore.Collection) {
        guard !isSample, c.home == .tidal else { return }
        warming?.cancel()
        warming = Task { try? await Task.sleep(for: .milliseconds(120)); if !Task.isCancelled { Task { await load(c) } } }
    }
    /// Reading the status makes this update when Tidal comes back.
    var islandNeedsRestart: Bool { status == .ready && engine.islandNeedsRestart }
    func restartTidal() { guard let tidal = tidalApp else { return }; Task { await tidal.restartTidal() } }
    func fixConnection() {
        guard let tidal = tidalApp else { return }
        switch status {
        case .signedOut: tidal.showTidal()
        case .needsRestart: Task { await tidal.restartTidal() }
        default: Task { await tidal.start() }
        }
    }

    // MARK: Settings
    private func prefsChanged(from old: Preferences) {
        if !isSample { UserDefaults.standard.set(try? JSONEncoder().encode(prefs), forKey: "preferences") }
        applyPrefs()
        if prefs.accentSource != old.accentSource { followCover() }
        if prefs.speakerTiming != old.speakerTiming { matchSpeaker() }
        if prefs.pictureBlur != old.pictureBlur { blurPicture() }
        filesPrefsChanged(from: old)
    }
    private func applyPrefs() {
        applyLook()
        ImageStore.shared.limit = Int(prefs.coverMemory); engine.rests = prefs.restsTidal; engine.inIsland = prefs.inIsland
        WheelGlide.shared.isOn = prefs.glides; WheelGlide.shared.step = prefs.glideDistance
        HotKeys.shared.use(prefs.hotKeys)
        overlays.showLyrics(prefs.floatingLyrics, locked: prefs.floatingLocked)
        guard !isSample else { return }
        followWaveform(settled: isSettled)
        let shown = [prefs.discordOn, prefs.discordCover, prefs.discordAlbum, prefs.discordTime, prefs.discordLink].map(String.init) + [prefs.discordID, prefs.discordStatus.rawValue]
        guard shown != discordSetup else { return }; discordSetup = shown
        let id = prefs.discordOn && DiscordPresence.isValid(id: prefs.discordID) ? prefs.discordID : nil
        discordShown = nil
        Task { await discord.use(id) }
        tellDiscord()
    }
    private func followWaveform(settled: Bool) {
        let shows = prefs.seekBar == .waveform, file = engine.file
        if !isSample || file != nil { waveforms.follow(player, isSettled: settled, isOn: shows && prefs.measuresWaveform && file == nil, file: shows ? file : nil, kind: player.current.flatMap { serverSong(for: $0)?.remote?.kind }) }
    }
    /// Discord hears only about real changes: another song, a pause or a jump.
    private func tellDiscord() {
        guard !isSample, prefs.discordOn else { return }
        guard player.isPlaying, let t = player.current, !t.title.isEmpty else {
            if discordShown?.playing != false { discordShown = ("", .now, false); Task { await discord.show(nil) } }
            return
        }
        let start = Date.now - player.position(at: .now)
        if let was = discordShown, was.playing, was.id == t.id, abs(was.start.timeIntervalSince(start)) < 2 { return }
        discordShown = (t.id, start, true)
        let activity = DiscordActivity(t, start: start, duration: player.duration, prefs: prefs)
        Task { await discord.show(activity) }
    }

    func open(_ route: Route) { isStageOpen = false; if path.last != route { path.append(route) } }
    func showWave() { openMain(); NSApp.activate() }
    func run(_ a: Preferences.HotKeyAction) {
        switch a {
        case .playPause: playPause()
        case .next: engine.next()
        case .previous: engine.previous()
        case .like: engine.toggleLike()
        case .louder: nudgeVolume(1)
        case .quieter: nudgeVolume(-1)
        case .forward: skip(1)
        case .back: skip(-1)
        case .ambient: overlays.toggleAmbient()
        case .show: showWave()
        case .lyrics: prefs.floatingLyrics.toggle()
        }
    }
    func nudgeVolume(_ way: Double) { engine.setVolume(player.volume + way * prefs.volumeStep / 100) }
    func skip(_ way: Double) { engine.seek(to: player.position(at: .now) + way * prefs.skipSeconds) }
    /// The space bar plays and pauses, unless something is being typed or the keyboard is moving between buttons.
    /// The playlist or mix on screen, if that's what is.
    var openPlaylist: WaveCore.Collection? {
        guard !isStageOpen, !isCommandBarOpen, share == nil, case .collection(let c) = path.last ?? root, c.kind != .album else { return nil }
        return c
    }
    func findInPlaylist() {
        guard let c = openPlaylist else { return }
        find = find?.list == c.id ? (c.id, find!.text, find!.turn + 1) : (c.id, "", 0)
    }
    private func watchKeys() {
        // ⌘F is in the menu. Control-F is for hands used to other systems, except in text, where macOS moves the cursor with it.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let took = MainActor.assumeIsolated { () -> Bool in
                guard let self, e.modifierFlags.intersection([.command, .option, .control, .shift]) == .control, e.charactersIgnoringModifiers?.lowercased() == "f",
                      let w = e.window, w.identifier?.rawValue.contains("main") == true, w.attachedSheet == nil, !(w.firstResponder is NSText), self.openPlaylist != nil else { return false }
                DispatchQueue.main.async { self.findInPlaylist() } // Once the key is dealt with, or the sidebar can take the keyboard back.
                return true
            }
            return took ? nil : e
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let took = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.prefs.spacePlays, e.keyCode == 49, !e.isARepeat, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, !NSApp.isFullKeyboardAccessEnabled,
                      let w = e.window, w.identifier?.rawValue.contains("main") == true, w.attachedSheet == nil, !(w.firstResponder is NSText), !self.isCommandBarOpen, self.share == nil else { return false }
                self.playPause(); return true
            }
            return took ? nil : e
        }
    }
    func playPause() { player.isPlaying ? engine.pause() : engine.play() }
    /// Shows or hides lyrics or the queue, in whichever view is open.
    func toggle(_ p: SidePanel) {
        if isStageOpen { stagePanel = stagePanel == p ? nil : p } else { panel = panel == p ? nil : p }
    }
}
