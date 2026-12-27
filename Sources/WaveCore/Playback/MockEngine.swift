import Foundation

/// Plays silence on a clock. Used for the sample library, design work and tests.
@MainActor
public final class MockEngine: PlaybackEngine {
    public var onSnapshot: ((PlayerSnapshot) -> Void)?
    public var onStatus: ((EngineStatus) -> Void)?
    public var onFailure: ((String) -> Void)?
    public var isLiked: (Track) -> Bool = { _ in false }
    public var rests = true
    public func quitPlayer() {}
    public var inIsland = false
    public var islandNeedsRestart: Bool { false }
    public private(set) var state = PlayerSnapshot()
    private var timer: Task<Void, Never>?
    private var counter = 0
    private var liked: Set<String> = []

    public init() {}

    public func start() async {
        onStatus?(.ready)
        publish()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                self?.tick()
            }
        }
    }
    public func stop() { timer?.cancel() }

    private func tick() {
        guard state.isPlaying, state.duration > 0, state.position(at: .now) >= state.duration else { return }
        if state.repeatMode == .one { seek(to: 0) } else { next() }
    }
    private func publish() {
        state.duration = state.current?.duration ?? 0
        state.isLiked = state.current.map { liked.contains($0.id) } ?? false
        state.format = StreamFormat(tier: "HI_RES_LOSSLESS", codec: "flac", bitDepth: 24, sampleRate: 96000)
        onSnapshot?(state)
    }
    private func rebase(_ position: TimeInterval) { state.position = position; state.positionDate = .now }

    public func enqueue(_ tracks: [Track], at position: QueuePosition, startingAt index: Int) {
        let items = tracks.map { t in counter += 1; return QueueItem(id: "m\(counter)", track: t) }
        switch position {
        case .now: state.queue = items; state.currentIndex = index; state.isPlaying = true; rebase(0)
        case .next: state.queue.insert(contentsOf: items, at: min(state.currentIndex + 1, state.queue.count))
        case .last: state.queue += items
        }
        publish()
    }
    public func append(_ tracks: [Track]) { enqueue(tracks, at: .last, startingAt: 0) }
    public func play() { rebase(state.position); state.isPlaying = true; publish() }
    public func pause() { let p = state.position(at: .now); state.isPlaying = false; rebase(p); publish() }
    public func next() {
        if state.currentIndex + 1 < state.queue.count { jump(to: state.currentIndex + 1) }
        else if state.repeatMode == .all { jump(to: 0) }
        else { state.isPlaying = false; rebase(0); publish() }
    }
    public func previous() {
        if state.position(at: .now) > 3 || state.currentIndex == 0 { seek(to: 0) } else { jump(to: state.currentIndex - 1) }
    }
    public func seek(to seconds: TimeInterval) { rebase(min(max(0, seconds), state.duration)); publish() }
    public func jump(to index: Int) {
        guard state.queue.indices.contains(index) else { return }
        state.currentIndex = index; state.isPlaying = true; rebase(0); publish()
    }
    public func move(from source: Int, to destination: Int) {
        guard state.queue.indices.contains(source), state.queue.indices.contains(destination) else { return }
        state.queue.insert(state.queue.remove(at: source), at: destination)
        state.currentIndex = QueueMath.currentIndex(state.currentIndex, movingFrom: source, to: destination)
        publish()
    }
    public func remove(_ item: QueueItem) {
        guard let i = state.queue.firstIndex(of: item), i != state.currentIndex else { return }
        state.queue.remove(at: i)
        state.currentIndex = QueueMath.currentIndex(state.currentIndex, removing: i)
        publish()
    }
    public func keepOnlyCurrent() { state.queue = Array(state.queue.prefix(state.currentIndex + 1)); publish() }
    public func setVolume(_ value: Double) { state.volume = min(max(0, value), 1); publish() }
    public func toggleShuffle() {
        state.isShuffled.toggle()
        if state.isShuffled, state.currentIndex + 1 < state.queue.count {
            state.queue[(state.currentIndex + 1)...].shuffle()
        }
        publish()
    }
    public func setRepeat(_ mode: RepeatMode) { state.repeatMode = mode; publish() }
    public func toggleLike() {
        guard let id = state.current?.id else { return }
        if liked.remove(id) == nil { liked.insert(id) }
        publish()
    }
}
