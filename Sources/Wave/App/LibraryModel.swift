import SwiftUI
import WaveCore

enum Account: Equatable { case restoring, notSetUp, signedOut, connecting, signedIn, failed(String) }
struct Contents { var tracks: [Track] = [], albums: [WaveCore.Collection] = [], artist: Artist?, isLoading = true, error: String? }
struct Notice: Identifiable { let id = UUID(); var text: String; var action: String?; var run: () -> Void = {} }
enum PlaylistPrompt: Equatable { case create([Track]), rename(WaveCore.Collection), delete(WaveCore.Collection) }

extension AppModel {
    static func clientID() -> String? {
        struct Config: Decodable { var tidalClientID: String }
        guard let url = Bundle.main.url(forResource: "Config.local", withExtension: "json"), let data = try? Data(contentsOf: url),
              let id = (try? JSONDecoder().decode(Config.self, from: data))?.tidalClientID.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty, !id.contains(" ") else { return nil } // The example file's "your client ID" has spaces; real ones don't.
        return id
    }

    // MARK: Account
    func restoreAccount() async {
        guard let auth else { if !isSample { account = .notSetUp }; return }
        if let saved = Self.savedLibrary() { library = saved.library; likedReleases = saved.releases; account = .signedIn } // Shown while the real one loads.
        if await auth.isSignedIn { account = .signedIn; loadLibrary() } else { account = .signedOut; library = Library(); Self.forgetSaved() }
    }
    func connectLibrary() {
        guard let auth, account != .connecting else { return }
        account = .connecting
        Task {
            do { try await auth.signIn { [signInWindow] in try await signInWindow($0) }; account = .signedIn; loadLibrary() }
            catch TidalAuthError.cancelled { account = .signedOut }
            catch { account = .failed(error.localizedDescription) }
        }
    }
    func disconnectLibrary() {
        libraryTask?.cancel(); isLoadingLibrary = false; library = Library(); likedReleases = [:]; contents = [:]; found = nil; path = []; account = .signedOut; Self.forgetSaved()
        Task { await auth?.signOut(); await api?.forgetAccount() }
    }
    /// Shows a problem, and returns to the connect screen if the sign-in ended.
    func report(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        if error as? TidalAuthError == .signedOut { account = .signedOut; library = Library(); contents = [:] }
        notice = Notice(text: Self.explain(error))
    }
    static func explain(_ error: Error) -> String {
        switch error {
        case let e as URLError where e.code == .notConnectedToInternet: "You're offline."
        case is URLError: "Couldn't reach Tidal. Check your connection and try again."
        case is DecodingError: "Tidal sent something Wave doesn't understand."
        default: error.localizedDescription
        }
    }

    // MARK: Library
    func loadLibrary() {
        guard let api else { return }
        libraryTask?.cancel(); isLoadingLibrary = true
        libraryTask = Task {
            var fresh = Library(), failure: Error?
            let edits = libraryEdits, first = library.isEmpty // Fill in page by page the first time. A refresh swaps in at the end instead of flickering.
            @MainActor func step(_ work: @MainActor () async throws -> Void) async { do { try await work() } catch { failure = failure ?? error } }
            await step {
                let own = try await api.ownPlaylists(), sink = Box<WaveCore.Collection>()
                try await api.savedPlaylists { await sink.add($0) }
                fresh.playlists = sink.items.map { p in own.first { $0.id == p.id } ?? p }
                fresh.playlists += own.filter { o in !sink.items.contains { $0.id == o.id } }
                if first { let made = library.playlists.filter { p in !fresh.playlists.contains { $0.id == p.id } }; library.playlists = made + fresh.playlists }
            }
            await step { fresh.mixes = try await api.mixes(); if first { library.mixes = fresh.mixes } }
            await step { let s = Box<WaveCore.Collection>(); try await api.savedAlbums { new in await s.add(new); if first { await self.show { l in l.albums = l.albums.merging(new) } } }; fresh.albums = [].merging(s.items) }
            await step { let s = Box<Artist>(); try await api.savedArtists { new in await s.add(new); if first { await self.show { l in l.artists = l.artists.merging(new) } } }; fresh.artists = [].merging(s.items) }
            await step { let s = Box<Track>(); try await api.savedTracks { new in await s.add(new); await self.note(new); if first { await self.show { l in l.tracks = l.tracks.merging(new) } } }; fresh.tracks = [].merging(s.items) }
            guard !Task.isCancelled else { return }
            isLoadingLibrary = false
            // The first load already filled the pages in. A refresh must not undo an edit made while it ran.
            if let failure { report(failure) } else if !first, libraryEdits == edits { library = fresh }
            if failure == nil { save() }
        }
    }
    private func show(_ change: (inout Library) -> Void) { if !Task.isCancelled { change(&library) } }

    // MARK: A copy for the next launch, kept for a day
    private struct Saved: Codable { var date: Date, library: Library, releases: [String: Set<String>] }
    private nonisolated static let savedFile = URL.cachesDirectory.appending(path: "local.wave.player/library.json")
    private static func savedLibrary() -> Saved? {
        guard let s = try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: savedFile)), s.date > .now - 86_400, !s.library.isEmpty else { return nil }
        return s
    }
    static func forgetSaved() { try? FileManager.default.removeItem(at: savedFile) }
    private func save() {
        let s = Saved(date: .now, library: library, releases: likedReleases)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: Self.savedFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(s).write(to: Self.savedFile, options: .atomic)
        }
    }
    private func note(_ liked: [Track]) { if !Task.isCancelled { for t in liked { likedReleases[t.id, default: []].insert(t.libraryID) } } }

    // MARK: Pages
    static func key(_ c: WaveCore.Collection) -> String { "\(c.kind == .album ? "album" : "playlist")/\(c.id)" }
    func contents(of c: WaveCore.Collection) -> Contents {
        switch c.home {
        case .file, .server: return Contents(tracks: ownLibrary(c.id).tracks(in: c), isLoading: false)
        case .mine: return Contents(tracks: mine[c.id]?.tracks ?? [], isLoading: false)
        case .tidal: break
        }
        return contents[Self.key(c)] ?? (isSample ? sampleContents(c) : Contents())
    }
    private func sampleContents(_ c: WaveCore.Collection) -> Contents {
        Contents(tracks: SampleLibrary.tracks(in: c).enumerated().map { n, t in var t = t; t.entryID = "\(n)"; return t }, isLoading: false)
    }
    func load(_ c: WaveCore.Collection, again: Bool = false) async {
        guard !isSample, c.home == .tidal else { return }
        let key = Self.key(c)
        guard let api else { contents[key] = Contents(isLoading: false, error: TidalAuthError.signedOut.errorDescription); return }
        if let running = loads[key] { await running.value; return }
        if let have = contents[key], have.error == nil, !have.isLoading, !again { return }
        let task = Task {
            let sink = Box<Track>(), quiet = !(contents[key]?.tracks.isEmpty ?? true)
            if !quiet { contents[key] = Contents() }
            do {
                try await api.tracks(in: c) { new in
                    // Album songs carry their album, but fall back to this page's cover.
                    let new = new.map { t in var t = t; if t.artwork == .none { t.artwork = c.artwork }; return t }
                    await sink.add(new); if !quiet { await self.append(new, to: key) }
                }
                contents[key] = Contents(tracks: sink.items, isLoading: false)
            } catch {
                contents[key]?.isLoading = false; if !quiet { contents[key]?.error = Self.explain(error) }
                // Signing out clears every page, and one with nothing noted looks as if it's still loading.
                if error as? TidalAuthError == .signedOut { report(error); contents[key] = Contents(isLoading: false, error: Self.explain(error)) }
            }
        }
        loads[key] = task; await task.value; loads[key] = nil
    }
    private func append(_ t: [Track], to key: String) { contents[key]?.tracks += t }

    func contents(of a: Artist) -> Contents {
        if !a.isTidals { let own = ownLibrary(a.id); return Contents(tracks: own.tracks(by: a), albums: own.albums(by: a), artist: a, isLoading: false) }
        guard isSample else { return contents["artist/\(a.id)"] ?? Contents() }
        return Contents(tracks: library.tracks.filter { $0.artist == a.name }, albums: library.albums.filter { $0.subtitle == a.name }, artist: a, isLoading: false)
    }
    func load(_ a: Artist) async {
        guard !isSample, a.isTidals else { return }
        let key = "artist/\(a.id)"
        guard let api else { contents[key] = Contents(isLoading: false, error: TidalAuthError.signedOut.errorDescription); return }
        if let have = contents[key], have.error == nil, !have.isLoading { return }
        contents[key] = Contents()
        do {
            async let detail = api.artist(a.id), tracks = api.topTracks(of: a.id), albums = api.albums(of: a.id)
            contents[key] = try await Contents(tracks: tracks, albums: albums, artist: detail, isLoading: false)
        } catch { if error as? TidalAuthError == .signedOut { report(error) }; contents[key] = Contents(isLoading: false, error: Self.explain(error)) }
    }

    // MARK: Playing
    /// Starts as soon as the first songs arrive, then adds the rest. Shuffling needs the whole list first.
    func play(_ c: WaveCore.Collection, shuffled: Bool = false) {
        let turn = UUID(); playTurn = turn
        Task {
            let whole = shuffled || player.isShuffled
            let slow = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled, playTurn == turn { notice = Notice(text: "Getting \(c.title) ready…") } }
            let loading = Task { await load(c) }
            while !whole, contents(of: c).isLoading, contents(of: c).tracks.allSatisfy({ !canPlay($0) }), contents(of: c).error == nil, playTurn == turn { try? await Task.sleep(for: .milliseconds(25)) }
            if whole { await loading.value }
            slow.cancel()
            guard playTurn == turn else { return }
            let now = contents(of: c)
            guard now.error == nil, !now.tracks.isEmpty else { notice = Notice(text: now.error ?? "There's nothing to play here."); return }
            start(shuffled ? mixed(now.tracks) : now.tracks, inOrder: shuffled)
            guard now.isLoading else { return }
            await loading.value
            if playTurn == turn { engine.append(contents(of: c).tracks.dropFirst(now.tracks.count).filter { canPlay($0) }) }
        }
    }
    /// Clicking a song that's already on doesn't start it over.
    func pick(_ tracks: [Track], _ index: Int) {
        guard player.current?.id == tracks[index].id else { return play(tracks, from: index) }
        if !player.isPlaying { engine.play() }
    }
    func play(_ tracks: [Track], from index: Int = 0, keepingOrder: Bool = false) { playTurn = UUID(); start(tracks, index, inOrder: keepingOrder) }
    func playMixed(_ tracks: [Track]) { play(mixed(tracks), keepingOrder: true) }
    /// `inOrder` turns Tidal's own shuffle off, for lists that Wave has already put in order.
    private func start(_ tracks: [Track], _ index: Int = 0, inOrder: Bool = false) {
        let playable = tracks.filter { canPlay($0) }
        guard !playable.isEmpty, tracks.indices.contains(index), !(tracks.count > 1 && index > 0 && !canPlay(tracks[index])) else { notice = Notice(text: tracks.first?.isFile == true ? "This file isn't connected right now, and Tidal isn't set up to fill in." : tracks.first?.isOnServer == true ? "Your server can't play this right now, and Tidal isn't set up to fill in." : "Tidal can't stream this any more."); return }
        if inOrder, player.isShuffled { engine.toggleShuffle() }
        engine.enqueue(playable, at: .now, startingAt: tracks[..<index].count { canPlay($0) })
    }

    func openRadio(track: Track) { openRadio { try await $0.radio(track: track.id) } }
    func openRadio(artist: Artist) { openRadio { try await $0.radio(artist: artist.id) } }
    private func openRadio(_ find: @escaping (TidalAPI) async throws -> WaveCore.Collection?) {
        guard let api else { return }
        Task { do { if let r = try await find(api) { open(.collection(r)) } else { notice = Notice(text: "Tidal has no radio for this yet.") } } catch { report(error) } }
    }

    // MARK: Liking
    func isLiked(_ t: Track) -> Bool { t.isOnServer ? serverLikes.contains(String(t.id.dropFirst(7))) : t.isFile ? mine.likes.contains { $0.id == t.id } : library.tracks.contains { $0.id == t.id } }
    func toggleLike(_ t: Track) {
        if t.isOnServer { return likeOnServer(t) }
        if t.isFile {
            if isLiked(t) { mine.likes.removeAll { $0.id == t.id } } else { var t = t; t.entryID = nil; mine.likes.insert(t, at: 0) }
            return engine.refreshLike()
        }
        defer { engine.refreshLike() }
        let like = !isLiked(t), t = library.tracks.first { $0.id == t.id } ?? t
        var ids = like ? [t.id] : likedReleases[t.id] ?? [t.libraryID]
        if t.id == player.current?.id, engine.likesThroughPlayer { engine.toggleLike(); ids.remove(t.id); if like || ids.isEmpty { return } } else { setLiked(like, t) }
        Task { do { for id in ids { try await api?.setSaved(like, id, in: .tracks) }; likedReleases[t.id] = like ? [t.id] : nil } catch { setLiked(!like, t); report(error) } }
    }
    func setLiked(_ like: Bool, _ t: Track) {
        guard t.isTidals else { return }
        libraryEdits += 1
        library.tracks.removeAll { $0.id == t.id }
        if like { var t = t; t.entryID = nil; library.tracks.insert(t, at: 0) }
    }
    func isSaved(_ c: WaveCore.Collection) -> Bool { (c.kind == .album ? library.albums : library.playlists).contains { $0.id == c.id } }
    func toggleSaved(_ c: WaveCore.Collection) {
        let save = !isSaved(c), list: WritableKeyPath<Library, [WaveCore.Collection]> = c.kind == .album ? \.albums : \.playlists, before = library[keyPath: list]
        libraryEdits += 1
        if save { library[keyPath: list].insert(c, at: 0) } else { library[keyPath: list].removeAll { $0.id == c.id } }
        Task { do { try await api?.setSaved(save, c.id, in: c.kind == .album ? .albums : .playlists) } catch { library[keyPath: list] = before; report(error) } }
    }

    // MARK: Playlists
    var editablePlaylists: [WaveCore.Collection] { all.playlists.filter(\.isEditable) }
    func createPlaylist(named name: String, adding tracks: [Track]) {
        Task {
            do {
                guard let api, let p = try await api.createPlaylist(named: name) else { return }
                libraryEdits += 1; library.playlists.insert(p, at: 0)
                if tracks.isEmpty { root = .collection(p) } else { add(tracks, to: p) }
            } catch { report(error) }
        }
    }
    func add(_ tracks: [Track], to p: WaveCore.Collection, allowDuplicates: Bool = false) {
        if p.home == .mine { return addToOwn(tracks, p, allowDuplicates: allowDuplicates) }
        Task {
            do {
                // Tidal's playlists only hold Tidal's songs, so files go in as their match there.
                var ids: [String] = [], missing = 0
                for t in tracks { if let m = await finder.tidalTrack(for: t) ?? nil { ids.append(m.id) } else { missing += 1 } }
                guard !ids.isEmpty else { notice = Notice(text: missing == 1 ? "Tidal doesn't have this song. Use a playlist on this Mac instead." : "Tidal doesn't have these songs. Use a playlist on this Mac instead."); return }
                try await api?.add(ids, toPlaylist: p.id, allowDuplicates: allowDuplicates)
                notice = Notice(text: missing == 0 ? "Added to \(p.title)." : "Added to \(p.title), except \(missing) that Tidal doesn't have."); contents[Self.key(p)] = nil; await load(p)
            } catch TidalAPIError.duplicate {
                notice = Notice(text: "Already in \(p.title).", action: "Add Anyway") { self.add(tracks, to: p, allowDuplicates: true) }
            } catch { report(error) }
        }
    }
    func rename(_ p: WaveCore.Collection, to name: String) {
        Task {
            do {
                var new = p; new.title = name
                if p.home == .mine { mine[p.id]?.name = name } else {
                    try await api?.renamePlaylist(p.id, to: name)
                    libraryEdits += 1; library.playlists = library.playlists.map { $0.id == p.id ? new : $0 }
                }
                path = path.map { $0.collectionID == p.id ? .collection(new) : $0 }
                if root.collectionID == p.id { let keep = path; root = .collection(new); path = keep }
            } catch { report(error) }
        }
    }
    func delete(_ p: WaveCore.Collection) {
        Task {
            do {
                if p.home == .mine { mine[p.id] = nil } else { try await api?.deletePlaylist(p.id); libraryEdits += 1 }
                library.playlists.removeAll { $0.id == p.id }; contents[Self.key(p)] = nil; path.removeAll { $0.collectionID == p.id }
                if root.collectionID == p.id { root = .playlists }
            } catch { report(error) }
        }
    }
    func remove(_ t: Track, from p: WaveCore.Collection) {
        change(p) { $0.removeAll { $0.entryID == t.entryID } } save: { try await $0.remove(t, fromPlaylist: p.id) }
    }
    func move(entry: String, onto target: Track, in p: WaveCore.Collection) {
        let now = contents(of: p).tracks
        guard let from = now.firstIndex(where: { $0.entryID == entry }), let to = now.firstIndex(where: { $0.entryID == target.entryID }), from != to else { return }
        let song = now[from]
        // Dropping lands the song where the target is, so moving down means going in front of the one after it.
        let next = from < to ? (to + 1 < now.count ? now[to + 1] : nil) : now[to]
        change(p) { $0.remove(at: from); $0.insert(song, at: to) } save: { try await $0.move(song, before: next, inPlaylist: p.id) }
    }
    /// Applies an edit at once, and puts the list back if Tidal refuses it.
    private func change(_ p: WaveCore.Collection, _ edit: (inout [Track]) -> Void, save: @escaping (TidalAPI) async throws -> Void) {
        if p.home == .mine { if var t = mine[p.id]?.tracks { edit(&t); mine[p.id]?.tracks = t }; return }
        let key = Self.key(p)
        var c = contents(of: p)
        guard !c.isLoading else { return }
        let before = c.tracks
        edit(&c.tracks); contents[key] = c
        guard let api else { return }
        Task { do { try await save(api) } catch { contents[key]?.tracks = before; report(error) } }
    }

    // MARK: Search
    func search() async {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { found = nil; suggestions = []; searchError = nil; return }
        if isSample {
            func hit(_ s: String) -> Bool { s.localizedCaseInsensitiveContains(q) }
            found = SearchResults(tracks: library.tracks.filter { hit($0.title) || hit($0.artist) }, albums: library.albums.filter { hit($0.title) || hit($0.subtitle) }, artists: library.artists.filter { hit($0.name) }, playlists: library.playlists.filter { hit($0.title) })
            return
        }
        guard let api else { return }
        do {
            try await Task.sleep(for: .milliseconds(280)) // Wait for a pause in typing.
            async let hints = api.suggestions(q), results = api.search(q)
            let r = try await results; try Task.checkCancellation()
            found = r; searchError = nil
            suggestions = ((try? await hints) ?? []).filter { $0.localizedCaseInsensitiveCompare(q) != .orderedSame }
        } catch { if !Task.isCancelled { searchError = Self.explain(error); if error as? TidalAuthError == .signedOut { report(error) } } }
    }

    // MARK: Recently played, kept on this Mac only
    func remember(_ t: Track) {
        guard !isSample, !t.title.isEmpty, recent.first?.id != t.id else { return }
        recent.removeAll { $0.id == t.id }; recent.insert(t, at: 0); recent = Array(recent.prefix(60))
        UserDefaults.standard.set(try? JSONEncoder().encode(recent), forKey: "recent")
    }
    func clearRecent() { recent = []; if !isSample { UserDefaults.standard.removeObject(forKey: "recent") } }
    static func savedRecent() -> [Track] { UserDefaults.standard.data(forKey: "recent").flatMap { try? JSONDecoder().decode([Track].self, from: $0) } ?? [] }
    var recentAlbums: [WaveCore.Collection] {
        if isSample { return library.albums.reversed() }
        var seen = Set<String>()
        return recent.compactMap { t in album(of: t).flatMap { seen.insert($0.id).inserted ? $0 : nil } }
    }
    func album(of t: Track) -> WaveCore.Collection? {
        guard let id = t.albumID, !t.album.isEmpty || isSample else { return nil }
        return library.albums.first { $0.id == id } ?? (t.isTidals ? nil : ownLibrary(t.id).albums.first { $0.id == id }) ?? (isSample ? nil : WaveCore.Collection(id: id, kind: .album, title: t.album, subtitle: t.artist, artwork: t.artwork))
    }
    func artist(of t: Track) -> Artist? {
        guard let id = t.artistID else { return nil }
        return library.artists.first { $0.id == id } ?? (t.isTidals ? nil : ownLibrary(t.id).artists.first { $0.id == id }) ?? (isSample ? nil : Artist(id: id, name: t.artist.components(separatedBy: ", ")[0]))
    }
}
/// Collects pages on the main actor.
@MainActor final class Box<T: Sendable> { var items: [T] = []; func add(_ new: [T]) { items += new } }
