import Foundation

/// Where the song is, and where the listener hears it. Wireless speakers play a moment after the player does.
public struct SongClock: Equatable, Sendable {
    public var position: TimeInterval = 0, date = Date.distantPast, duration: TimeInterval = 0, isPlaying = false
    /// How long the speakers take to play what they're sent.
    public var lag: TimeInterval = 0
    /// Where the song last started or was moved to. Lyrics wait here until the sound catches up.
    public var held: TimeInterval = 0
    public init() {}
    public init(position: TimeInterval, date: Date, duration: TimeInterval, isPlaying: Bool, lag: TimeInterval = 0, held: TimeInterval = 0) {
        self.position = position; self.date = date; self.duration = duration; self.isPlaying = isPlaying; self.lag = lag; self.held = held
    }
    public func position(at now: Date) -> TimeInterval {
        let live = isPlaying ? position + max(0, now.timeIntervalSince(date)) : position
        return duration > 0 ? min(max(0, live), duration) : max(0, live)
    }
    public func heard(at now: Date) -> TimeInterval {
        let at = position(at: now)
        return lag > 0 ? max(at - lag, min(at, held)) : at - lag
    }
    /// The next clock, noticing when the song changed or jumped.
    public func followed(by new: SongClock, isNewSong: Bool, at now: Date) -> SongClock {
        var next = new; next.lag = lag
        let at = new.position(at: now)
        next.held = isNewSong || abs(at - position(at: now)) > 1 ? at : held
        return next
    }
}
