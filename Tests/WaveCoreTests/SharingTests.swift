import Foundation
import Testing
@testable import WaveCore

@Suite struct PreferencesTests {
    @Test func keepsWhatItKnows() throws {
        var p = Preferences(); p.glass = .clear; p.lyricScale = 1.3; p.discordID = "123"
        #expect(Preferences(saved: try JSONEncoder().encode(p)) == p)
        #expect(Preferences(saved: nil) == Preferences())
        // An unknown choice falls back alone.
        let odd = Data(#"{"glass":"Liquid metal","lyricScale":1.4,"gone":true}"#.utf8), got = Preferences(saved: odd)
        #expect(got.glass == .frosted && got.lyricScale == 1.4)
    }
}

@Suite struct DiscordTests {
    static let song = { var t = Track(id: "42", title: "A", artist: "Someone", album: "Record", duration: 200); t.artwork = .remote(URL(string: "https://resources.tidal.com/images/a/640x640.jpg")!); return t }()

    @Test func activityFollowsSettings() throws {
        var p = Preferences()
        let full = DiscordActivity(Self.song, start: Date(timeIntervalSince1970: 1000), duration: 200, prefs: p)
        #expect(full.type == 2 && full.status_display_type == 2 && full.details.count >= 2 && full.state == "Someone")
        #expect(full.timestamps == .init(start: 1_000_000, end: 1_200_000) && full.assets?.large_text == "Record")
        #expect(full.buttons?.first?.url == "https://tidal.com/track/42")
        p.discordCover = false; p.discordTime = false; p.discordLink = false; p.discordStatus = .artist
        let bare = DiscordActivity(Self.song, start: .now, duration: 200, prefs: p)
        #expect(bare.assets == nil && bare.timestamps == nil && bare.buttons == nil && bare.details_url == nil && bare.status_display_type == 1)
        #expect(DiscordActivity.fit(String(repeating: "x", count: 300)).count == 128)
    }
    @Test func framesRoundTrip() throws {
        let d = DiscordFrame.encode(.frame, Data("{}".utf8)), h = try #require(DiscordFrame.header(d.prefix(8)))
        #expect(h.kind == .frame && h.length == 2 && d.count == 10)
        #expect(DiscordFrame.header(Data([9, 0, 0, 0, 0, 0, 0, 0])) == nil)
    }

    /// A stand-in for Discord that answers the handshake and keeps what it's sent.
    @Test(.timeLimit(.minutes(1))) func talksToDiscord() async throws {
        let path = NSTemporaryDirectory() + "wave-\(UUID().uuidString.prefix(8))"
        let server = try FakeDiscord(path: path); defer { server.stop() }
        let (statuses, feed) = AsyncStream.makeStream(of: DiscordPresence.Status.self)
        let discord = DiscordPresence(paths: [path], gap: .milliseconds(150)) { feed.yield($0) }
        let one = DiscordActivity(Self.song, start: .now, duration: 200, prefs: Preferences())
        await discord.show(one); await discord.use("123456789012345678")
        for await s in statuses { if case .connected(let who) = s { #expect(who == "Tester"); break } }
        var p = Preferences(); p.discordAlbum = false
        await discord.show(DiscordActivity(Self.song, start: .now, duration: 200, prefs: p)); await discord.show(nil)
        for _ in 0..<100 where server.got.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(250))
        let got = server.got
        #expect(got.count == 3) // The handshake, the song, then only the latest change.
        #expect(got[0]["client_id"] as? String == "123456789012345678")
        let first = got[1]["args"] as? [String: Any], last = got[2]["args"] as? [String: Any]
        #expect((first?["activity"] as? [String: Any])?["state"] as? String == "Someone")
        #expect(last != nil && last?["activity"] == nil)
        await discord.use(nil)
        for await s in statuses { if s == .off { break } }
    }
}

final class FakeDiscord: @unchecked Sendable {
    private let fd: Int32, path: String, lock = NSLock()
    private var kept: [[String: Any]] = []
    var got: [[String: Any]] { lock.withLock { kept } }
    init(path: String) throws {
        self.path = path; fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        try #require(ok == 0 && listen(fd, 1) == 0)
        Thread.detachNewThread { [self] in
            let c = accept(fd, nil, nil); guard c >= 0 else { return }
            func take(_ n: Int) -> Data? { var b = [UInt8](repeating: 0, count: n), at = 0; while at < n { let r = Darwin.read(c, &b[at], n - at); if r <= 0 { return nil }; at += r }; return Data(b) }
            while let h = take(8).flatMap(DiscordFrame.header), let body = take(h.length) {
                lock.withLock { kept.append((try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]) }
                if h.kind == .handshake { let r = [UInt8](DiscordFrame.encode(.frame, Data(#"{"cmd":"DISPATCH","evt":"READY","data":{"v":1,"user":{"global_name":"Tester"}}}"#.utf8))); _ = Darwin.write(c, r, r.count) }
            }
            close(c)
        }
    }
    func stop() { close(fd); unlink(path) }
}
