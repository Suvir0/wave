import AVFoundation
import Foundation

/// Plays one sound file after another.
@MainActor public protocol SoundPlayer: AnyObject {
    /// Playing or not, where it is and how long the file is.
    var onChange: ((_ isPlaying: Bool, _ position: TimeInterval, _ duration: TimeInterval) -> Void)? { get set }
    /// Went on to the file given to `prepare`.
    var onAdvance: (() -> Void)? { get set }
    var onEnd: (() -> Void)? { get set }
    var onFailure: (() -> Void)? { get set }
    var volume: Double { get set }
    func load(_ url: URL, playing: Bool)
    /// Lines up the file that follows, so there's no gap. Nil means nothing follows.
    func prepare(_ url: URL?)
    func play()
    func pause()
    func seek(to seconds: TimeInterval)
    func stop()
}

@MainActor public final class FilePlayer: SoundPlayer {
    public var onChange: ((Bool, TimeInterval, TimeInterval) -> Void)?
    public var onAdvance: (() -> Void)?, onEnd: (() -> Void)?, onFailure: (() -> Void)?
    private let player = AVQueuePlayer()
    private var now: AVPlayerItem?, next: AVPlayerItem?
    private var watchers: [NSKeyValueObservation] = [], itemWatch: NSKeyValueObservation?, ends: [NSObjectProtocol] = [], clock: Any?
    private var seeking = 0
    public var volume: Double { get { Double(player.volume) } set { player.volume = Float(min(max(0, newValue), 1)) } }

    public init() {
        player.automaticallyWaitsToMinimizeStalling = false; player.allowsExternalPlayback = false; player.preventsDisplaySleepDuringVideoPlayback = false
        watchers = [player.observe(\.timeControlStatus) { [weak self] _, _ in Task { @MainActor in self?.report() } }]
        for (name, failed) in [(AVPlayerItem.didPlayToEndTimeNotification, false), (AVPlayerItem.failedToPlayToEndTimeNotification, true)] {
            ends.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let id = (n.object as? AVPlayerItem).map(ObjectIdentifier.init)
                MainActor.assumeIsolated { self?.ended(id, failed: failed) }
            })
        }
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 2, timescale: 1), queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.report() } }
    }
    private func ended(_ id: ObjectIdentifier?, failed: Bool) {
        guard let now, id == ObjectIdentifier(now) else { return }
        if failed { onFailure?(); return }
        guard let following = next else { self.now = nil; onEnd?(); return }
        player.automaticallyWaitsToMinimizeStalling = (following.asset as? AVURLAsset)?.url.isFileURL == false
        self.now = following; next = nil; watch(following); onAdvance?(); report()
    }
    private func watch(_ item: AVPlayerItem) {
        itemWatch = item.observe(\.status, options: [.initial]) { [weak self, weak item] _, _ in Task { @MainActor in
            guard let self, let item, item === self.now else { return }
            if item.status == .failed { self.onFailure?() } else if item.status == .readyToPlay { self.report() }
        } }
    }
    private func item(_ url: URL) -> AVPlayerItem {
        // Without exact timing, moving to a place in a FLAC or MP3 is a guess from the file's size. The sound can end up half a minute from where the clock says.
        AVPlayerItem(asset: AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
    }
    private func report() {
        guard let now, seeking == 0, now.status == .readyToPlay else { return }
        let at = player.currentTime().seconds, all = now.duration.seconds
        onChange?(player.timeControlStatus == .playing, at.isFinite ? at : 0, all.isFinite ? all : 0)
    }
    public func load(_ url: URL, playing: Bool) {
        player.removeAllItems(); next = nil; seeking = 0; player.automaticallyWaitsToMinimizeStalling = !url.isFileURL
        let i = item(url); now = i; player.insert(i, after: nil); watch(i)
        if playing { player.play() } else { player.pause() }
    }
    public func prepare(_ url: URL?) {
        if let next, let url, (next.asset as? AVURLAsset)?.url == url { return }
        if let next { player.remove(next) }; next = nil
        guard let url, let now else { return }
        let i = item(url); if player.canInsert(i, after: now) { player.insert(i, after: now); next = i }
    }
    public func play() { player.play() }
    public func pause() { player.pause() }
    public func seek(to seconds: TimeInterval) {
        guard now != nil else { return }
        seeking += 1; let mine = now
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in Task { @MainActor in
            guard let self, mine === self.now else { return }
            self.seeking = max(0, self.seeking - 1); self.report()
        } }
    }
    public func stop() { player.pause(); player.removeAllItems(); now = nil; next = nil; itemWatch = nil; seeking = 0 }
}
