import AVFoundation
import Foundation
import Testing
@testable import WaveCore

private let cd = AudioQuality(codec: "FLAC", isLossless: true, bitDepth: 16, sampleRate: 44100), hi = AudioQuality(codec: "FLAC", isLossless: true, bitDepth: 24, sampleRate: 96000), mp3 = AudioQuality(codec: "MP3", isLossless: false, kbps: 320)
private func file(_ path: String, _ title: String = "Song", _ artist: String = "Ana", album: String = "", owner: String? = nil, n: Int? = nil, disc: Int? = nil, isrc: String? = nil, length: Double = 200, quality: AudioQuality = cd) -> MusicFile {
    MusicFile(path: path, size: 10, modified: .now, added: Date(timeIntervalSince1970: 1000), title: title, artist: artist, albumArtist: owner, album: album, number: n, disc: disc, isrc: isrc, duration: length, quality: quality)
}
private func song(_ id: String, _ title: String = "Song", _ artist: String = "Ana", isrc: String? = nil, length: Double = 200, quality: AudioQuality? = nil) -> Track { var t = Track(id: id, title: title, artist: artist, duration: length); t.isrc = isrc; t.quality = quality; return t }

@Suite struct FileLibraryTests {
    @Test func groupsAlbumsInOrder() {
        let l = FileLibrary([file("/m/a/2.flac", "B", album: "One", owner: "Ana", n: 2), file("/m/a/1.flac", "A", "Ana feat. Bo", album: "One", n: 1), file("/m/a/d2.flac", "C", album: "One", owner: "Ana", n: 1, disc: 2),
                             file("/m/b/1.flac", "X", "Cy", album: "Hits"), file("/m/b/2.flac", "Y", "Di", album: "Hits"), file("/m/loose.mp3", "Z")])
        #expect(l.tracks.count == 6); #expect(l.albums.count == 2)
        let one = l.albums.first { $0.title == "One" }!
        #expect(l.tracks(in: one).map(\.title) == ["A", "B", "C"]); #expect(one.subtitle == "Ana"); #expect(one.home == .file)
        #expect(l.albums.first { $0.title == "Hits" }?.subtitle == "Various Artists")
        #expect(Set(l.artists.map(\.name)) == ["Ana", "Cy", "Di"])
        #expect(l.tracks(by: Artist(id: "123", name: "ana")).count == 4) // One of Tidal's artists, by name.
    }
    @Test func matchesTheSameRecording() {
        let l = FileLibrary([file("/a.mp3", "Lamp (Remastered 2011)", "Ana feat. Bo", length: 201, quality: mp3), file("/b.flac", "Lamp", isrc: "AA1", quality: hi), file("/live.flac", "Lamp (Live)")])
        #expect(l.match(song("1", "Lamp"), strictly: false)?.quality == hi) // The better of the two.
        #expect(l.match(song("1", "Lamp"), strictly: true) == nil); #expect(l.match(song("1", "Other", isrc: "aa1"), strictly: true)?.quality == hi)
        #expect(l.match(song("1", "Lamp", length: 240), strictly: false) == nil); #expect(l.match(song("1", "Lamp", "Zed"), strictly: false) == nil)
        #expect(l.match(song("1", "Lamp (Live)"), strictly: false)?.title == "Lamp (Live)")
    }
    @Test func artistLines() {
        #expect(SameSong.artists("A feat. B & C") == ["a", "b", "c"]); #expect(SameSong.artists("Tyler, The Creator") == ["tyler", "thecreator"]); #expect(SameSong.artists("Alexx And") == ["alexxand"])
    }
    @Test(arguments: [("01 - Ana - Lamp", "Ana", "Lamp"), ("1-02 Lamp", nil, "Lamp"), ("Ana - Lamp - Live", "Ana", "Lamp - Live"), ("99 Problems", nil, "Problems"), ("7", nil, "7")] as [(String, String?, String)])
    func namesFromFiles(_ f: String, _ artist: String?, _ title: String) { let n = MusicFile.name(from: f); #expect(n.artist == artist); #expect(n.title == title) }
    @Test func ownPlaylistsKeepRepeatsApart() {
        var p = OwnLists.Playlist(name: "Mix", tracks: [song("1"), song("1")]); #expect(Set(p.tracks.map(\.entryID)).count == 2)
        p.add([song("file:x")]); #expect(p.collection.subtitle == "3 songs"); #expect(p.collection.home == .mine && p.collection.isEditable)
    }
}

@Suite struct QualityTests {
    func rules(_ change: (inout Preferences) -> Void = { _ in }) -> SourceRules { var p = Preferences(); change(&p); return SourceRules(p) }
    @Test func tiers() {
        #expect(cd.tier == .lossless && hi.tier == .hiRes && mp3.tier == .good); #expect(AudioQuality(codec: "MP3", isLossless: false, kbps: 128).tier == .low)
        #expect(AudioQuality(codec: "ALAC", isLossless: true, bitDepth: 24, sampleRate: 48000).tier == .hiRes)
    }
    @Test func bestQualityWinsEitherWay() {
        let r = rules()
        #expect(r.better(file: .hiRes, tidal: .lossless) == .file); #expect(r.better(file: .good, tidal: .lossless) == .tidal); #expect(r.better(file: .lossless, tidal: .lossless) == .file)
        #expect(rules { $0.sourceTie = .tidal }.better(file: .lossless, tidal: .lossless) == .tidal)
        #expect(rules { $0.tidalLimit = .low }.better(file: .lossless, tidal: .hiRes) == .file) // Tidal's best isn't what it would play.
        #expect(rules { $0.sourceOrder = .files }.better(file: .low, tidal: .hiRes) == .file); #expect(rules { $0.sourceOrder = .tidal }.better(file: .hiRes, tidal: .low) == .tidal)
    }
}

@MainActor @Suite struct SourceFinderTests {
    let library = FileLibrary([file("/a.mp3", "Lamp", quality: mp3), file("/b.flac", "Snow", quality: hi)])
    func finder(_ change: (inout Preferences) -> Void = { _ in }, gone: Set<String> = [], tidal: Track? = nil, asked: Log = Log()) -> SourceFinder {
        var p = Preferences(); change(&p)
        let f = SourceFinder(rules: SourceRules(p)) { !gone.contains($0) }; f.files = library; f.search = { t, _ in asked.add(t.title); return tidal }; return f
    }
    @Test func tidalSongsUseBetterFiles() {
        let f = finder(), snow = song("1", "Snow", quality: cd), lamp = song("2", "Lamp", quality: cd)
        #expect(f.choice(snow).picks.first == .file(URL(filePath: "/b.flac"), hi)); #expect(f.choice(lamp).picks.first == .tidal(lamp)); #expect(f.choice(lamp).picks.count == 2)
        #expect(finder { $0.swapsToFiles = false }.choice(snow).picks == [.tidal(snow)]); #expect(finder(gone: ["/b.flac"]).choice(snow).picks == [.tidal(snow)])
        var dead = lamp; dead.isUnavailable = true; #expect(f.choice(dead).picks == [.file(URL(filePath: "/a.mp3"), mp3)])
    }
    @Test func filesLookForBetterOnTidal() async {
        let log = Log(), better = song("9", "Lamp", quality: cd), f = finder(tidal: better, asked: log), lamp = library.tracks.first { $0.title == "Lamp" }!, snow = library.tracks.first { $0.title == "Snow" }!
        #expect(!f.choice(lamp).isSure); #expect(await f.look(lamp).picks.first == .tidal(better)); #expect(f.choice(lamp).isSure)
        #expect(await f.look(snow).picks == [.file(URL(filePath: "/b.flac"), hi)]); #expect(log.all == ["Lamp"]) // Nothing beats the other one, so Tidal isn't asked.
        #expect(await finder({ $0.swapsToTidal = false }, tidal: better).look(lamp).picks == [.file(URL(filePath: "/a.mp3"), mp3)])
    }
    @Test func missingFilesComeFromTidal() async {
        let other = song("9", "Snow"), snow = library.tracks.first { $0.title == "Snow" }!
        #expect(await finder(gone: ["/b.flac"], tidal: other).look(snow).picks == [.tidal(other)]); #expect(await finder(gone: ["/b.flac"]).look(snow).picks.isEmpty)
    }
}

/// Makes real sound files, since tags and formats are the system's to read.
private func makeSound(_ u: URL, seconds: Double, bits: Int = 16, loud: @escaping (Double) -> Float = { _ in 0.1 }) throws {
    let rate = 44100.0, f = try AVAudioFile(forWriting: u, settings: [AVFormatIDKey: u.pathExtension == "flac" ? kAudioFormatFLAC : kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: bits, AVEncoderBitDepthHintKey: bits])
    let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(rate * seconds))!; b.frameLength = b.frameCapacity
    for i in 0..<Int(b.frameLength) { let t = Double(i) / rate; b.floatChannelData![0][i] = loud(t) * Float(sin(t * 2764)) }
    try f.write(from: b)
}
@Suite struct ScannerTests {
    let root = URL.temporaryDirectory.appending(path: "wave-test-\(UUID().uuidString)")
    @Test func scansKeepsAndForgets() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let music = root.appending(path: "music/Album"), store = root.appending(path: "store"), folder = root.appending(path: "music").path
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        try makeSound(music.appending(path: "01 - Ana - Lamp.wav"), seconds: 1); try makeSound(music.appending(path: "02 - Ana - Snow.flac"), seconds: 1, bits: 24)
        try Data("no".utf8).write(to: music.appending(path: "bad.mp3")); try Data([1]).write(to: music.appending(path: "Cover.JPG"))
        try "#EXTM3U\n#PLAYLIST:Nice\n#EXTINF:1,x\n02 - Ana - Snow.flac\nAlbum\\nothing.mp3\nhttp://x/y.mp3".write(to: music.appending(path: "x.m3u8"), atomically: true, encoding: .utf8)
        let s = FileScanner(store: store), first = await s.scan([folder])
        #expect(Set(first.files.map(\.title)) == ["Lamp", "Snow"]); #expect(first.unreadable == 1); #expect(first.files.allSatisfy { $0.artist == "Ana" && $0.cover?.hasSuffix("Cover.JPG") == true })
        #expect(first.files.first { $0.title == "Snow" }?.quality.tier == .hiRes); #expect(first.files.first { $0.title == "Lamp" }?.quality == AudioQuality(codec: "PCM", isLossless: true, bitDepth: 16, sampleRate: 44100, kbps: first.files.first { $0.title == "Lamp" }?.quality.kbps))
        let l = FileLibrary(first.files, lists: first.lists); try #require(l.playlists.map(\.title) == ["Nice"]); #expect(l.tracks(in: l.playlists[0]).map(\.title) == ["Snow"])
        // A new scanner starts from the saved index, and reads only what's new.
        #expect(await FileScanner(store: store).saved().files.count == 2)
        try FileManager.default.removeItem(at: music.appending(path: "01 - Ana - Lamp.wav")); let log = Log()
        let second = await FileScanner(store: store).scan([folder]) { _, n in log.add("\(n)") }
        #expect(second.files.map(\.title) == ["Snow"]); #expect(Set(log.all) == ["1"]) // Only the unreadable one again.
        // An unplugged drive keeps its songs. A folder taken off the list doesn't.
        try FileManager.default.moveItem(at: root.appending(path: "music"), to: root.appending(path: "gone"))
        #expect(await FileScanner(store: store).scan([folder]).files.count == 1); #expect(await FileScanner(store: store).scan([]).files.isEmpty)
    }
    @Test func measuresAWholeFile() async throws {
        let u = URL.temporaryDirectory.appending(path: "wave-\(UUID().uuidString).wav"); defer { try? FileManager.default.removeItem(at: u) }
        try makeSound(u, seconds: 100) { $0 < 50 ? 0.05 : 0.8 }
        let w = try #require(await Waveform.measure(u)), bars = w.bars(10); #expect(w.isComplete); #expect(bars[1]! < 0.1 && bars[8]! > 0.9)
    }
}
