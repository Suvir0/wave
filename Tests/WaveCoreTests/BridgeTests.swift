import Foundation
import Testing
@testable import WaveCore

@Suite struct BridgeTests {
    @Test func foldsQueueThenPlayer() throws {
        var s = PlayerSnapshot()
        let queue = #"{"type":"queue","items":[{"uid":"7","track":{"id":"1","title":"A","artist":"B","duration":200,"cover":"aa-bb-cc","albumID":"9","album":"C","artistID":null,"explicit":true}},{"uid":"8","track":{"id":"2","title":"","artist":"","duration":0}}]}"#
        #expect(try BridgeDecoder.apply(Data(queue.utf8), to: &s) == nil)
        let player = #"{"type":"player","signedIn":true,"state":"PLAYING","index":0,"time":10,"syncedAt":1000000,"duration":0,"volume":50,"muted":false,"shuffled":true,"repeat":2,"tier":"HI_RES_LOSSLESS","codec":"flac","bitDepth":24,"sampleRate":44100,"preview":false,"liked":true}"#
        #expect(try BridgeDecoder.apply(Data(player.utf8), to: &s) == true)
        #expect(s.queue.count == 2 && s.current?.title == "A" && s.current?.isExplicit == true)
        #expect(s.current?.artwork == .remote(URL(string: "https://resources.tidal.com/images/aa/bb/cc/640x640.jpg")!))
        #expect(s.duration == 200 && s.volume == 0.5 && s.repeatMode == .one && s.isLiked)
        #expect(s.position(at: Date(timeIntervalSince1970: 1005)) == 15)
        #expect(s.format.detail == "24-bit 44.1 kHz")
    }
    @Test func survivesMissingFieldsAndRejectsJunk() throws {
        var s = PlayerSnapshot()
        #expect(try BridgeDecoder.apply(Data(#"{"type":"player","signedIn":false}"#.utf8), to: &s) == false)
        #expect(!s.isPlaying)
        #expect(throws: (any Error).self) { try BridgeDecoder.apply(Data("nope".utf8), to: &s) }
    }
    @Test func keepsTidalOutOfTheIslandUnlessAsked() {
        let off = TidalAppEngine.arguments(port: 5, inIsland: false), on = TidalAppEngine.arguments(port: 5, inIsland: true)
        #expect(off.contains { $0.hasPrefix("--disable-features=") && $0.contains("MediaSessionService") })
        #expect(on == ["--remote-debugging-port=5", "--remote-debugging-address=127.0.0.1"])
        #expect(!Preferences().inIsland)
    }
    @Test func findsAPort() { #expect((TidalAppEngine.freePort() ?? 0) > 1023) }
}

@Test func onlyTidalsOwnPagesAreControlled() {
    for good in ["https://desktop.tidal.com/", "https://tidal.com/x", "https://LISTEN.tidal.com"] { #expect(TidalAppEngine.isTidal(good)) }
    for bad in ["https://eviltidal.com", "https://tidal.com.evil.net", "file:///tidal.com", ""] { #expect(!TidalAppEngine.isTidal(bad)) }
}

@Suite struct LRCLIBTests {
    @Test func triesTheWholeArtistName() async {
        let log = Log(), song = Track(id: "1", title: "T", artist: "Tyler, The Creator", album: "A", duration: 100)
        let source = LRCLIB(session: StubProtocol.session { r, _ in
            let who = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "artist_name" }!.value!
            log.add(who); return who == "Tyler" ? (404, [:], "{}") : (200, [:], #"{"syncedLyrics":"[00:01.00]hi"}"#)
        })
        #expect(await source.lyrics(for: song)?.lines.first?.text == "hi")
        _ = await source.lyrics(for: song)
        #expect(log.all == ["Tyler", "Tyler, The Creator"]) // The second time comes from memory.
    }
    @Test func aRefusalIsNotRemembered() async {
        let log = Log(), song = Track(id: "1", title: "T", artist: "X", duration: 100)
        let source = LRCLIB(session: StubProtocol.session { _, _ in log.add("x"); return (500, [:], "") })
        _ = await source.lyrics(for: song); _ = await source.lyrics(for: song); #expect(log.all.count == 2)
    }
    @Test func brokenTimingFallsBackToPlain() throws {
        #expect(try LRCLIB.decode(Data(#"{"plainLyrics":"a","syncedLyrics":"no stamps"}"#.utf8))?.lines.first?.text == "a")
    }
    @Test func requestIsPrivateAndEscaped() {
        let r = LRCLIB.request(for: Track(id: "1", title: "A + B & C", artist: "X, Y", album: "Z", duration: 199.6))
        #expect(r.url!.query(percentEncoded: true) == "track_name=A%20%2B%20B%20%26%20C&artist_name=X&album_name=Z&duration=200")
        #expect(r.value(forHTTPHeaderField: "User-Agent") == "Wave/1.0")
    }
    @Test func prefersSynced() throws {
        #expect(try LRCLIB.decode(Data(#"{"plainLyrics":"a","syncedLyrics":"[00:01.00]b"}"#.utf8))?.isSynced == true)
        #expect(try LRCLIB.decode(Data(#"{"plainLyrics":"a","syncedLyrics":null}"#.utf8))?.lines.first?.text == "a")
        #expect(try LRCLIB.decode(Data(#"{"instrumental":true,"plainLyrics":null,"syncedLyrics":null}"#.utf8)) == nil)
    }
}

@Suite struct WordTimingTests {
    static let file = """
    version: '1.0'
    metadata:
      title: 'lines: not here'
    lines:
    - text: You would've 'liked' it
      start_ms: 5158
      end_ms: 9314
      words:
      - text: 'You '
        start_ms: 5158
      - text: 'would''ve '
        start_ms: 5291
      - text: "'liked' "
        start_ms: 8000
        end_ms: 8500
      - text: it
        start_ms: 9180
    - text: 'Second: line'
      start_ms: 10000
      end_ms: 11000
    - text: Doesn't match
      start_ms: 12000
      words:
      - text: something else
        start_ms: 12000
    plain: |
      - text: junk
    """
    @Test func readsWords() throws {
        let l = try #require(Lyrics(lyricsfile: Self.file))
        #expect(l.isSynced && l.lines.map(\.text) == ["You would've 'liked' it", "Second: line", "Doesn't match"])
        #expect(l.lines[0].words.map(\.text) == ["You ", "would've ", "'liked' ", "it"])
        #expect(l.lines[0].words.map(\.end) == [5.291, 8, 8.5, 9.314])
        #expect(l.lines[1].words.isEmpty && l.lines[2].words.isEmpty && l.index(at: 10.5) == 1)
    }
    @Test func ignoresFilesWithoutWords() { #expect(Lyrics(lyricsfile: "lines:\n- text: a\n  start_ms: 1\n") == nil && Lyrics(lyricsfile: "") == nil) }
}

@Suite struct GuessTests {
    func item(_ id: String) -> QueueItem { QueueItem(id: "u" + id, track: Track(id: id, title: id, artist: "", duration: 100)) }
    @Test func showsTheClickUntilTidalCatchesUp() {
        var g = Guess(), real = PlayerSnapshot(); real.queue = [item("1"), item("2")]
        let now = Date.now
        g.expect(.song, until: now + 5) { $0.currentIndex = 1; $0.isPlaying = true } done: { $0.currentIndex == 1 && $0.isPlaying }
        g.expect(.volume, until: now + 1) { $0.volume = 0.2 } done: { $0.volume == 0.2 }
        var s = g.over(real, at: now); #expect(s.current?.id == "2" && s.isPlaying && s.volume == 0.2 && !s.isSettled)
        real.volume = 0.2; real.currentIndex = 1
        s = g.over(real, at: now); #expect(s.isPlaying && !s.isSettled) // Tidal has the song but no sound yet.
        real.isPlaying = true; #expect(g.over(real, at: now).isSettled)
    }
    @Test func givesUpAndShowsTheTruth() {
        var g = Guess(); let now = Date.now
        g.expect(.like, until: now + 1) { $0.isLiked = true } done: { $0.isLiked }
        #expect(g.over(PlayerSnapshot(), at: now).isLiked); let s = g.over(PlayerSnapshot(), at: now + 2); #expect(!s.isLiked && s.isSettled)
    }
    @Test func fillsInSongsTidalHasNotLoaded() throws {
        var s = PlayerSnapshot()
        _ = try BridgeDecoder.apply(Data(#"{"type":"queue","items":[{"uid":"7","track":{"id":"1","title":"","artist":"","duration":0}}]}"#.utf8), to: &s, known: ["1": Track(id: "1", title: "A", artist: "B", duration: 9)])
        #expect(s.queue.first?.track.title == "A" && s.queue.first?.id == "7")
    }
}
