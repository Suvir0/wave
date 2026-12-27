import AppKit
import Foundation

/// Plays through the official Tidal app, launched hidden with a local-only control port.
@MainActor
public final class TidalAppEngine: PlaybackEngine {
    public static let bundleID = "com.tidal.desktop"
    public var onSnapshot: ((PlayerSnapshot) -> Void)?
    public var onStatus: ((EngineStatus) -> Void)?
    public var onFailure: ((String) -> Void)?
    public var isLiked: (Track) -> Bool = { _ in false }
    private var state = PlayerSnapshot()
    private var guess = Guess()
    /// Keeps Tidal from drawing its progress bar while its window isn't in front.
    public var rests = true { didSet { if rests != oldValue { rest() } } }
    private func rest() { if socket != nil { evaluate(Bridge.rest(rests && running?.isActive != true)) } }
    public func quitPlayer() { running?.terminate() }
    public var inIsland = false
    private let islandKey = "tidalOutOfIslandPID"
    /// Remembered by process, so a Tidal that was opened some other way isn't mistaken for one Wave set up.
    public var islandNeedsRestart: Bool {
        guard let running else { return false }
        return (UserDefaults.standard.integer(forKey: islandKey) == Int(running.processIdentifier)) == inIsland
    }
    /// Tidal reports every song to macOS, and drawing it in the Dynamic Island can slow the whole Mac. These switches stop the reports.
    nonisolated static func arguments(port: Int, inIsland: Bool) -> [String] {
        ["--remote-debugging-port=\(port)", "--remote-debugging-address=127.0.0.1"] + (inIsland ? [] : ["--disable-features=HardwareMediaKeyHandling,MediaSessionService"])
    }
    private var windowWatchers: [Task<Void, Never>] = []
    private final class Wants { var playing = true }
    private let wants = Wants()
    private var known: [String: Track] = TidalAppEngine.savedQueue()
    private var status: EngineStatus? { didSet { if let status, status != oldValue { onStatus?(status) } } }
    private var socket: URLSessionWebSocketTask?
    private var reader: Task<Void, Never>?
    private var messageID = 0
    private let session = URLSession(configuration: .ephemeral)
    private let portKey = "tidalPort"

    public init() {}

    private var running: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first }

    public func start() async {
        status = .connecting
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { status = .notInstalled; return }
        let saved = UserDefaults.standard.integer(forKey: portKey)
        if running != nil {
            if saved > 0, let url = await page(port: saved) { await connect(url) } else { status = .needsRestart }
            return
        }
        await launch(app)
    }

    /// Only called after the person agrees, since it stops whatever Tidal is playing.
    public func restartTidal() async {
        status = .connecting
        running?.terminate()
        for _ in 0..<40 where running != nil { try? await Task.sleep(for: .milliseconds(250)) }
        if running != nil { status = .failed("Tidal didn't quit. Close it, then try again."); return }
        await start()
    }

    private func launch(_ app: URL) async {
        guard let port = Self.freePort() else { status = .failed("Couldn't find a free local port."); return }
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = Self.arguments(port: port, inIsland: inIsland)
        config.activates = false; config.hides = true; config.addsToRecentItems = false
        let hidesFromIsland = !inIsland
        do {
            let opened = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
            UserDefaults.standard.set(hidesFromIsland ? Int(opened.processIdentifier) : 0, forKey: islandKey)
        }
        catch { status = .failed("Tidal couldn't be opened."); return }
        UserDefaults.standard.set(port, forKey: portKey)
        for _ in 0..<60 {
            if let url = await page(port: port) { await connect(url); return }
            try? await Task.sleep(for: .milliseconds(500))
        }
        status = .failed("Tidal opened, but Wave couldn't connect to it.")
    }

    nonisolated static func freePort() -> Int? {
        let fd = socket_(); guard fd >= 0 else { return nil }; defer { close(fd) }
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) == 0 && getsockname(fd, $0, &len) == 0 } }
        return ok ? Int(UInt16(bigEndian: a.sin_port)) : nil
    }
    private nonisolated static func socket_() -> Int32 { Darwin.socket(AF_INET, SOCK_STREAM, 0) }

    nonisolated static func isTidal(_ page: String) -> Bool {
        guard let host = URL(string: page)?.host()?.lowercased() else { return false }
        return host == "tidal.com" || host.hasSuffix(".tidal.com")
    }
    private struct Target: Decodable { var type: String, url: String, webSocketDebuggerUrl: String? }
    /// The control address of Tidal's own page. Anything else on the port is ignored.
    private func page(port: Int) async -> URL? {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/json")!); request.timeoutInterval = 2
        guard let (data, _) = try? await session.data(for: request), let targets = try? JSONDecoder().decode([Target].self, from: data) else { return nil }
        return targets.first { $0.type == "page" && Self.isTidal($0.url) }?.webSocketDebuggerUrl.flatMap(URL.init)
    }

    private func connect(_ url: URL) async {
        reader?.cancel(); socket?.cancel()
        let ws = session.webSocketTask(with: url); ws.maximumMessageSize = 32 << 20
        socket = ws; ws.resume()
        send("Runtime.enable")
        send("Page.enable")
        send("Runtime.addBinding", ["name": Bridge.binding])
        send("Page.addScriptToEvaluateOnNewDocument", ["source": Bridge.script])
        evaluate(Bridge.script)
        // Tidal can show its window even when asked to open hidden, and then spends half a core drawing it.
        if running?.isActive == false { running?.hide() }
        rest()
        watchWindow()
        reader = Task { [weak self] in
            while !Task.isCancelled {
                guard let message = try? await ws.receive() else { break }
                if case .string(let text) = message { self?.receive(text) }
            }
            if !Task.isCancelled { self?.lostConnection() }
        }
        // The bridge reports as soon as it finds Tidal's player. If it never does, say so instead of connecting forever.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard let self, socket === ws, status == .connecting else { return }
            status = .failed("Wave can't find Tidal's player. If Tidal was just updated, Wave may need an update too.")
        }
    }
    private func watchWindow() {
        guard windowWatchers.isEmpty else { return }
        for name in [NSWorkspace.didHideApplicationNotification, NSWorkspace.didDeactivateApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            windowWatchers.append(Task { [weak self] in
                let ids = NSWorkspace.shared.notificationCenter.notifications(named: name)
                    .map { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier }
                for await id in ids where id == Self.bundleID { self?.rest() }
            })
        }
    }
    private func lostConnection() {
        let at = state.position(at: .now)
        state.isPlaying = false; state.position = at; state.positionDate = .now; guess = Guess(); onSnapshot?(state)
        status = .failed("Tidal closed. Reopen it to keep listening.")
    }
    private func receive(_ text: String) {
        guard let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
        // Tidal may still be loading when Wave connects, or reload later. Either way the page starts without the bridge.
        if root["method"] as? String == "Page.loadEventFired" { evaluate(Bridge.script); rest(); return }
        guard root["method"] as? String == "Runtime.bindingCalled",
              let params = root["params"] as? [String: Any], params["name"] as? String == Bridge.binding, let payload = params["payload"] as? String,
              let signedIn = try? BridgeDecoder.apply(Data(payload.utf8), to: &state, known: known) as Bool?? else { return }
        if let signedIn { status = signedIn ? .ready : .signedOut }
        if payload.hasPrefix(#"{"type":"failed""#) { guess = Guess(); onFailure?("Tidal couldn't load this song.") }
        publish()
    }

    // MARK: Showing a click right away
    private func publish() { onSnapshot?(guess.over(state, at: .now)) }
    /// Shows `change` at once, and keeps showing it until Tidal reports the same or a few seconds pass.
    private func expect(_ what: Guess.Part, for seconds: Double = 6, _ change: @escaping (inout PlayerSnapshot) -> Void, until done: @escaping (PlayerSnapshot) -> Bool) {
        guess.expect(what, until: .now + seconds, change, done: done); publish()
        Task { [weak self] in try? await Task.sleep(for: .seconds(seconds + 0.05)); self?.publish() }
    }
    private func expectSong(_ queue: [QueueItem], _ index: Int) {
        guard queue.indices.contains(index) else { return }
        let track = queue[index].track, liked = isLiked(track)
        guess.drop(.position); guess.drop(.playing); wants.playing = true
        let wants = wants
        expect(.song, for: 9) { s in
            s.queue = queue; s.currentIndex = index; s.isPlaying = wants.playing; s.duration = track.duration; s.isLiked = liked
            s.position = 0; s.positionDate = .distantFuture // Holds at zero until sound starts.
        } until: { $0.current?.id == track.id && $0.isPlaying == wants.playing }
    }
    private var shown: PlayerSnapshot { var g = guess; return g.over(state, at: .now) }

    private nonisolated static let queueFile = URL.cachesDirectory.appending(path: "local.wave.player/queue.json")
    private static func savedQueue() -> [String: Track] {
        let tracks = (try? JSONDecoder().decode([Track].self, from: Data(contentsOf: queueFile))) ?? []
        return Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    private func learn(_ tracks: [Track]) {
        for t in tracks { known[t.id] = t }
        let keep = tracks
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: Self.queueFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(keep).write(to: Self.queueFile, options: .atomic)
        }
    }
    private func send(_ method: String, _ params: [String: Any] = [:]) {
        messageID += 1
        guard let data = try? JSONSerialization.data(withJSONObject: ["id": messageID, "method": method, "params": params]) else { return }
        socket?.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }
    private func evaluate(_ js: String) { send("Runtime.evaluate", ["expression": js]) }
    private func run(_ name: String, _ argument: Any = NSNull()) {
        guard let data = try? JSONSerialization.data(withJSONObject: [argument]) else { return }
        evaluate("window.__wave&&__wave.run('\(name)',\(String(decoding: data, as: UTF8.self))[0])")
    }

    public func stop() { reader?.cancel(); socket?.cancel(with: .goingAway, reason: nil) }
    /// Brings Tidal's window forward, for signing in.
    public func showTidal() { running?.unhide(); running?.activate() }

    private func playable(_ tracks: [Track]) -> [Track] { tracks.filter { Int($0.id) != nil } }
    public func enqueue(_ tracks: [Track], at position: QueuePosition, startingAt index: Int) {
        let tracks = playable(tracks); guard tracks.indices.contains(index) else { return }
        learn(position == .now ? tracks : shown.queue.map(\.track) + tracks)
        run("enqueue", ["ids": tracks.map(\.id), "position": position.rawValue, "index": index])
        if position == .now { expectSong(tracks.enumerated().map { QueueItem(id: "new\($0.offset)", track: $0.element) }, index) }
    }
    public func append(_ tracks: [Track]) {
        let tracks = playable(tracks); guard !tracks.isEmpty else { return }
        learn(shown.queue.map(\.track) + tracks); run("append", tracks.map(\.id))
    }
    public func play() { setPlaying(true) }
    public func pause() { setPlaying(false) }
    private func setPlaying(_ on: Bool) {
        let at = shown.position(at: .now), now = Date.now
        wants.playing = on; run(on ? "play" : "pause")
        expect(.playing, for: 3) { $0.position = at; $0.positionDate = now; $0.isPlaying = on } until: { $0.isPlaying == on }
    }
    public func next() {
        let s = shown
        if s.currentIndex + 1 < s.queue.count { jump(to: s.currentIndex + 1) } else { run("next") }
    }
    public func previous() { run("previous") } // Tidal decides between restarting the song and going back.
    public func seek(to seconds: TimeInterval) {
        let to = min(max(0, seconds), max(0, shown.duration - 0.5)), asked = Date.now
        run("seek", to)
        expect(.position, for: 2) { $0.position = to; $0.positionDate = asked } until: { $0.positionDate >= asked && abs($0.position - to) < 3 }
    }
    public func jump(to index: Int) {
        let queue = shown.queue; guard queue.indices.contains(index) else { return }
        run("jump", ["index": index, "id": queue[index].track.id]); expectSong(queue, index)
    }
    public func move(from source: Int, to destination: Int) { run("move", [source, destination]) }
    public func remove(_ item: QueueItem) { run("remove", item.id) }
    public func keepOnlyCurrent() { run("trim") }
    public func setVolume(_ value: Double) {
        let v = (min(max(0, value), 1) * 100).rounded(); run("volume", Int(v))
        expect(.volume, for: 1) { $0.volume = v / 100 } until: { abs($0.volume - v / 100) < 0.006 }
    }
    public func toggleShuffle() { let on = !shown.isShuffled; run("shuffle"); expect(.shuffle, for: 2) { $0.isShuffled = on } until: { $0.isShuffled == on } }
    public func setRepeat(_ mode: RepeatMode) { run("repeat", mode.rawValue); expect(.repeats, for: 2) { $0.repeatMode = mode } until: { $0.repeatMode == mode } }
    public func toggleLike() { let on = !shown.isLiked; run("like"); expect(.like, for: 3) { $0.isLiked = on } until: { $0.isLiked == on } }
}

/// What was just asked for, layered over what Tidal last reported.
struct Guess {
    enum Part: Int, CaseIterable { case song, position, playing, volume, shuffle, repeats, like }
    private struct Wish { var until: Date, change: (inout PlayerSnapshot) -> Void, done: (PlayerSnapshot) -> Bool }
    private var wishes: [Part: Wish] = [:]
    mutating func expect(_ part: Part, until: Date, _ change: @escaping (inout PlayerSnapshot) -> Void, done: @escaping (PlayerSnapshot) -> Bool) { wishes[part] = Wish(until: until, change: change, done: done) }
    mutating func drop(_ part: Part) { wishes[part] = nil }
    mutating func over(_ real: PlayerSnapshot, at now: Date) -> PlayerSnapshot {
        wishes = wishes.filter { $0.value.until > now && !$0.value.done(real) }
        var s = real
        for part in Part.allCases { wishes[part]?.change(&s) }
        s.isSettled = wishes.isEmpty
        return s
    }
}
