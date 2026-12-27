import AppKit
import Network
import SwiftUI
import WaveCore

/// How things stand with the person's server.
enum ServerState: Equatable {
    case off, reading(Int), on
    /// Out of reach for now. Wave keeps trying.
    case away(String)
    /// The login no longer works, so trying again would be pointless.
    case refused(String)
    var problem: String? { switch self { case .away(let t), .refused(let t): t; default: nil } }
}

/// A Navidrome server, whose songs play like files do.
extension AppModel {
    var hasServer: Bool { serverLogin != nil }
    /// Shows what was there last time, then keeps up with the server for as long as Wave is open.
    func startServer() async {
        guard let login = isSample ? sampleServer : await Task.detached(operation: { ServerKeychain().load() }).value else { return }
        serverLogin = login
        if let saved = await musicServer.saved(for: login) { await useServer(saved, isAway: false) }
        serverPath.pathUpdateHandler = { [weak self] p in guard p.status == .satisfied else { return }; Task { @MainActor in if let self, case .away = self.serverState { self.refreshServer() } } }
        serverPath.start(queue: .global(qos: .utility))
        refreshServer()
    }
    /// `--server http://name:password@localhost:4533`, for design work with a test server.
    private var sampleServer: ServerLogin? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--server"), args.indices.contains(i + 1), var c = URLComponents(string: args[i + 1]) else { return nil }
        let user = c.user ?? "", password = c.password ?? ""; c.user = nil; c.password = nil
        return try? ServerLogin(address: c.string ?? "", user: user, password: password)
    }
    func connectServer(_ typed: ServerLogin) async throws {
        let login = try await musicServer.check(typed)
        if !isSample { try ServerKeychain().save(login) }
        serverTask?.cancel(); await useServer(.init(), isAway: false)
        serverLogin = login; refreshServer()
    }
    func disconnectServer() {
        serverTask?.cancel(); serverLogin = nil; serverState = .off
        if !isSample { try? ServerKeychain().save(nil) }
        if root == .server { root = .home; path = [] }
        Task { await musicServer.forget(); await useServer(.init(), isAway: false) }
    }
    /// Asks right away, and then every so often. A server that's out of reach is asked again sooner.
    func refreshServer() {
        guard let login = serverLogin else { return }
        serverTask?.cancel()
        serverTask = Task {
            while !Task.isCancelled {
                await syncServer(login)
                if case .refused = serverState { return }
                let away = if case .away = serverState { true } else { false }
                try? await Task.sleep(for: .seconds(away ? 60 : 900), tolerance: .seconds(15))
            }
        }
    }
    private func syncServer(_ login: ServerLogin) async {
        let old = serverMusic
        if old.songs.isEmpty { serverState = .reading(0) }
        do {
            let new = try await musicServer.sync(login, since: old.songs.isEmpty ? nil : old) { n in
                await MainActor.run { [weak self] in if let self, !Task.isCancelled, case .reading = self.serverState { self.serverState = .reading(n) } }
            }
            guard !Task.isCancelled else { return }
            if new.songs == old.songs, new.lists == old.lists, new.owner == old.owner, !isServerAway { serverMusic = new; if serverLikes != new.likes { serverLikes = new.likes; engine.refreshLike() } }
            else { await useServer(new, isAway: false) }
            guard !Task.isCancelled else { return }
            serverState = .on
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            let e = error as? ServerError, why = error.localizedDescription
            serverState = e?.isTemporary == false ? .refused(why) : .away(why)
            if !isServerAway { await useServer(serverMusic, isAway: true) }
        }
    }
    /// A song didn't play. If the server is gone, the rest of the queue shouldn't wait for it.
    func checkServer() {
        guard let login = serverLogin, serverCheck == nil else { return }
        serverCheck = Task {
            defer { serverCheck = nil }
            do { _ = try await musicServer.check(login) } catch { if !Task.isCancelled { refreshServer() } }
        }
    }
    private func useServer(_ m: ServerMusic, isAway: Bool) async {
        serverMusic = m; isServerAway = isAway
        let made = await Self.library(m, isAway)
        guard serverMusic == m, isServerAway == isAway else { return }
        if let l = serverLogin { finder.stream = { l.stream($0.id) }; ImageStore.shared.server = { id, pixels in l.cover(id, size: pixels) } } else { finder.stream = nil; ImageStore.shared.server = nil }
        finder.server = made; server = made; serverLikes = m.likes; await sortOwn(); engine.sourcesChanged()
    }
    @concurrent private static func library(_ m: ServerMusic, _ isAway: Bool) async -> FileLibrary { FileLibrary(m, isAway: isAway) }
    /// Works out which of the server's songs are also files here, away from the main thread.
    func sortOwn() async {
        let (a, b, strictly) = (server, files, prefs.matchesStrictly), key = "\(serverVersion) \(filesVersion)"
        let extras = await Self.extras(a, b, strictly)
        if key == "\(serverVersion) \(filesVersion)" { serverExtras = extras }
    }
    @concurrent private static func extras(_ server: FileLibrary, _ files: FileLibrary, _ strictly: Bool) async -> SearchResults { server.leavingOut(files, strictly: strictly) }

    /// The server's copy of a song, whether it is one or only has the same recording.
    func serverSong(for t: Track) -> MusicFile? { server.file(t) ?? finder.onServer(like: t).flatMap(server.file) }
    /// The files or the server's songs, whichever something belongs to.
    func ownLibrary(_ id: String) -> FileLibrary { id.hasPrefix("server") ? server : files }
    func likeOnServer(_ t: Track) {
        guard let login = serverLogin, let id = server.file(t)?.remote?.id else { return }
        let on = !serverLikes.contains(id)
        func set(_ on: Bool) { if on { serverLikes.insert(id); serverMusic.likes.insert(id) } else { serverLikes.remove(id); serverMusic.likes.remove(id) }; engine.refreshLike() }
        set(on)
        Task { do { try await musicServer.like(id, on, login) } catch { set(!on); notice = Notice(text: error.localizedDescription) } }
    }
    /// Remembers which song the server is playing, so the server can count it once it has been heard.
    func followServerPlay(_ s: PlayerSnapshot) {
        guard let t = s.current else { return }
        if let u = engine.file { if !u.isFileURL { fromServer = serverSong(for: t)?.remote.map { (t.id, $0.id) } } else { fromServer = nil } } else if fromServer?.track != t.id { fromServer = nil }
    }
    func countOnServer(_ p: Play) {
        guard prefs.countsOnServer, p.isScrobble, let login = serverLogin, let f = fromServer, f.track == p.track.id else { return }
        Task { try? await musicServer.played(f.song, at: p.date, login) }
    }
}

/// Connecting to a server, and how it's going.
struct ServerSettings: View {
    enum Way: String, CaseIterable { case password = "Password", key = "API key" }
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var way = Way.password
    @State private var user = ""
    @State private var secret = ""
    @State private var isBusy = false
    @State private var problem: String?
    var body: some View {
        @Bindable var model = model
        if let login = model.serverLogin {
            Section {
                LabeledContent("Server", value: login.name)
                if !login.user.isEmpty { LabeledContent("User", value: login.user) }
                LabeledContent("Found", value: "\(model.server.tracks.count.formatted()) songs, \(model.server.albums.count.formatted()) albums")
                Toggle("Count what I play on the server", isOn: $model.prefs.countsOnServer)
                if let p = model.serverState.problem { Text(p).foregroundStyle(.secondary) }
                HStack {
                    Button("Refresh") { model.refreshServer() }.disabled({ if case .reading = model.serverState { true } else { false } }())
                    Button("Disconnect") { model.disconnectServer() }
                    Spacer(); ServerProgress()
                }
            } header: { Text("Music server") } footer: { note("New songs and playlists on the server show up within 15 minutes, or when you press Refresh. If the server passes your plays on to Last.fm, turn off either that or Last.fm in Wave, so songs don't count twice.") }
        } else {
            Section {
                TextField("Address", text: $address, prompt: Text("https://music.example.com or 192.168.1.20:4533"))
                Picker("Sign in with", selection: $way) { ForEach(Way.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                if way == .password { TextField("Username", text: $user) }
                SecureField(way.rawValue, text: $secret)
                HStack { Button("Connect") { connect() }.disabled(isBusy || address.isEmpty || secret.isEmpty || way == .password && user.isEmpty); if isBusy { ProgressView().controlSize(.small) } }
                if let problem { Text(problem).foregroundStyle(.secondary) }
            } header: { Text("Music server") } footer: { note("Plays the music on your Navidrome server. In Navidrome 0.65 or newer you can make an API key in the user menu, under Players & API keys. Wave keeps your login in your Mac's Keychain and sends it only to your server. It never keeps the password itself.") }
        }
    }
    private func connect() {
        isBusy = true; problem = nil
        Task {
            do {
                let key = secret.trimmingCharacters(in: .whitespacesAndNewlines)
                try await model.connectServer(way == .key ? ServerLogin(address: address, key: key) : ServerLogin(address: address, user: user.trimmingCharacters(in: .whitespaces), password: secret))
                secret = ""
            } catch { problem = error.localizedDescription }
            isBusy = false
        }
    }
    private func note(_ t: String) -> some View { Text(t).frame(maxWidth: .infinity, alignment: .leading) }
}
struct ServerProgress: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if case .reading(let n) = model.serverState { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(n == 0 ? "Asking the server…" : "\(n.formatted()) songs so far").font(.ui(size: 12)).monospacedDigit().foregroundStyle(Color.inkSoft) } }
    }
}
