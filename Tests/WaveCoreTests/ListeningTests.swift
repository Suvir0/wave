import Foundation
import Testing
@testable import WaveCore

private func song(_ id: String, _ title: String = "Song", by artist: String = "A", artistID: String? = nil, isrc: String? = nil, length: Double = 200) -> Track {
    var t = Track(id: id, title: title, artist: artist, artistID: artistID, album: "Record", albumID: "r" + (artistID ?? artist), duration: length); t.isrc = isrc; return t
}
private let zero = Date(timeIntervalSince1970: 1_800_000_000)

@Suite struct PlayMeterTests {
    @Test func countsOnlyWhatWasHeard() {
        var m = PlayMeter(); let a = song("1"), b = song("2")
        #expect(m.update(a, isPlaying: true, position: 0, at: zero).started)
        _ = m.update(a, isPlaying: false, position: 25, at: zero + 25)
        _ = m.update(a, isPlaying: true, position: 25, at: zero + 500) // A long pause.
        let r = m.update(b, isPlaying: true, position: 0, at: zero + 520)
        #expect(r.started && r.ended?.seconds == 45 && r.ended?.track.id == "1" && r.ended?.date == zero && r.ended?.isScrobble == false)
        #expect(m.update(nil, isPlaying: false, position: 0, at: zero + 530).ended == nil) // Ten seconds isn't a listen.
    }
    @Test func seekingRepeatingAndSleeping() {
        var m = PlayMeter(); let a = song("1")
        _ = m.update(a, isPlaying: true, position: 0, at: zero)
        #expect(m.update(a, isPlaying: true, position: 180, at: zero + 5).ended == nil) // Skipping ahead isn't listening.
        #expect(m.update(a, isPlaying: true, position: 2, at: zero + 6).ended == nil) // Nor is going back early on.
        _ = m.update(a, isPlaying: true, position: 199, at: zero + 203)
        let again = m.update(a, isPlaying: true, position: 0, at: zero + 204)
        #expect(again.started && again.ended?.isScrobble == true && again.ended!.seconds <= 200)
        #expect(m.finish(at: zero + 204 + 7200)!.seconds <= 200)
        _ = m.update(a, isPlaying: true, position: 0, at: zero)
        _ = m.update(a, isPlaying: true, position: 5, at: zero + 9000) // The Mac slept.
        #expect((m.finish()?.seconds ?? 0) <= 40)
    }
}

@Suite struct StatsTests {
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }
    @Test func ranksAndBuckets() {
        let old = utc.date(byAdding: .year, value: -1, to: zero)!
        let plays = [Play(date: zero, seconds: 100, track: song("1", "X", by: "Earth, Wind & Fire", artistID: "e")), Play(date: zero + 300, seconds: 100, track: song("1", "X", by: "Earth, Wind & Fire", artistID: "e")),
                     Play(date: zero + 600, seconds: 150, track: song("2", "Y", by: "Earth, Wind & Fire, Guest", artistID: "e")), Play(date: zero, seconds: 60, track: song("3", by: "B")), Play(date: old, seconds: 999, track: song("4", by: "C"))]
        let s = ListeningStats(plays, .year, now: zero, calendar: utc)
        #expect(s.plays == 4 && s.seconds == 410 && s.songs.first?.item.id == "1" && s.songs.first?.plays == 2)
        #expect(s.artists.map(\.item.name) == ["Earth, Wind & Fire", "B"] && s.artists[0].plays == 3)
        #expect(s.bars.count == 12 && s.barsAreMonths && s.bars.reduce(0) { $0 + $1.seconds } == 410 && s.hours.reduce(0, +) == 410)
        #expect(ListeningStats(plays, .all, now: zero, calendar: utc).bars.count == 13)
        #expect(ListeningStats(plays, .week, now: zero, calendar: utc).bars.count == 7)
        #expect(ListeningStats([], .all).bars.isEmpty)
    }
}

@Suite struct ShuffleTests {
    @Test func keepsArtistsApart() {
        let tracks = (0..<60).map { song("\($0)", by: "Artist \($0 % 6)") }, heard = Set((0..<20).map(String.init))
        for _ in 0..<20 {
            let s = SmartShuffle.order(tracks, heard: heard)
            #expect(Set(s.map(\.id)) == Set(tracks.map(\.id)) && s.count == 60)
            #expect(zip(s, s.dropFirst()).count { $0.artist == $1.artist } <= 1) // The very end may have no choice left.
            #expect(s.prefix(35).allSatisfy { !heard.contains($0.id) })
        }
        #expect(SmartShuffle.order([song("1")]).count == 1 && SmartShuffle.order([]).isEmpty)
        #expect(SmartShuffle.order((0..<9).map { song("\($0)") }).count == 9)
    }
    @Test func findsDuplicates() {
        let g = Duplicates.find([song("1", "Hello"), song("2", "Other"), song("1", "Hello"), song("3", "Héllo (2011 Remaster)"), song("4", "Hello (Live)"), song("5", "One", isrc: "x"), song("6", "Uno", isrc: "X"), song("7", "Hello", by: "Z")])
        #expect(g.count == 2 && g[0].tracks.map(\.id) == ["1", "1", "3"] && !g[0].isExact && g[1].tracks.count == 2)
        #expect(Duplicates.find([song("1"), song("1")]).first?.isExact == true)
        #expect(Duplicates.plain("Hello - 2011 Remaster") == "hello" && Duplicates.plain("愛 (Live)") == "愛live")
    }
}

@Suite struct LocalTests {
    @Test func symbolTitlesAreNotRepeats() {
        #expect(Duplicates.find([song("1", "+"), song("2", "÷"), song("3", "( )")]).isEmpty)
        #expect(Duplicates.find([song("1", "+"), song("2", "+")]).count == 1)
    }
    @Test func aSongCountsOnceWithOrWithoutItsCode() {
        let plays = [song("1", isrc: "X"), song("1"), song("2", isrc: "X")].map { Play(date: zero, seconds: 100, track: $0) }
        let s = ListeningStats(plays, .all, now: zero)
        #expect(s.songCount == 1 && s.songs.first?.plays == 3)
    }
    @Test func foldersPinsAndQueues() throws {
        var l = LocalLibrary(); let p = ["a", "b", "c"].map { Collection(id: $0, kind: .playlist, title: $0, subtitle: "") }
        l.folders = [.init(name: "One"), .init(name: "Two")]
        l.move(playlist: "a", to: l.folders[0].id); l.move(playlist: "a", to: l.folders[1].id)
        #expect(l.folders[0].playlists.isEmpty && l.folder(of: "a")?.name == "Two" && l.loose(p).map(\.id) == ["b", "c"])
        l.move(playlist: "a", to: nil); #expect(l.loose(p).count == 3)
        l.togglePin(.collection(p[0])); l.togglePin(.artist(Artist(id: "a", name: "A"))); #expect(l.pins.count == 2)
        l.togglePin(.collection(p[0])); #expect(l.pins.map(\.id) == ["artist/a"])
        l.queues = [.init(name: "Q", date: zero, tracks: [song("1")], index: 0, position: 5)]
        #expect(try JSONDecoder().decode(LocalLibrary.self, from: JSONEncoder().encode(l)) == l)
    }
}

private final class LastStore: LastFMStore, @unchecked Sendable { var a: LastFMAccount?; func load() -> LastFMAccount? { a }; func save(_ a: LastFMAccount?) { self.a = a } }
private actor Wire {
    var sent: [[String: String]] = [], answer: [String] = []
    func set(_ a: [String]) { answer = a }
    func take(_ r: URLRequest) throws -> Data {
        let q = URLComponents(string: "?" + String(decoding: r.httpBody!, as: UTF8.self))!.queryItems!
        sent.append(Dictionary(uniqueKeysWithValues: q.map { ($0.name, $0.value ?? "") }))
        let a = answer.isEmpty ? "{}" : answer.removeFirst(); if a == "down" { throw URLError(.notConnectedToInternet) }
        return Data(a.utf8)
    }
}
@Suite struct LastFMTests {
    @Test func signs() { #expect(LastFM.signature(["b": "2", "a": "1"], secret: "s") == "1d0396bcbc2c54e569e7af9cf9c4685e") }
    @Test func connectsAndKeepsWhatCouldNotBeSent() async throws {
        let wire = Wire(), store = LastStore(), file = URL.temporaryDirectory.appending(path: "wave-\(UUID()).json"); defer { try? FileManager.default.removeItem(at: file) }
        let fm = LastFM(store: store, file: file) { try await wire.take($0) }
        await wire.set([#"{"token":"tok"}"#, #"{"error":14,"message":"no"}"#, #"{"session":{"name":"me","key":"sk"}}"#])
        #expect(try await fm.begin(key: "k", secret: "s").absoluteString == "https://www.last.fm/api/auth/?api_key=k&token=tok")
        await #expect(throws: LastFMError.notApproved) { try await fm.finish() }
        #expect(try await fm.finish() == "me" && store.a?.session == "sk")
        await wire.set(["down"])
        let play = Play(date: zero, seconds: 180, track: song("1", "One & only", by: "É"))
        await #expect(throws: LastFMError.offline) { try await fm.scrobble(play) }
        // A new launch finds it again and sends both.
        let later = LastFM(store: store, file: file) { try await wire.take($0) }
        #expect(await later.waitingCount == 1)
        try await later.scrobble(play)
        let last = await wire.sent.last!
        #expect(last["track[1]"] == "One & only" && last["artist[0]"] == "É" && last["timestamp[0]"] == "1800000000" && last["sk"] == "sk")
        #expect(last["api_sig"] == LastFM.signature(last.filter { $0.key != "api_sig" && $0.key != "format" }, secret: "s"))
        #expect(await later.waitingCount == 0)
        await wire.set([#"{"error":9,"message":"x"}"#])
        await #expect(throws: LastFMError.signedOut) { try await later.scrobble(play) }
        #expect(store.a == nil)
    }
}
