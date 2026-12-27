import CryptoKit
import Foundation
import Testing
@testable import WaveCore

private let cd = AudioQuality(codec: "FLAC", isLossless: true, bitDepth: 16, sampleRate: 44100), hi = AudioQuality(codec: "FLAC", isLossless: true, bitDepth: 24, sampleRate: 96000), mp3 = AudioQuality(codec: "MP3", isLossless: false, kbps: 320)
private func login(_ password: String = "p+ss &1") throws -> ServerLogin { try ServerLogin(address: "http://localhost:4533", user: "ana", password: password) }

/// Answers like Navidrome does, and remembers what it was asked.
private final class FakeServer: @unchecked Sendable {
    private let lock = NSLock(); private var log: [URLComponents] = []
    var songs: [[String: Any]] = [], lists: [[String: Any]] = [], inList: [String: [String]] = [:], starred: [String] = [], scan = "2026-01-01T10:00:00.5Z", scanning = false, fails: (Int, String)?, raw: (Int, String)?, down = false
    var asked: [String] { lock.withLock { log.map { ($0.path as NSString).lastPathComponent } } }
    func last(_ endpoint: String) -> [String: String] { lock.withLock { Dictionary((log.last { $0.path.hasSuffix("/" + endpoint) }?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a }) } }
    func clear() { lock.withLock { log = [] } }
    func send(_ r: URLRequest) async throws -> (Data, URLResponse) {
        if down { throw URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: r.url!]) }
        let c = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!; lock.withLock { log.append(c) }
        func ok(_ code: Int = 200) -> URLResponse { HTTPURLResponse(url: r.url!, statusCode: code, httpVersion: nil, headerFields: nil)! }
        if let raw { return (Data(raw.1.utf8), ok(raw.0)) }
        var body: [String: Any] = ["status": "ok", "version": "1.16.1", "type": "navidrome", "serverVersion": "0.66.0", "openSubsonic": true]
        if let fails { body["status"] = "failed"; body["error"] = ["code": fails.0, "message": fails.1] }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        switch (c.path as NSString).lastPathComponent {
        case "search3": let at = Int(q["songOffset"]!)!, n = Int(q["songCount"]!)!; body["searchResult3"] = at < songs.count ? ["song": Array(songs[at..<min(songs.count, at + n)])] : [:]
        case "getScanStatus": body["scanStatus"] = ["scanning": scanning, "count": songs.count, "folderCount": 1, "lastScan": scan]
        case "getStarred2": body["starred2"] = starred.isEmpty ? [:] : ["song": songs.filter { starred.contains($0["id"] as! String) }]
        case "getPlaylists": body["playlists"] = lists.isEmpty ? [:] : ["playlist": lists]
        case "getPlaylist": body["playlist"] = ["id": q["id"]!, "name": "x", "entry": songs.filter { inList[q["id"]!]!.contains($0["id"] as! String) }]
        case "tokenInfo": body["tokenInfo"] = ["username": "bo"]
        case "getLyricsBySongId": body["lyricsList"] = ["structuredLyrics": [["lang": "xxx", "synced": false, "line": [["value": "plain"]]], ["lang": "eng", "synced": true, "offset": 500, "line": [["start": 1500, "value": "one"], ["start": 3000, "value": "two"]]]]]
        default: break
        }
        return (try JSONSerialization.data(withJSONObject: ["subsonic-response": body]), ok())
    }
    func client(file: URL? = nil, page: Int = 2) -> MusicServer { MusicServer(file: file, page: page) { try await self.send($0) } }
}
private func entry(_ id: String, _ title: String, album: String = "al1", _ more: [String: Any] = [:]) -> [String: Any] {
    ["id": id, "title": title, "artist": "Ana", "displayAlbumArtist": "Ana", "album": "One", "albumId": album, "coverArt": "mf-\(id)_65", "size": 100, "suffix": "flac", "duration": 200, "bitRate": 900, "bitDepth": 16, "samplingRate": 44100, "track": Int(id) ?? 0, "created": "2025-03-01T10:00:00.123456789Z", "isrc": [], "isDir": false].merging(more) { $1 }
}

@Suite struct ServerLoginTests {
    @Test(arguments: [("music.example.com", "https://music.example.com"), ("192.168.1.20:4533", "http://192.168.1.20:4533"), ("nas:4533/", "http://nas:4533"), ("https://a.com/music/app/#/album", "https://a.com/music"), (" http://box.local:4533/app/ ", "http://box.local:4533"), ("http://[::1]:4533", "http://[::1]:4533"), ("100.90.1.2:4533", "http://100.90.1.2:4533")])
    func addresses(typed: String, made: String) throws { #expect(try ServerLogin.base(typed).absoluteString == made) }
    @Test func refusesUnsafeAddresses() {
        for bad in ["http://music.example.com", "http://8.8.8.8:4533", "http://172.32.0.1", "http://192.168.1.example.com", "http://10.evil.com"] { #expect(throws: ServerError.needsHTTPS) { try ServerLogin.base(bad) } }
        for bad in ["", "   ", "ftp://nas", "https://ana:pw@nas"] { #expect(throws: ServerError.badAddress) { try ServerLogin.base(bad) } }
    }
    @Test func neverKeepsThePassword() throws {
        let l = try login(), saved = String(decoding: try JSONEncoder().encode(l), as: UTF8.self); #expect(!saved.contains("p+ss"))
        guard case .token(let t, let salt) = l.secret else { Issue.record("no token"); return }
        #expect(t == Insecure.MD5.hash(data: Data(("p+ss &1" + salt).utf8)).map { String(format: "%02x", $0) }.joined()); #expect(l.stream("a+b/c").absoluteString.contains("id=a%2Bb%2Fc&format=raw"))
        #expect(l.stream("1") == l.stream("1")); #expect(try login().mark == l.mark)
        let key = try ServerLogin(address: "nas", key: "nds_1").stream("1").absoluteString; #expect(key.contains("apiKey=nds_1") && !key.contains("&u=") && !key.contains("&t="))
    }
    @Test func coversCarryNoLogin() { let u = ServerCover.url("mf-1&x=2_65"); #expect(ServerCover.id(u) == "mf-1&x=2_65"); #expect(ServerCover.id(URL(string: "https://a.com/?id=1")!) == nil) }
}

@Suite struct MusicServerTests {
    @Test func saysWhatWentWrong() async throws {
        let f = FakeServer(), c = f.client(), l = try login(), key = try ServerLogin(address: "nas", key: "nds_1")
        #expect(try await c.check(key).user == "bo")
        for (code, l, want) in [(40, l, ServerError.wrongLogin), (44, key, .badKey), (10, key, .noKeys), (0, l, .other("oh"))] { f.fails = (code, "oh"); await #expect(throws: want) { try await c.check(l) } }
        f.raw = (200, "<html>"); await #expect(throws: ServerError.notAServer) { try await c.check(l) }
        f.raw = (502, ""); await #expect(throws: ServerError.unreachable) { try await c.check(l) }
        f.down = true; await #expect(throws: ServerError.unreachable) { try await c.check(l) }
    }
    @Test func readsEverythingOnceAndThenOnlyChanges() async throws {
        let f = FakeServer(), l = try login(), at = URL.temporaryDirectory.appending(path: "wave-server-\(UUID().uuidString).json"), c = f.client(file: at); defer { try? FileManager.default.removeItem(at: at) }
        f.songs = (1...5).map { entry("\($0)", "Song \($0)") }; f.starred = ["2"]; f.lists = [["id": "p1", "name": "Mix", "changed": "a"], ["id": "p2", "name": "Smart", "changed": "a", "readonly": true]]; f.inList = ["p1": ["1", "3"], "p2": ["5"]]
        let one = try await c.sync(l, since: nil)
        #expect(one.songs.count == 5); #expect(f.asked.count { $0 == "search3" } == 3); #expect(one.likes == ["2"]); #expect(one.lists.map(\.songs) == [["1", "3"], ["5"]])
        #expect(await c.saved(for: l) == one); let other = try ServerLogin(address: "nas", key: "x"); #expect(await c.saved(for: other) == nil)
        let text = try String(contentsOf: at, encoding: .utf8); if case .token(let t, let s) = l.secret { #expect(!text.contains(t) && !text.contains(s)) }
        f.clear(); f.starred = []; let two = try await c.sync(l, since: one)
        #expect(!f.asked.contains("search3")); #expect(f.asked.count { $0 == "getPlaylist" } == 1); #expect(two.likes.isEmpty && two.songs == one.songs) // Only the smart playlist is read again.
        f.songs.removeLast(); f.scan = "2026-01-02T10:00:00Z"; #expect(try await c.sync(l, since: two).songs.count == 4)
        f.scanning = true; let three = try await c.sync(l, since: two); #expect(three.scan == nil)
    }
    @Test func readsFormats() throws {
        func q(_ more: [String: Any]) throws -> MusicFile { try JSONDecoder().decode(ServerSong.self, from: JSONSerialization.data(withJSONObject: entry("1", "A", more))).file! }
        #expect(try q([:]).quality == AudioQuality(codec: "FLAC", isLossless: true, bitDepth: 16, sampleRate: 44100, kbps: 900)); #expect(try q(["bitDepth": 24]).quality.tier == .hiRes)
        #expect(try q(["suffix": "m4a", "bitDepth": 0, "bitRate": 256]).quality.codec == "AAC"); #expect(try q(["suffix": "m4a"]).quality.codec == "ALAC"); #expect(try q(["suffix": "mp3", "bitDepth": 0, "bitRate": 320]).quality.tier == .good)
        #expect(try q(["isrc": ["us-aa1-23"]]).isrc == "USAA123"); #expect(try q([:]).isrc == nil); #expect(try q(["explicitStatus": "explicit"]).isExplicit == true); #expect(try q(["explicitStatus": ""]).isExplicit == nil)
        #expect(try !q(["suffix": "ape"]).isPlayable); #expect(try q(["album": "[Unknown Album]"]).album.isEmpty); #expect(try q([:]).added > Date(timeIntervalSince1970: 1_700_000_000))
    }
    @Test func buildsALibrary() async throws {
        let f = FakeServer(); f.songs = [entry("2", "B"), entry("1", "A"), entry("3", "C", album: "al2", ["album": "One"]), entry("4", "D", ["suffix": "ape"])]; f.lists = [["id": "p1", "name": "Mix"]]; f.inList = ["p1": ["1", "3"]]
        let m = try await f.client(page: 100).sync(login(), since: nil), l = FileLibrary(m, isAway: false)
        #expect(l.albums.count == 2) // Same name, but the server keeps them apart.
        let one = l.albums.first { $0.id == "server-album:al1" }!; #expect(l.tracks(in: one).map(\.title) == ["A", "B", "D"]); #expect(one.home == .server)
        let a = l.track("server:1")!; #expect(a.isOnServer && !a.isFile && !a.isTidals); #expect(l.tracks.filter(\.isUnavailable).map(\.title) == ["D"]); #expect(l.tracks(in: l.playlists[0]).map(\.title) == ["A", "C"])
        #expect(l.artists.count == 1 && !l.artists[0].isTidals); #expect(l.tracks(by: l.artists[0]).count == 4)
        #expect(FileLibrary(m, isAway: true).tracks.count(where: \.isUnavailable) == 4); #expect(ShareLinks.tidal(a) == nil && ShareLinks.anywhere(a) == nil)
        // Songs get saved in playlists and in the list of recent songs.
        let saved = String(decoding: try JSONEncoder().encode(l.tracks), as: UTF8.self); #expect(!saved.contains("localhost") && saved.contains("wave-server"))
        let shown = String(decoding: try JSONEncoder().encode(DiscordActivity(a, start: .now, duration: 200, prefs: Preferences())), as: UTF8.self); #expect(!shown.contains("wave-server"))
        let here = FileLibrary([MusicFile(path: "/a.flac", size: 1, modified: .now, added: .now, title: "A", artist: "Ana", albumArtist: nil, album: "", duration: 200, quality: cd)])
        #expect(Set(l.leavingOut(here, strictly: false).tracks.map(\.title)) == ["B", "C", "D"])
    }
    @Test func lyricsComeWithTimes() async throws {
        let words = await FakeServer().client().lyrics("1", try login()); #expect(words?.lines.map(\.time) == [1, 2.5]); #expect(words?.lines.map(\.text) == ["one", "two"])
    }
    @Test func sendsLikesAndPlays() async throws {
        let f = FakeServer(), c = f.client(), l = try login(); try await c.like("7", true, l); try await c.like("7", false, l); try await c.played("7", at: Date(timeIntervalSince1970: 12), l)
        #expect(f.asked == ["star", "unstar", "scrobble"]); #expect(f.last("scrobble")["time"] == "12000"); #expect(f.last("scrobble")["c"] == "Wave" && f.last("star")["u"] == "ana")
    }
}

@MainActor @Suite struct ThreePlacesTests {
    func music(_ id: String, _ title: String, _ q: AudioQuality, server: Bool) -> MusicFile {
        MusicFile(path: "/\(id)", size: 1, modified: .now, added: .now, title: title, artist: "Ana", albumArtist: nil, album: "", duration: 200, quality: q, remote: server ? .init(id: id, album: nil, kind: "flac") : nil)
    }
    func finder(mac: [(String, AudioQuality)] = [], far: [(String, AudioQuality)] = [], away: Bool = false, tidal: Track? = nil, _ change: (inout Preferences) -> Void = { _ in }) -> SourceFinder {
        var p = Preferences(); change(&p); let f = SourceFinder(rules: SourceRules(p)) { _ in true }
        f.files = FileLibrary(mac.map { music("m-\($0.0)", $0.0, $0.1, server: false) }); var m = ServerMusic(); m.songs = far.map { music("s-\($0.0)", $0.0, $0.1, server: true) }; f.server = FileLibrary(m, isAway: away)
        f.stream = { URL(string: "http://nas/\($0.id)")! }; if let tidal { f.search = { _, _ in tidal } }; return f
    }
    let lamp: Track = { var t = Track(id: "1", title: "Lamp", artist: "Ana", duration: 200); t.quality = cd; return t }()
    func places(_ c: Choice) -> String { c.picks.map { switch $0 { case .tidal: "T"; case .file(let u, _): u.isFileURL ? "M" : "S" } }.joined() }
    @Test func theBestCopyOfThreeWins() {
        #expect(places(finder(far: [("Lamp", cd)]).choice(lamp)) == "ST"); #expect(places(finder().choice(lamp)) == "T") // Only Tidal has it.
        #expect(places(finder(mac: [("Lamp", cd)], far: [("Lamp", hi)]).choice(lamp)) == "SMT"); #expect(places(finder(mac: [("Lamp", cd)], far: [("Lamp", cd)]).choice(lamp)) == "MST")
        #expect(places(finder(mac: [("Lamp", mp3)], far: [("Lamp", mp3)]).choice(lamp)) == "TMS"); #expect(places(finder(mac: [("Lamp", cd)], far: [("Lamp", cd)]) { $0.ownOrder = .server }.choice(lamp)) == "SMT")
        #expect(places(finder(mac: [("Lamp", cd)], far: [("Lamp", hi)]) { $0.ownOrder = .files }.choice(lamp)) == "MST"); #expect(places(finder(far: [("Lamp", mp3)]) { $0.sourceOrder = .files }.choice(lamp)) == "ST")
        #expect(places(finder(far: [("Lamp", hi)]) { $0.sourceOrder = .tidal }.choice(lamp)) == "TS"); #expect(places(finder(far: [("Lamp", hi)]) { $0.swapsToFiles = false }.choice(lamp)) == "T")
    }
    @Test func aServerOutOfReachIsPassedOver() async {
        let f = finder(far: [("Lamp", hi)], away: true, tidal: lamp), own = f.server.tracks[0]; #expect(places(f.choice(lamp)) == "T"); #expect(!f.choice(own).isSure); #expect(places(await f.look(own)) == "T")
        #expect(places(finder(mac: [("Lamp", cd)], far: [("Lamp", hi)], away: true).choice(own)) == "M"); #expect(places(finder(far: [("Lamp", hi)]).choice(own)) == "S")
    }
}
