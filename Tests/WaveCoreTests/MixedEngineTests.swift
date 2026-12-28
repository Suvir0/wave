import Foundation
import Testing
@testable import WaveCore

@MainActor private final class FakeFiles: SoundPlayer {
    var onChange: ((Bool, TimeInterval, TimeInterval) -> Void)?, onAdvance: (() -> Void)?, onEnd: (() -> Void)?, onFailure: (() -> Void)?
    var volume = 1.0, loaded: URL?, next: URL?, isPlaying = false, at = 0.0, isSlow = false
    func tell() { onChange?(isPlaying, at, 100) }
    func load(_ url: URL, playing: Bool) { loaded = url; next = nil; at = 0; isPlaying = playing; tell() }
    func prepare(_ url: URL?) { next = url }
    func play() { isPlaying = true; tell() }
    func pause() { isPlaying = false; tell() }
    func seek(to seconds: TimeInterval) { at = seconds; if !isSlow { tell() } }
    func stop() { loaded = nil; next = nil; isPlaying = false }
    func end() { at = 100; if let n = next { loaded = n; next = nil; at = 0; onAdvance?(); tell() } else { loaded = nil; isPlaying = false; onEnd?() } }
}
@MainActor @Suite struct MixedEngineTests {
    private let tidal = MockEngine(), files = FakeFiles()
    private func t(_ id: String) -> Track { Track(id: id, title: id, artist: "", duration: 100) }
    private func url(_ id: String) -> URL { URL(filePath: "/\(id.dropFirst(5)).flac") }
    /// IDs that start with "file:" are files. The rest are Tidal's.
    private final class Seen { var last = PlayerSnapshot(), failures: [String] = [] }
    private func engine(picks: [String: [Pick]] = [:]) async -> (MixedEngine, Seen) {
        let e = MixedEngine(tidal: tidal, files: files), seen = Seen()
        e.choose = { [url] t in Choice(picks[t.id] ?? (t.isFile ? [.file(url(t.id), AudioQuality(codec: "FLAC", isLossless: true))] : [.tidal(t)])) }
        e.look = { e.choose($0) }; e.onSnapshot = { seen.last = $0 }; e.onFailure = { seen.failures.append($0) }
        await e.start(); return (e, seen)
    }
    @Test func tidalKeepsItsOwnQueues() async {
        let (e, seen) = await engine(); e.enqueue([t("1"), t("2")], at: .now, startingAt: 1)
        #expect(!e.isMixed); #expect(tidal.state.queue.count == 2); #expect(seen.last.current?.id == "2")
    }
    @Test func goesFromFileToTidalAndBack() async {
        let (e, seen) = await engine(); e.enqueue([t("file:a"), t("1"), t("2"), t("file:b"), t("file:c")], at: .now, startingAt: 0)
        #expect(e.isMixed); #expect(files.loaded == url("file:a") && files.isPlaying); #expect(files.next == nil); #expect(seen.last.format.isFile)
        files.end(); #expect(seen.last.current?.id == "1"); #expect(tidal.state.isPlaying); #expect(files.loaded == nil)
        #expect(tidal.state.queue.map(\.track.id) == ["1", "2"]) // The next one waits in Tidal, so there's no gap.
        tidal.next(); #expect(seen.last.currentIndex == 2); #expect(seen.last.current?.id == "2")
        tidal.seek(to: 99.5); tidal.pause() // How Tidal looks when its queue runs out.
        #expect(seen.last.current?.id == "file:b"); #expect(files.isPlaying && !tidal.state.isPlaying); #expect(files.next == url("file:c"))
        files.end(); #expect(seen.last.currentIndex == 4); #expect(files.loaded == url("file:c"))
        files.end(); #expect(!seen.last.isPlaying); #expect(seen.last.currentIndex == 4)
        e.play(); #expect(files.loaded == url("file:c") && files.isPlaying)
    }
    @Test func addingAFileTakesOverWithoutStopping() async {
        let (e, seen) = await engine(); e.enqueue([t("1"), t("2"), t("3")], at: .now, startingAt: 0)
        e.enqueue([t("file:a")], at: .next, startingAt: 0)
        #expect(e.isMixed); #expect(tidal.state.isPlaying && tidal.state.current?.id == "1"); #expect(tidal.state.queue.count == 1)
        #expect(seen.last.queue.map(\.track.id) == ["1", "file:a", "2", "3"])
        e.next(); #expect(files.isPlaying && !tidal.state.isPlaying)
        e.enqueue([t("5"), t("6")], at: .now, startingAt: 0); #expect(!e.isMixed); #expect(files.loaded == nil); #expect(tidal.state.queue.count == 2 && seen.last.current?.id == "5")
    }
    @Test func editsChangeWhatIsLinedUp() async {
        let (e, seen) = await engine(); e.enqueue([t("file:a"), t("file:b"), t("file:c")], at: .now, startingAt: 0)
        #expect(files.next == url("file:b")); e.move(from: 2, to: 1); #expect(files.next == url("file:c"))
        e.remove(seen.last.queue[1]); #expect(files.next == url("file:b")); e.setRepeat(.one); #expect(files.next == nil)
        files.end(); #expect(files.loaded == url("file:a") && seen.last.currentIndex == 0)
        e.setRepeat(.all); e.jump(to: 1); #expect(files.next == url("file:a")); files.end(); #expect(seen.last.currentIndex == 0)
    }
    @Test func shuffleComesBackInOrder() async {
        let (e, seen) = await engine(), all = (0..<20).map { t("file:\($0)") }; e.enqueue(all, at: .now, startingAt: 5)
        e.toggleShuffle(); #expect(seen.last.current?.id == "file:5" && seen.last.queue.count == 20); #expect(seen.last.queue.map(\.track.id) != all.map(\.id))
        e.enqueue([t("file:x")], at: .last, startingAt: 0); e.toggleShuffle(); #expect(seen.last.queue.map(\.track.id) == all.map(\.id) + ["file:x"]); #expect(seen.last.currentIndex == 5)
    }
    @Test func brokenCopiesGiveWay() async {
        let bad = Pick.file(URL(filePath: "/bad.flac"), AudioQuality(codec: "FLAC", isLossless: true))
        let (e, seen) = await engine(picks: ["1": [bad, .tidal(t("1"))], "file:gone": []])
        e.enqueue([t("1"), t("file:gone"), t("file:c")], at: .now, startingAt: 0); #expect(files.loaded?.lastPathComponent == "bad.flac")
        files.onFailure?(); #expect(tidal.state.isPlaying && seen.last.current?.id == "1"); #expect(seen.failures.isEmpty)
        e.next(); #expect(seen.failures.count == 1); #expect(seen.last.current?.id == "file:c" && files.isPlaying)
    }
    @Test func carriesOnWhenTheServerDropsOut() async {
        let far = Pick.file(URL(string: "http://nas/a")!, AudioQuality(codec: "FLAC", isLossless: true)), here = Pick.file(url("file:a"), AudioQuality(codec: "FLAC", isLossless: true))
        let (e, seen) = await engine(picks: ["1": [far, here]]); var troubles = 0; e.onServerTrouble = { troubles += 1 }
        e.enqueue([t("1"), t("file:b")], at: .now, startingAt: 0); #expect(files.loaded?.host() == "nas"); #expect(seen.last.format.isOnServer && !seen.last.format.isFile)
        files.at = 40; files.tell(); files.onFailure?()
        #expect(files.loaded == url("file:a") && abs(files.at - 40) < 1); #expect(troubles == 1 && seen.failures.isEmpty); #expect(seen.last.format.isFile && seen.last.current?.id == "1")
        e.next(); #expect(files.loaded == url("file:b") && files.at == 0)
    }
    @Test func pauseSeekVolumeAndLikes() async {
        let (e, seen) = await engine(); var liked = Set<String>(); e.isLiked = { liked.contains($0.id) }; e.likeByHand = { liked.insert($0.id) }
        e.enqueue([t("file:a")], at: .now, startingAt: 0); e.seek(to: 40); #expect(files.at == 40)
        e.pause(); #expect(!files.isPlaying && !seen.last.isPlaying); #expect(abs(seen.last.position(at: .now + 9) - 40) < 0.1)
        e.setVolume(0.3); #expect(files.volume == 0.3 && tidal.state.volume == 0.3); e.toggleLike(); #expect(seen.last.isLiked)
        e.play(); e.previous(); #expect(files.at == 0)
    }
    @Test func theClockWaitsForSoundAfterAJump() async {
        let (e, seen) = await engine(); e.enqueue([t("file:a")], at: .now, startingAt: 0); files.isSlow = true
        e.seek(to: 40); #expect(seen.last.position(at: .now + 9) == 40)
        files.tell(); #expect(seen.last.position(at: .now + 9) > 48)
    }
    @Test func slowAnswersDontStartTheWrongSong() async throws {
        let (e, seen) = await engine(); let sure = e.choose
        e.choose = { $0.id == "file:slow" ? Choice(sure($0).picks, isSure: false) : sure($0) }
        e.look = { try? await Task.sleep(for: .milliseconds(80)); return sure($0) }
        e.enqueue([t("file:slow"), t("file:b")], at: .now, startingAt: 0); #expect(files.loaded == nil); #expect(seen.last.current?.id == "file:slow")
        e.next(); #expect(files.loaded == url("file:b")); try await Task.sleep(for: .milliseconds(200)); #expect(files.loaded == url("file:b"))
        e.jump(to: 0); try await Task.sleep(for: .milliseconds(200)); #expect(files.loaded == url("file:slow"))
    }
}
