import SwiftUI
import WaveCore

/// What the player is doing, split up so each view redraws only when something it shows has changed.
@MainActor @Observable
final class Player {
    private(set) var queue: [QueueItem] = []
    private(set) var currentIndex = 0
    private(set) var current: Track?
    private(set) var isPlaying = false
    private(set) var clock = Clock()
    private(set) var volume = 1.0
    private(set) var isShuffled = false
    private(set) var repeatMode = RepeatMode.off
    private(set) var format = StreamFormat()
    private(set) var isLiked = false

    typealias Clock = SongClock
    /// How far behind the speakers play. Lyrics follow what's heard.
    var lag: TimeInterval { get { clock.lag } set { if abs(newValue - clock.lag) > 0.005 { clock.lag = newValue } } }
    var duration: TimeInterval { clock.duration }
    func position(at date: Date) -> TimeInterval { clock.position(at: date) }
    func heard(at date: Date) -> TimeInterval { clock.heard(at: date) }

    func update(_ s: PlayerSnapshot) {
        func set<T: Equatable>(_ key: ReferenceWritableKeyPath<Player, T>, _ new: T) { if self[keyPath: key] != new { self[keyPath: key] = new } }
        let isNewSong = s.current?.id != current?.id
        set(\.queue, s.queue); set(\.currentIndex, s.currentIndex); set(\.current, s.current); set(\.isPlaying, s.isPlaying)
        set(\.volume, s.volume); set(\.isShuffled, s.isShuffled); set(\.repeatMode, s.repeatMode); set(\.isLiked, s.isLiked)
        if !s.format.detail.isEmpty || s.current == nil { set(\.format, s.format) } // Kept between songs so the badge doesn't blink.
        // Tidal reports its position every few seconds. Small corrections would only make things twitch.
        let now = Date.now, new = clock.followed(by: Clock(position: s.position, date: s.positionDate, duration: s.duration, isPlaying: s.isPlaying), isNewSong: isNewSong, at: now)
        if new.held != clock.held || new.duration != clock.duration || new.isPlaying != clock.isPlaying || (new.date > now) != (clock.date > now) || abs(new.position(at: now) - clock.position(at: now)) > 0.06 { set(\.clock, new) }
    }
}
