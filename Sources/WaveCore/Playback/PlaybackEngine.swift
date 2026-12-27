import Foundation

public struct PlayerSnapshot: Sendable, Equatable {
    public var queue: [QueueItem] = []
    public var currentIndex: Int = 0
    public var isPlaying = false
    /// Position at `positionDate`; use `position(at:)` for the live value.
    public var position: TimeInterval = 0
    public var positionDate = Date.distantPast
    public var duration: TimeInterval = 0
    /// 0...1
    public var volume: Double = 1
    public var isMuted = false
    public var isShuffled = false
    public var repeatMode: RepeatMode = .off
    public var format = StreamFormat()
    public var isLiked = false
    /// False while this shows what was just asked for and Tidal hasn't confirmed it yet.
    public var isSettled = true

    public init() {}

    public var current: Track? { queue.indices.contains(currentIndex) ? queue[currentIndex].track : nil }

    public func position(at date: Date) -> TimeInterval {
        let live = isPlaying ? position + max(0, date.timeIntervalSince(positionDate)) : position
        return duration > 0 ? min(max(0, live), duration) : max(0, live)
    }
}

public enum EngineStatus: Sendable, Equatable {
    case connecting, ready, signedOut, notInstalled
    /// Tidal is open without the control port. Wave asks before restarting it.
    case needsRestart
    case failed(String)
}

public enum QueuePosition: String, Sendable { case now, next, last }

@MainActor
public protocol PlaybackEngine: AnyObject {
    var onSnapshot: ((PlayerSnapshot) -> Void)? { get set }
    var onStatus: ((EngineStatus) -> Void)? { get set }
    var onFailure: ((String) -> Void)? { get set }
    /// Whether a song is liked, for showing it before Tidal answers.
    var isLiked: (Track) -> Bool { get set }
    /// Whether the player's own window may stop drawing while it isn't in front.
    var rests: Bool { get set }
    /// Whether macOS may show the player in its own playing controls. Read when the player opens.
    var inIsland: Bool { get set }
    /// The player is open with the other choice for `inIsland`, so it has to restart first.
    var islandNeedsRestart: Bool { get }
    func start() async
    func stop()
    /// Closes the app that plays the music.
    func quitPlayer()
    func enqueue(_ tracks: [Track], at position: QueuePosition, startingAt index: Int)
    /// Adds the rest of a list that was still loading when `enqueue` started it.
    func append(_ tracks: [Track])
    func play()
    func pause()
    func next()
    func previous()
    func seek(to seconds: TimeInterval)
    func jump(to index: Int)
    func move(from source: Int, to destination: Int)
    func remove(_ item: QueueItem)
    func setVolume(_ value: Double)
    func toggleShuffle()
    func setRepeat(_ mode: RepeatMode)
    func toggleLike()
    /// Drops what comes after the current song.
    func keepOnlyCurrent()
}
