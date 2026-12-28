import Foundation

/// Plays files itself and hands everything else to Tidal.
///
/// A queue with only Tidal's songs is Tidal's to run, as it always was. As soon as a file is in it, Wave runs
/// the queue: it plays the files and gives Tidal one song at a time, with the next one lined up behind it.
@MainActor public final class MixedEngine: PlaybackEngine {
    public var onSnapshot: ((PlayerSnapshot) -> Void)?
    public var onStatus: ((EngineStatus) -> Void)?
    public var onFailure: ((String) -> Void)?
    public var isLiked: (Track) -> Bool = { _ in false } { didSet { tidal.isLiked = isLiked } }
    public var rests: Bool { get { tidal.rests } set { tidal.rests = newValue } }
    public var inIsland: Bool { get { tidal.inIsland } set { tidal.inIsland = newValue } }
    public var islandNeedsRestart: Bool { tidal.islandNeedsRestart }

    /// The copies of a song that are known right now, best first.
    public var choose: (Track) -> Choice = { Choice([.tidal($0)]) }
    /// The same, but may take a moment to ask Tidal.
    public var look: @MainActor (Track) async -> Choice = { Choice([.tidal($0)]) }
    /// Likes or unlikes a song that Tidal's player isn't on.
    public var likeByHand: (Track) -> Void = { _ in }
    /// A song from the server didn't play.
    public var onServerTrouble: () -> Void = {}

    public let tidal: any PlaybackEngine
    private let files: any SoundPlayer
    /// True while Wave runs the queue.
    public private(set) var isMixed = false
    /// The file that's playing, if it is one.
    public var file: URL? { if isMixed, case .file(let u, _) = current { u } else { nil } }

    /// What's shown while Wave runs the queue.
    private var s = PlayerSnapshot()
    /// What Tidal last reported.
    private var real = PlayerSnapshot()
    private var isReady = false
    private var current: Pick?, left: [Pick] = [], lined: (index: Int, pick: Pick)?
    private var wants = true, isConfirmed = false, hasPicked = false
    /// Where the last copy broke off, for the next one to carry on from.
    private var resume: TimeInterval?
    /// When a song from the server ran out of sound.
    private var stalled: Date?
    private var turn = 0, plan = 0, failures = 0, counter = 0
    private var switched = Date.distantPast
    private var straight: [QueueItem]?
    private var beat: Task<Void, Never>?

    public init(tidal: any PlaybackEngine, files: any SoundPlayer) {
        self.tidal = tidal; self.files = files
        tidal.onSnapshot = { [weak self] in self?.reported($0) }
        tidal.onStatus = { [weak self] st in self?.isReady = st == .ready; self?.onStatus?(st) }
        tidal.onFailure = { [weak self] text in
            guard let self else { return }
            if isMixed { if case .tidal = current { failed(text) } } else { onFailure?(text) }
        }
        files.onChange = { [weak self] playing, at, length in self?.filePlayed(playing, at, length) }
        files.onAdvance = { [weak self] in self?.advanced() }
        files.onEnd = { [weak self] in self?.finished() }
        files.onFailure = { [weak self] in guard let self else { return }; failed(current?.isFromServer == true ? "Your server couldn't play this song." : "Wave couldn't play this file.") }
    }
    public func start() async { await tidal.start() }
    public func stop() { beat?.cancel(); files.stop(); tidal.stop() }
    public func quitPlayer() { tidal.quitPlayer() }

    // MARK: Who runs the queue
    /// Tidal can take a list on its own when its copy comes first for every song.
    private func isTidals(_ tracks: [Track]) -> Bool {
        tracks.allSatisfy { t in let c = choose(t); return t.isTidals && c.isSure && c.picks.first == .tidal(t) && (isReady || c.picks.count == 1) || c.picks.isEmpty && t.isTidals }
    }
    private func takeOver() {
        guard !isMixed else { return }
        isMixed = true; s = real; straight = nil; lined = nil; left = []; wants = real.isPlaying
        if real.isShuffled { tidal.toggleShuffle() }
        if real.repeatMode != .off { tidal.setRepeat(.off) }
        current = real.current.map(Pick.tidal); isConfirmed = current != nil
        files.volume = real.volume; watch()
    }
    private func handBack() {
        guard isMixed else { return }
        isMixed = false; turn += 1; plan += 1; beat?.cancel(); files.stop(); current = nil; lined = nil; straight = nil
        if s.repeatMode != real.repeatMode { tidal.setRepeat(s.repeatMode) }
        if s.isShuffled != real.isShuffled { tidal.toggleShuffle() }
    }
    private func publish() { onSnapshot?(s) }
    private func items(_ t: [Track]) -> [QueueItem] { t.map { counter += 1; return QueueItem(id: "w\(counter)", track: $0) } }

    public func enqueue(_ tracks: [Track], at position: QueuePosition, startingAt index: Int) {
        if position == .now {
            guard tracks.indices.contains(index) else { return }
            if isTidals(tracks) { handBack(); tidal.enqueue(tracks, at: .now, startingAt: index); return }
            takeOver(); tidal.keepOnlyCurrent()
            s.queue = items(tracks); s.currentIndex = index; straight = nil; failures = 0; wants = true
            if s.isShuffled { mix() }
            return begin(s.currentIndex)
        }
        if !isMixed {
            if isTidals(tracks) { return tidal.enqueue(tracks, at: position, startingAt: index) }
            guard !real.queue.isEmpty else { return enqueue(tracks, at: .now, startingAt: 0) }
            takeOver(); tidal.keepOnlyCurrent()
        }
        let new = items(tracks)
        s.queue.insert(contentsOf: new, at: position == .next ? min(s.currentIndex + 1, s.queue.count) : s.queue.count)
        if let whole = straight { let at = position == .next ? (whole.firstIndex { $0.id == s.queue[s.currentIndex].id } ?? whole.count - 1) + 1 : whole.count; straight!.insert(contentsOf: new, at: at) }
        publish(); lineUp()
    }
    public func append(_ tracks: [Track]) {
        if !isMixed, isTidals(tracks) { return tidal.append(tracks) }
        enqueue(tracks, at: .last, startingAt: 0)
    }

    // MARK: Starting a song
    private func begin(_ index: Int) {
        guard s.queue.indices.contains(index) else { return }
        turn += 1; plan += 1; let mine = turn, track = s.queue[index].track
        s.currentIndex = index; s.position = 0; s.positionDate = .distantFuture // Holds at zero until sound starts.
        s.duration = track.duration; s.isPlaying = wants; s.isLiked = isLiked(track); s.isSettled = false
        current = nil; lined = nil; isConfirmed = false; resume = nil; stalled = nil; publish()
        let now = choose(track)
        if now.isSure { left = now.picks; return playNextPick() }
        files.stop(); hushTidal()
        // Tidal gets a moment to answer. After that the file plays, if there is one.
        func go(_ c: Choice) { guard mine == turn, isMixed, current == nil, !hasPicked else { return }; hasPicked = true; left = c.picks; playNextPick() }
        hasPicked = false
        Task { go(await look(track)) }
        Task { try? await Task.sleep(for: .seconds(now.picks.isEmpty ? 8 : 2.5)); go(now) }
    }
    private func hushTidal() { switched = .now; if real.isPlaying { tidal.pause() } }
    private func playNextPick() {
        guard !left.isEmpty else { return skipped("There's no copy of this song Wave can play.") }
        let pick = left.removeFirst()
        if case .tidal = pick, !isReady { return left.isEmpty ? skipped("Tidal isn't connected, and this song isn't in your files.") : playNextPick() }
        current = pick; isConfirmed = false; lined = nil; stalled = nil
        switch pick {
        case .file(let url, let q):
            hushTidal(); switched = .now; s.format = q.format(isOnServer: pick.isFromServer); files.volume = s.volume; files.load(url, playing: wants)
        case .tidal(let t):
            files.stop(); switched = .now
            tidal.enqueue([t], at: .now, startingAt: 0); if !wants { tidal.pause() }
        }
    }
    /// A copy that doesn't work gives way to the next one.
    private func failed(_ why: String) {
        if current?.isFromServer == true { onServerTrouble() }
        let at = s.position(at: .now); if isConfirmed, at > 5 { resume = at }
        if left.isEmpty { skipped(why) } else { playNextPick() }
    }
    private func carryOn() { if let at = resume { resume = nil; seek(to: at) } }
    private func skipped(_ why: String) {
        onFailure?(why); failures += 1; current = nil; files.stop(); hushTidal()
        if s.currentIndex + 1 < s.queue.count, failures < 5, wants { begin(s.currentIndex + 1) } else { rest() }
    }
    private func rest() { turn += 1; plan += 1; current = nil; lined = nil; wants = false; s.isPlaying = false; s.position = 0; s.positionDate = .now; s.isSettled = true; publish() }

    // MARK: What comes next
    private var following: Int? {
        if s.repeatMode == .one { return nil } // Started again when it ends.
        return s.currentIndex + 1 < s.queue.count ? s.currentIndex + 1 : s.repeatMode == .all && s.queue.count > 1 ? 0 : nil
    }
    /// Gets the next song ready in whichever player has the current one.
    private func lineUp() {
        guard isMixed, let now = current else { return }
        plan += 1; let mine = plan
        guard let n = following else { return line(nil) }
        let track = s.queue[n].track, known = choose(track)
        func use(_ c: Choice) {
            switch (now, c.picks.first) {
            case (.file, .file(let u, let q)): line((n, .file(u, q)))
            case (.tidal(let a), .tidal(let b)) where a.id != b.id && isConfirmed: line((n, .tidal(b)))
            default: line(nil)
            }
        }
        if known.isSure { return use(known) }
        Task { let c = await look(track); if mine == plan, isMixed { use(c) } }
    }
    private func line(_ new: (index: Int, pick: Pick)?) {
        let old = lined; lined = new
        guard old?.pick != new?.pick else { return }
        if case .file(let u, _) = new?.pick { files.prepare(u) } else { files.prepare(nil) }
        if case .tidal = old?.pick { tidal.keepOnlyCurrent() }
        if case .tidal(let t) = new?.pick { tidal.enqueue([t], at: .last, startingAt: 0) }
    }
    /// A player went on to the song that was lined up.
    private func advanced() {
        guard isMixed, let l = lined else { return }
        turn += 1; failures = 0; lined = nil; current = l.pick; s.currentIndex = l.index; left = Array(choose(s.queue[l.index].track).picks.drop { $0 != l.pick }.dropFirst())
        let t = s.queue[l.index].track; s.duration = t.duration; s.position = 0; s.positionDate = .now; s.isLiked = isLiked(t)
        stalled = nil
        if case .file(_, let q) = l.pick { s.format = q.format(isOnServer: l.pick.isFromServer); publish() }
        lineUp()
    }
    private func finished() {
        guard isMixed else { return }
        if s.repeatMode == .one { return begin(s.currentIndex) }
        if let n = following { begin(n) } else if s.repeatMode == .all { begin(0) } else { hushTidal(); files.stop(); rest() }
    }

    // MARK: What the players report
    private func filePlayed(_ playing: Bool, _ at: TimeInterval, _ length: TimeInterval) {
        guard isMixed, case .file = current else { return }
        s.isPlaying = playing; s.position = at; s.positionDate = .now; if length > 0 { s.duration = length }
        s.isSettled = playing == wants
        if playing { failures = 0; stalled = nil; if !isConfirmed { isConfirmed = true; publish(); lineUp(); return carryOn() } }
        else if wants, isConfirmed, current?.isFromServer == true, stalled == nil { stalled = .now }
        publish()
    }
    private func reported(_ new: PlayerSnapshot) {
        let before = real; real = new
        guard isMixed else { onSnapshot?(new); return }
        if new.isSettled, new.volume != before.volume { s.volume = new.volume; files.volume = new.volume }
        guard case .tidal(let t) = current else {
            guard new.isSettled, new.isPlaying else { return }
            // Tidal can take a moment to go quiet. Later than that, someone pressed play in Tidal itself.
            if Date.now.timeIntervalSince(switched) < 4 { tidal.pause() } else if current != nil { giveUp(new) }
            return
        }
        let wasEnding = isConfirmed && s.duration > 0 && s.position(at: .now) >= s.duration - 2
        if new.current?.id == t.id {
            if wasEnding, wants, new.isSettled, !new.isPlaying { return finished() }
            show(new)
            if new.isSettled, isConfirmed { wants = new.isPlaying }
            if !isConfirmed, new.isSettled, new.isPlaying || !wants { isConfirmed = true; failures = 0; publish(); lineUp(); return carryOn() }
            publish()
        } else if isConfirmed, let l = lined, case .tidal(let n) = l.pick, new.current?.id == n.id {
            advanced(); isConfirmed = true; show(new); publish()
        } else if isConfirmed, new.isSettled, new.current != nil {
            if wasEnding { finished() } else { giveUp(new) } // Tidal went on by itself, or someone picked a song there.
        }
    }
    private func show(_ new: PlayerSnapshot) {
        s.position = new.position; s.positionDate = new.positionDate; s.isPlaying = new.isPlaying; if new.duration > 0 { s.duration = new.duration }
        s.format = new.format; s.isSettled = new.isSettled
        if likesOnTidal { s.isLiked = new.isLiked }
    }
    private func giveUp(_ new: PlayerSnapshot) { handBack(); onSnapshot?(new) }
    /// Catches an ending Tidal didn't report, and a song that never starts.
    private func watch() {
        beat?.cancel()
        beat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, isMixed, !Task.isCancelled else { return }
                if current?.isFromServer == true {
                    if !wants { stalled = nil } else if !isConfirmed ? Date.now.timeIntervalSince(switched) > 12 : stalled.map({ Date.now.timeIntervalSince($0) > 15 }) ?? false { failed("Your server took too long to answer.") }
                }
                guard case .tidal = current else { continue }
                if isConfirmed, s.isPlaying, s.duration > 0, s.position + Date.now.timeIntervalSince(s.positionDate) > s.duration + 1.5 { finished() }
                else if !isConfirmed, wants, Date.now.timeIntervalSince(switched) > 12 { failed("Tidal couldn't load this song.") }
            }
        }
    }

    // MARK: Controls
    public func play() { setPlaying(true) }
    public func pause() { setPlaying(false) }
    private func setPlaying(_ on: Bool) {
        guard isMixed else { return on ? tidal.play() : tidal.pause() }
        wants = on; failures = 0; if on, !isConfirmed, current?.isFromServer == true { switched = .now }
        switch current {
        case .file: on ? files.play() : files.pause()
        case .tidal: on ? tidal.play() : tidal.pause()
        case nil: if on, s.isSettled { begin(s.currentIndex) } else { s.isPlaying = on; publish() }
        }
    }
    public func next() {
        guard isMixed else { return tidal.next() }
        wants = true; failures = 0
        if s.currentIndex + 1 < s.queue.count { begin(s.currentIndex + 1) } else if s.repeatMode == .all { begin(0) } else { hushTidal(); files.stop(); rest() }
    }
    public func previous() {
        guard isMixed else { return tidal.previous() }
        if s.position(at: .now) > 3 || s.currentIndex == 0 { seek(to: 0) } else { wants = true; begin(s.currentIndex - 1) }
    }
    public func seek(to seconds: TimeInterval) {
        guard isMixed else { return tidal.seek(to: seconds) }
        let to = min(max(0, seconds), max(0, s.duration - 0.5))
        switch current {
        case .file: s.position = to; s.positionDate = .distantFuture; publish(); files.seek(to: to) // Holds there until sound comes, which can take a moment from a server.
        case .tidal: tidal.seek(to: to)
        case nil: break
        }
    }
    public func jump(to index: Int) {
        guard isMixed else { return tidal.jump(to: index) }
        wants = true; failures = 0; begin(index)
    }
    public func move(from source: Int, to destination: Int) {
        guard isMixed else { return tidal.move(from: source, to: destination) }
        guard s.queue.indices.contains(source), s.queue.indices.contains(destination) else { return }
        s.queue.insert(s.queue.remove(at: source), at: destination)
        s.currentIndex = QueueMath.currentIndex(s.currentIndex, movingFrom: source, to: destination); publish(); lineUp()
    }
    public func remove(_ item: QueueItem) {
        guard isMixed else { return tidal.remove(item) }
        guard let i = s.queue.firstIndex(where: { $0.id == item.id }), i != s.currentIndex else { return }
        s.queue.remove(at: i); s.currentIndex = QueueMath.currentIndex(s.currentIndex, removing: i); straight?.removeAll { $0.id == item.id }; publish(); lineUp()
    }
    public func keepOnlyCurrent() {
        guard isMixed else { return tidal.keepOnlyCurrent() }
        s.queue = Array(s.queue.prefix(s.currentIndex + 1)); publish(); lineUp()
    }
    public func setVolume(_ value: Double) {
        let v = min(max(0, value), 1); tidal.setVolume(v)
        if isMixed { s.volume = v; files.volume = v; publish() }
    }
    private func mix() {
        straight = s.queue; let now = s.queue.remove(at: s.currentIndex)
        s.queue = [now] + s.queue.shuffled(); s.currentIndex = 0
    }
    public func toggleShuffle() {
        guard isMixed else { return tidal.toggleShuffle() }
        s.isShuffled.toggle()
        if s.queue.indices.contains(s.currentIndex) {
            if s.isShuffled { mix() } else if let whole = straight { let id = s.queue[s.currentIndex].id; s.queue = whole; s.currentIndex = whole.firstIndex { $0.id == id } ?? 0; straight = nil }
        }
        publish(); lineUp()
    }
    public func setRepeat(_ mode: RepeatMode) {
        guard isMixed else { return tidal.setRepeat(mode) }
        s.repeatMode = mode; publish(); lineUp()
    }
    /// Tidal's own heart only works for the song Tidal is on.
    private var likesOnTidal: Bool { if case .tidal(let t) = current { t.id == s.current?.id } else { false } }
    /// Whether a like for the current song goes through Tidal's player.
    public var likesThroughPlayer: Bool { !isMixed || likesOnTidal && isConfirmed }
    public func toggleLike() {
        if likesThroughPlayer { return tidal.toggleLike() }
        guard let t = s.current else { return }
        likeByHand(t); refreshLike()
    }
    public func refreshLike() { guard isMixed, !likesOnTidal, let t = s.current else { return }; s.isLiked = isLiked(t); publish() }
    /// Looks at the next song again, after the choice of sources has changed.
    public func sourcesChanged() { if isMixed { lineUp() } }
}
