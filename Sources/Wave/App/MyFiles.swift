import AppKit
import MediaPlayer
import SwiftUI
import WaveCore

/// Songs in folders on this Mac, and playlists that are kept here.
extension AppModel {
    // MARK: Folders
    static func savedMine() -> OwnLists { (try? JSONDecoder().decode(OwnLists.self, from: Data(contentsOf: Files.mine))) ?? .init() }
    func saveMine() { guard !isSample, let d = try? JSONEncoder().encode(mine) else { return }; do { try Files.write(d, to: Files.mine) } catch { notice = Notice(text: "Couldn't save that on this Mac.") } }

    func chooseFolders() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true; p.prompt = "Add"; p.message = "Choose folders with music. Wave plays the files where they are and never changes them."
        p.directoryURL = .musicDirectory
        p.begin { [weak self] r in if r == .OK { self?.addFolders(p.urls) } }
    }
    func addFolders(_ urls: [URL]) {
        for path in urls.map({ $0.standardizedFileURL.path }) where !prefs.musicFolders.contains(path) { prefs.musicFolders.append(path) }
    }
    /// Shows what the last scan found, then looks for changes.
    func startFiles() async {
        if !prefs.musicFolders.isEmpty { await use(await scanner.saved()) }
        scanFiles()
    }
    func scanFiles() {
        scanTask?.cancel()
        let folders = prefs.musicFolders
        watcher.watch(folders) { [weak self] in Task { @MainActor in self?.scanFiles() } }
        guard !folders.isEmpty else { scan = nil; Task { _ = await scanner.scan([]); await use(.init()) }; return }
        scanTask = Task {
            scan = Scan()
            let all = await scanner.scan(folders) { done, total in await MainActor.run { [weak self] in if !Task.isCancelled { self?.scan = Scan(done: done, total: total) } } }
            guard !Task.isCancelled else { return }
            await use(all); scan = nil
        }
    }
    private func use(_ all: FileScanner.Found) async {
        lastFound = all; unreadable = all.unreadable
        let short = prefs.shortestFile, folders = prefs.musicFolders
        let made = await Self.library(all, longerThan: short, folders: folders)
        guard folders == prefs.musicFolders, short == prefs.shortestFile else { return }
        finder.files = made; files = made; if hasServer { await sortOwn() }; engine.sourcesChanged()
    }
    @concurrent private static func library(_ all: FileScanner.Found, longerThan short: Double, folders: [String]) async -> FileLibrary {
        let away = folders.filter(FileScanner.isAway).map { $0 + "/" }
        return FileLibrary(all.files.filter { $0.duration >= short }, lists: all.lists) { f in away.contains { f.path.hasPrefix($0) } }
    }
    func filesPrefsChanged(from old: Preferences) {
        let rules = SourceRules(prefs)
        if rules != finder.rules { finder.rules = rules; engine.sourcesChanged(); if prefs.matchesStrictly != old.matchesStrictly { filesVersion += 1; if hasServer { Task { await sortOwn() } } } }
        if prefs.musicFolders != old.musicFolders { scanFiles() } else if prefs.shortestFile != old.shortestFile { Task { await use(lastFound) } }
    }
    func showInFinder(_ t: Track) { if let f = files.file(t) { NSWorkspace.shared.activateFileViewerSelecting([f.url]) } }
    /// The file behind a song, whether it is one or only has the same recording.
    func file(for t: Track) -> MusicFile? { files.file(t) ?? finder.file(like: t).flatMap(files.file) }
    /// Whether any copy of a song can play. A file may still turn up on Tidal.
    func canPlay(_ t: Track) -> Bool { if !t.isUnavailable, !t.isOnServer || !isServerAway && server.file(t) != nil { return true }; let c = finder.choice(t); return !c.isSure || !c.picks.isEmpty }

    // MARK: One library
    /// Tidal's library, files, the server and Wave's own playlists together.
    var all: Library {
        // Without the server, its songs would only be in the way.
        let far = isServerAway ? SearchResults() : prefs.hidesCopies ? serverExtras : SearchResults(tracks: server.tracks, albums: server.albums, artists: server.artists, playlists: server.playlists)
        let mixes = prefs.mixesFiles && !(files.isEmpty && far.isEmpty), hides = prefs.hidesCopies, mine = mine.playlists, library = library
        let key = "\(libraryVersion) \(filesVersion) \(serverVersion) \(mineVersion) \(mixes) \(hides)"
        if let merged, merged.key == key { return merged.library }
        var l = library
        if mixes {
            var songs = files.tracks.merging(far.tracks), albums = files.albums.merging(far.albums)
            if hides, !library.isEmpty {
                let have = Set(library.tracks.flatMap { [finder.file(like: $0)?.id, finder.onServer(like: $0)?.id].compactMap(\.self) }); songs.removeAll { have.contains($0.id) }
                albums = albums.leavingOut(library.albums)
            }
            l.tracks = library.tracks.merging(songs); l.albums = library.albums.merging(albums); l.artists = library.artists.merging((files.artists.merging(far.artists.leavingOut(files.artists))).leavingOut(library.artists))
            l.playlists += files.playlists + far.playlists
        }
        l.playlists = mine.map(\.collection) + l.playlists
        merged = (key, l); return l
    }
    /// Whether there's anything to show before an account is connected.
    var hasOwnSongs: Bool { !files.isEmpty || !server.isEmpty }
    var hasOwnMusic: Bool { hasOwnSongs || !mine.playlists.isEmpty }
    var canUseTidal: Bool { account == .signedIn && !isSample }

    // MARK: Playlists on this Mac
    func createOwnPlaylist(named name: String, adding tracks: [Track]) {
        let p = OwnLists.Playlist(name: name, tracks: tracks); mine.playlists.insert(p, at: 0)
        if tracks.isEmpty { root = .collection(p.collection) } else { notice = Notice(text: "Added to \(name).") }
    }
    func addToOwn(_ tracks: [Track], _ p: WaveCore.Collection, allowDuplicates: Bool) {
        let have = Set(mine[p.id]?.tracks.map(\.id) ?? [])
        if !allowDuplicates, tracks.contains(where: { have.contains($0.id) }) {
            notice = Notice(text: "Already in \(p.title).", action: "Add Anyway") { self.addToOwn(tracks, p, allowDuplicates: true) }; return
        }
        mine[p.id]?.add(tracks); notice = Notice(text: "Added to \(p.title).")
    }
}

struct Scan: Equatable { var done = 0, total = 0 }

/// Everything in the music folders or on the server, and nothing else.
struct OwnMusicPage: View {
    var isServer: Bool
    enum Tab: String, CaseIterable { case songs = "Songs", albums = "Albums", artists = "Artists", playlists = "Playlists" }
    enum Sort: String, CaseIterable { case added = "Recently added", title = "Title", artist = "Artist", album = "Album", length = "Length", quality = "Quality" }
    @Environment(AppModel.self) private var model
    @AppStorage("filesTab") private var tab = Tab.albums
    @State private var filter = ""
    @State private var sort = Sort.added
    @State private var shown: SearchResults?
    private struct Wanted: Equatable { var filter: String, sort: Sort, version: Int }
    var body: some View {
        let f = isServer ? model.server : model.files, title = isServer ? "My Server" : "My Files"
        VStack(alignment: .leading, spacing: 20) {
            if f.isEmpty { PageTitle(title); if isServer { emptyServer } else { empty } }
            else {
                LibraryHeader(title: title, filter: $filter, sort: $sort)
                HStack(spacing: 14) {
                    Picker("Show", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    if isServer, let p = model.serverState.problem { Label(p, systemImage: "wifi.exclamationmark").font(.ui(size: 12)).foregroundStyle(Color.inkSoft).lineLimit(2) } else if !isServer, let s = model.scan, s.total > 0 { ScanProgress(scan: s) } else { Text("\(f.tracks.count.formatted()) songs, \(Int64(f.size).formatted(.byteCount(style: .file)))").font(.ui(size: 12)).foregroundStyle(Color.inkSoft) }
                }
                if let shown { content(shown) } else { Loading() }
            }
        }.task(id: Wanted(filter: filter, sort: sort, version: isServer ? model.serverVersion : model.filesVersion)) {
            let made = await Self.sorted(f, filter, sort); if !Task.isCancelled { shown = made }
        }
    }
    /// Sorting tens of thousands of songs takes a moment, so it happens away from the main thread.
    @concurrent private static func sorted(_ f: FileLibrary, _ filter: String, _ sort: Sort) async -> SearchResults {
        var r = filter.isEmpty ? SearchResults(tracks: f.tracks, albums: f.albums, artists: f.artists, playlists: f.playlists) : f.search(filter)
        r.tracks = sorted(r.tracks, sort); r.albums = sorted(r.albums, sort)
        if sort != .added { r.artists.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        return r
    }
    @ViewBuilder private func content(_ r: SearchResults) -> some View {
        switch tab {
        case .songs: let t = r.tracks; if t.isEmpty { none } else { PlayRow(tracks: t); TrackList(tracks: t) }
        case .albums: if r.albums.isEmpty { none } else { CardGrid(items: r.albums) }
        case .artists: if r.artists.isEmpty { none } else { ArtistGrid(artists: r.artists) }
        case .playlists: if r.playlists.isEmpty { ContentUnavailableView(filter.isEmpty ? isServer ? "No playlists" : "No playlist files" : "No matches", systemImage: "music.note.list", description: Text(filter.isEmpty ? isServer ? "Playlists you make on the server show up here." : "Playlists saved as .m3u or .m3u8 in your music folders show up here." : "")).frame(maxWidth: .infinity, minHeight: 300) } else { CardGrid(items: r.playlists) }
        }
    }
    private var none: some View { ContentUnavailableView(filter.isEmpty ? "Nothing here" : "No matches", systemImage: "music.note").frame(maxWidth: .infinity, minHeight: 300) }
    private nonisolated static func sorted(_ t: [Track], _ sort: Sort) -> [Track] {
        func by(_ k: (Track) -> String) -> [Track] { t.sorted { k($0).localizedStandardCompare(k($1)) == .orderedAscending } }
        return switch sort { case .added: t; case .title: by(\.title); case .artist: by(\.artist); case .album: by(\.album); case .length: t.sorted { $0.duration < $1.duration }
            case .quality: t.sorted { ($0.quality?.tier ?? .low, $0.quality?.sampleRate ?? 0, $0.quality?.kbps ?? 0) > ($1.quality?.tier ?? .low, $1.quality?.sampleRate ?? 0, $1.quality?.kbps ?? 0) } }
    }
    private nonisolated static func sorted(_ c: [WaveCore.Collection], _ sort: Sort) -> [WaveCore.Collection] {
        switch sort { case .title, .album: c.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }; case .artist: c.sorted { $0.subtitle.localizedStandardCompare($1.subtitle) == .orderedAscending }; default: c }
    }
    @ViewBuilder private var emptyServer: some View {
        if case .reading = model.serverState { ServerProgress().frame(maxWidth: .infinity, minHeight: 440) }
        else { ContentUnavailableView { Label(model.serverState.problem == nil ? "No music on the server" : "Can't show your server", systemImage: "server.rack") } description: { Text(model.serverState.problem ?? "Songs you add to the server show up here.") } actions: { Button("Try Again") { model.refreshServer() }.buttonStyle(SolidButtonStyle()) }.frame(maxWidth: .infinity, minHeight: 440) }
    }
    @ViewBuilder private var empty: some View {
        if let s = model.scan { VStack(spacing: 14) { ProgressView().controlSize(.small); if s.total > 0 { ScanProgress(scan: s) } else { Text("Looking for music…").font(.ui(size: 13)).foregroundStyle(Color.inkSoft) } }.frame(maxWidth: .infinity, minHeight: 440) }
        else {
            ContentUnavailableView {
                Label(model.prefs.musicFolders.isEmpty ? "Play music from this Mac" : "No music found", systemImage: "internaldrive")
            } description: {
                Text(model.prefs.musicFolders.isEmpty ? "Choose the folders your music is in. FLAC, ALAC, WAV, AIFF, MP3, AAC and Opus all work." : "The folders you chose don't have any songs Wave can play.")
            } actions: { Button("Choose Folders…") { model.chooseFolders() }.buttonStyle(SolidButtonStyle()) }.frame(maxWidth: .infinity, minHeight: 440)
        }
    }
}
struct ScanProgress: View {
    var scan: Scan
    var body: some View {
        HStack(spacing: 8) { ProgressView(value: Double(scan.done), total: Double(max(1, scan.total))).frame(width: 90).controlSize(.small); Text("Reading \(scan.done.formatted()) of \(scan.total.formatted())").font(.ui(size: 12)).monospacedDigit().foregroundStyle(Color.inkSoft) }
    }
}

/// Folders, and which copy of a song plays.
struct FilesSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        let p = model.prefs
        Section {
            ForEach(p.musicFolders, id: \.self) { f in
                HStack {
                    Image(systemName: FileScanner.isAway(f) ? "externaldrive.badge.xmark" : "folder").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) { Text((f as NSString).lastPathComponent); Text(FileScanner.isAway(f) ? "Not connected right now" : (f as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    Spacer()
                    Button("Remove") { model.prefs.musicFolders.removeAll { $0 == f } }.accessibilityLabel("Remove \((f as NSString).lastPathComponent)")
                }
            }
            HStack { Button("Add Folders…") { model.chooseFolders() }; if !p.musicFolders.isEmpty { Button("Scan Again") { model.scanFiles() }.disabled(model.scan != nil) }
                Spacer(); if let s = model.scan { if s.total > 0 { ScanProgress(scan: s) } else { ProgressView().controlSize(.small) } } }
            if !p.musicFolders.isEmpty {
                LabeledContent("Found", value: "\(model.files.tracks.count.formatted()) songs, \(model.files.albums.count.formatted()) albums")
                if model.unreadable > 0 { LabeledContent("Couldn't be read", value: model.unreadable == 1 ? "1 file" : "\(model.unreadable.formatted()) files") }
            }
        } header: { Text("Music folders") } footer: { note("Wave plays files where they are and never changes, moves or uploads them. It notices when you add or remove songs.") }
        ServerSettings()
        Section {
            Picker("Play first", selection: $model.prefs.sourceOrder) { ForEach(Preferences.SourceOrder.allCases, id: \.self) { Text($0 == .files ? mine : $0.rawValue).tag($0) } }.pickerStyle(.segmented)
            if p.sourceOrder == .best {
                Picker("When they're equal", selection: $model.prefs.sourceTie) { ForEach(Preferences.SourceSide.allCases, id: \.self) { Text($0 == .files ? mine : $0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Picker("Quality set in Tidal", selection: $model.prefs.tidalLimit) { ForEach(Preferences.TidalLimit.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            }
            if model.hasServer { Picker("On this Mac and the server", selection: $model.prefs.ownOrder) { ForEach(Preferences.OwnOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) }
        } header: { Text("When a song is in more than one place") } footer: { note(order) }
        Section {
            Toggle("Use my own copies for Tidal's songs", isOn: $model.prefs.swapsToFiles)
            Toggle("Use Tidal for my own songs", isOn: $model.prefs.swapsToTidal)
            Toggle("Match only the exact recording", isOn: $model.prefs.matchesStrictly)
        } header: { Text("Swapping") } footer: { note("Using Tidal for your own songs also covers ones that are missing, out of reach or won't play. It sends the song's title and artist, or its recording ID, to Tidal's search. Exact matching needs that ID in the file's tags. Without it, Wave compares title, artist and length.") }
        Section("Library") {
            Toggle("Show my own songs with my Tidal library", isOn: $model.prefs.mixesFiles)
            Toggle("Show songs I have in several places once", isOn: $model.prefs.hidesCopies).disabled(!p.mixesFiles)
            Toggle("Mark my own songs in lists", isOn: $model.prefs.rowSource)
            LabeledContent("Skip files shorter than") { HStack { Slider(value: Binding { p.shortestFile } set: { model.prefs.shortestFile = ($0 / 5).rounded() * 5 }, in: 0...120).frame(width: 200).accessibilityLabel("Skip files shorter than"); Text(p.shortestFile == 0 ? "Off" : "\(Int(p.shortestFile)) s").monospacedDigit().foregroundStyle(.secondary).frame(width: 76, alignment: .trailing) } }
        }
    }
    private var mine: String { model.hasServer ? "My music" : "My files" }
    private var order: String {
        switch model.prefs.sourceOrder {
        case .best: "Compares high resolution, lossless, good and low quality. Set Tidal's quality to match the streaming quality in the Tidal app, so Wave doesn't expect more than you'd get."
        case .files: "Your own copy plays whenever there is one, even if Tidal's version is better."
        case .tidal: "Tidal plays whenever it has the song. Your own copy is used when it doesn't or can't."
        }
    }
    private func note(_ t: String) -> some View { Text(t).frame(maxWidth: .infinity, alignment: .leading) }
}

/// Tells macOS about files that are playing, so the play keys work. Only on when songs may show in the Dynamic Island.
@MainActor final class NowPlaying {
    private var isOn = false, shown: (id: String, playing: Bool, at: Date)?
    var run: (Preferences.HotKeyAction) -> Void = { _ in }
    var seek: (TimeInterval) -> Void = { _ in }
    func follow(_ p: Player, isOn on: Bool) {
        let center = MPNowPlayingInfoCenter.default()
        guard on, let t = p.current else { if isOn { isOn = false; shown = nil; center.nowPlayingInfo = nil; center.playbackState = .stopped; commands(false) }; return }
        if !isOn { isOn = true; commands(true) }
        let at = p.position(at: .now), start = Date.now - at
        if let s = shown, s.id == t.id, s.playing == p.isPlaying, !p.isPlaying || abs(s.at.timeIntervalSince(start)) < 1.5 { return }
        let isNew = shown?.id != t.id; shown = (t.id, p.isPlaying, start)
        var info = isNew ? [:] : center.nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = t.title; info[MPMediaItemPropertyArtist] = t.artist; info[MPMediaItemPropertyAlbumTitle] = t.album
        info[MPMediaItemPropertyPlaybackDuration] = p.duration; info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = at; info[MPNowPlayingInfoPropertyPlaybackRate] = p.isPlaying ? 1.0 : 0.0
        center.nowPlayingInfo = info; center.playbackState = p.isPlaying ? .playing : .paused
        if isNew { Task { [weak self] in
            guard let c = await CoverImage.load(t.artwork, .big), self?.shown?.id == t.id else { return }
            center.nowPlayingInfo?[MPMediaItemPropertyArtwork] = Self.artwork(c)
        } }
    }
    /// Asked for on another thread, so it can't belong to the main one.
    private nonisolated static func artwork(_ c: CGImage) -> MPMediaItemArtwork { let size = CGSize(width: c.width, height: c.height); return MPMediaItemArtwork(boundsSize: size) { _ in NSImage(cgImage: c, size: size) } }
    private func commands(_ on: Bool) {
        let c = MPRemoteCommandCenter.shared(), all: [(MPRemoteCommand, Preferences.HotKeyAction)] = [(c.playCommand, .playPause), (c.pauseCommand, .playPause), (c.togglePlayPauseCommand, .playPause), (c.nextTrackCommand, .next), (c.previousTrackCommand, .previous)]
        for (command, action) in all { command.removeTarget(nil); if on { command.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.run(action) }; return .success } } }
        c.changePlaybackPositionCommand.removeTarget(nil)
        if on { c.changePlaybackPositionCommand.addTarget { [weak self] e in guard let to = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }; MainActor.assumeIsolated { self?.seek(to) }; return .success } }
    }
}
