import Foundation
import Testing
@testable import WaveCore

struct SpeakerTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 0)
    @Test func lyricsFollowWhatIsHeard() {
        let c = SongClock(position: 60, date: t0, duration: 200, isPlaying: true, lag: 2, held: 0)
        #expect(c.position(at: t0 + 10) == 70 && c.heard(at: t0 + 10) == 68)
        #expect(SongClock(position: 60, date: t0, duration: 200, isPlaying: true).heard(at: t0 + 10) == 70)
        #expect(SongClock(position: 60, date: t0, duration: 200, isPlaying: true, lag: -0.5).heard(at: t0) == 60.5)
    }
    /// After a click on a line, that line stays lit until the speaker reaches it.
    @Test func waitsForTheSoundAfterAJump() {
        let old = SongClock(position: 10, date: t0, duration: 200, isPlaying: true, lag: 2, held: 0)
        let c = old.followed(by: SongClock(position: 90, date: t0, duration: 200, isPlaying: true), isNewSong: false, at: t0)
        #expect(c.lag == 2 && c.held == 90)
        #expect([0, 1, 2, 3].map { c.heard(at: t0 + $0) } == [90, 90, 90, 91])
        let steady = c.followed(by: SongClock(position: 95.1, date: t0 + 5, duration: 200, isPlaying: true), isNewSong: false, at: t0 + 5)
        #expect(steady.held == 90)
        let next = steady.followed(by: SongClock(position: 0, date: t0 + 6, duration: 180, isPlaying: true), isNewSong: true, at: t0 + 6)
        #expect(next.held == 0 && next.heard(at: t0 + 7) == 0 && next.heard(at: t0 + 9) == 1)
    }
    @Test func addsUpTheDelay() {
        #expect(Speakers.seconds(frames: [88200, 0, 441, 441], rate: 44100) == 2.02)
        #expect(Speakers.seconds(frames: [1], rate: 0) == 0 && Speakers.seconds(frames: [.max, .max], rate: 48000) == 0)
    }
    @Test func keepsTimingInReach() {
        #expect(Preferences(saved: Data(#"{"speakerTiming":{"a":99,"b":-0.4}}"#.utf8)).speakerTiming == ["a": 3, "b": -0.4])
        var p = Preferences(saved: Data(#"{"songTiming":{"1":-99,"2":0.3}}"#.utf8)); p.reset()
        #expect(p.songTiming == ["1": -3, "2": 0.3])
    }
}
