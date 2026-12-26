import Foundation

/// One listen. Kept only on this Mac.
public struct Play: Codable, Hashable, Sendable {
    public var date: Date, seconds: Double, track: Track
    public init(date: Date, seconds: Double, track: Track) { self.date = date; self.seconds = seconds; self.track = track }
    /// Last.fm's own rule: longer than 30 seconds, and heard for half its length or 4 minutes.
    public var isScrobble: Bool { track.duration > 30 && seconds >= min(track.duration / 2, 240) }
}

/// Turns what the player reports into listens, counting time heard rather than time passed.
public struct PlayMeter: Sendable {
    private struct Now { var track: Track, start: Date, heard = 0.0, date: Date, position: TimeInterval, isPlaying: Bool }
    private var now: Now?
    public init() {}

    /// Returns a listen when one has just ended. `started` is true when another song has begun.
    public mutating func update(_ track: Track?, isPlaying: Bool, position: TimeInterval, at date: Date) -> (ended: Play?, started: Bool) {
        count(to: position, date)
        if let n = now, let track, n.track.id == track.id {
            let again = position < 10 && position + 10 < n.position && isEnough(n) // On repeat, or started over after hearing enough of it.
            if !again {
                if n.track.title.isEmpty || n.track.duration == 0 { now!.track = track }
                now!.isPlaying = isPlaying; now!.position = position; now!.date = date
                return (nil, false)
            }
        }
        let ended = finish()
        guard let track, isPlaying else { return (ended, false) }
        now = Now(track: track, start: date, date: date, position: position, isPlaying: true)
        return (ended, true)
    }
    /// Ends the current listen, for when Wave quits.
    public mutating func finish(at date: Date? = nil) -> Play? {
        guard let n = now else { return nil }
        if let date { count(to: n.position + date.timeIntervalSince(n.date), date) }
        defer { now = nil }
        guard let n = now, isEnough(n), !n.track.title.isEmpty else { return nil }
        return Play(date: n.start, seconds: n.track.duration > 0 ? min(n.heard, n.track.duration) : n.heard, track: n.track)
    }
    private func isEnough(_ n: Now) -> Bool { n.heard >= (n.track.duration > 0 ? min(30, n.track.duration / 2) : 30) }
    private mutating func count(to position: TimeInterval, _ date: Date) {
        guard let n = now, n.isPlaying else { return }
        let passed = max(0, date.timeIntervalSince(n.date))
        // After a long silence, such as the Mac sleeping, trust the song's position over the clock.
        now!.heard += passed > 30 ? min(passed, max(0, position - n.position) + 30) : passed
    }
}

public enum Period: String, CaseIterable, Sendable, Codable {
    case week = "This week", month = "This month", year = "This year", all = "All time"
    public func interval(now: Date = .now, calendar: Calendar = .current) -> DateInterval {
        switch self {
        case .week: calendar.dateInterval(of: .weekOfYear, for: now)!
        case .month: calendar.dateInterval(of: .month, for: now)!
        case .year: calendar.dateInterval(of: .year, for: now)!
        case .all: DateInterval(start: .distantPast, end: .distantFuture)
        }
    }
}

public struct ListeningStats: Sendable, Equatable {
    public struct Top<T: Sendable & Equatable>: Sendable, Equatable { public var item: T, plays: Int, seconds: Double }
    public struct Bar: Sendable, Equatable, Identifiable { public var start: Date, seconds: Double; public var id: Date { start } }
    public var seconds = 0.0, plays = 0, artistCount = 0, songCount = 0
    public var songs: [Top<Track>] = [], artists: [Top<Artist>] = [], albums: [Top<Collection>] = []
    /// Days, or months for a year and longer.
    public var bars: [Bar] = []
    public var barsAreMonths = false
    /// Seconds in each hour of the day.
    public var hours = [Double](repeating: 0, count: 24)
    public var minutes: Int { Int(seconds / 60) }

    public init(_ all: [Play], _ period: Period, now: Date = .now, calendar: Calendar = .current) {
        let span = period.interval(now: now, calendar: calendar), plays = all.filter { $0.date >= span.start && $0.date < span.end }
        self.plays = plays.count; seconds = plays.reduce(0) { $0 + $1.seconds }

        // Guests make an artist's line longer, so the shortest one is the artist alone.
        var names: [String: String] = [:]
        func artistKey(_ t: Track) -> String { t.artistID ?? t.artist }
        for p in plays { let k = artistKey(p.track); if let n = names[k], n.count <= p.track.artist.count { continue }; names[k] = p.track.artist }
        // The player often leaves out a song's recording ID, so one play that has it speaks for the others.
        var codes: [String: String] = [:]
        for p in plays { if let c = p.track.isrc { codes[p.track.id] = c } }
        songs = Self.top(plays, by: { codes[$0.id] ?? $0.id }) { $0 }
        artists = Self.top(plays, by: artistKey) { Artist(id: artistKey($0), name: names[artistKey($0)] ?? $0.artist, artwork: $0.artwork) }
        albums = Self.top(plays.filter { $0.track.albumID != nil && !$0.track.album.isEmpty }, by: { $0.albumID! }) { t in
            Collection(id: t.albumID!, kind: .album, title: t.album, subtitle: names[artistKey(t)] ?? t.artist, artwork: t.artwork)
        }
        artistCount = artists.count; songCount = songs.count

        barsAreMonths = period == .year || period == .all
        let unit: Calendar.Component = barsAreMonths ? .month : .day
        var sums: [Date: Double] = [:]
        for p in plays { sums[calendar.dateInterval(of: unit, for: p.date)!.start, default: 0] += p.seconds; hours[calendar.component(.hour, from: p.date)] += p.seconds }
        if var day = period == .all ? sums.keys.min() : span.start {
            let end = period == .all ? now : span.end.addingTimeInterval(-1)
            while day <= end { bars.append(Bar(start: day, seconds: sums[day] ?? 0)); day = calendar.date(byAdding: unit, value: 1, to: day)! }
        }
    }
    private static func top<T>(_ plays: [Play], by key: (Track) -> String, _ make: (Track) -> T) -> [Top<T>] {
        var found: [String: (track: Track, plays: Int, seconds: Double)] = [:]
        for p in plays { let k = key(p.track); let old = found[k]; found[k] = (p.track, (old?.plays ?? 0) + 1, (old?.seconds ?? 0) + p.seconds) }
        return found.sorted { ($0.value.plays, $0.value.seconds, $1.key) > ($1.value.plays, $1.value.seconds, $0.key) }.map { Top(item: make($0.value.track), plays: $0.value.plays, seconds: $0.value.seconds) }
    }
}
