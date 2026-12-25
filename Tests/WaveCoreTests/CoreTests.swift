import Foundation
import Testing
@testable import WaveCore

@Suite struct LyricsTests {
    @Test func parsesStampsRepeatsAndOffset() {
        let l = Lyrics(lrc: "[ar:X]\n[offset:500]\n[00:10.50]Hello\n[00:05.00][01:00.00]Again\n")
        #expect(l.lines.map(\.text) == ["Again", "Hello", "Again"])
        #expect(l.lines.map(\.time) == [4.5, 10, 59.5])
    }
    @Test func findsCurrentLine() {
        let l = Lyrics(lrc: "[00:01.00]a\n[00:02.00]b\n[00:03.00]c")
        #expect(l.index(at: 0.5) == nil)
        #expect(l.index(at: 2) == 1)
        #expect(l.index(at: 99) == 2)
    }
    @Test func plainIsNotSynced() {
        #expect(!Lyrics(plain: "a\nb").isSynced)
        #expect(Lyrics(plain: "a\nb").index(at: 5) == nil)
        #expect(!Lyrics(lrc: "").isSynced)
    }
}

@MainActor @Suite struct QueueTests {
    func engine(_ n: Int, at i: Int = 0) -> MockEngine {
        let e = MockEngine()
        e.enqueue((0..<n).map { Track(id: "\($0)", title: "\($0)", artist: "", duration: 100) }, at: .now, startingAt: i)
        return e
    }
    @Test func everyMoveKeepsTheCurrentSong() {
        for cur in 0..<5 { for a in 0..<5 { for b in 0..<5 {
            let e = engine(5, at: cur)
            e.move(from: a, to: b)
            #expect(e.state.current?.id == "\(cur)")
        } } }
    }
    @Test func removeKeepsCurrentAndRefusesIt() {
        let e = engine(4, at: 2)
        e.remove(e.state.queue[0]); #expect(e.state.current?.id == "2")
        e.remove(e.state.queue[1]); #expect(e.state.queue.count == 3)
    }
    @Test func addsNextAndLast() {
        let e = engine(3, at: 1)
        let t = { Track(id: $0, title: $0, artist: "", duration: 1) }
        e.enqueue([t("n")], at: .next, startingAt: 0); e.enqueue([t("l")], at: .last, startingAt: 0)
        #expect(e.state.queue.map(\.track.id) == ["0", "1", "n", "2", "l"])
    }
    @Test func seekClampsAndPauseHolds() {
        let e = engine(1)
        e.seek(to: 500); #expect(e.state.position == 100)
        e.seek(to: 20); e.pause()
        #expect(abs(e.state.position(at: .now + 50) - 20) < 0.5)
    }
}

@Test func formatLabels() {
    #expect(StreamFormat(tier: "HI_RES_LOSSLESS", bitDepth: 24, sampleRate: 44100).detail == "24-bit 44.1 kHz")
    #expect(StreamFormat(tier: "HI_RES_LOSSLESS", bitDepth: 24, sampleRate: 96000).detail == "24-bit 96 kHz")
    #expect(StreamFormat(tier: "HIGH").detail == "Low")
}
