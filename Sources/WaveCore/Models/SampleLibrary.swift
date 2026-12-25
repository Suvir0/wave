import Foundation

/// Made-up music, so the interface can be used and tested without an account.
public enum SampleLibrary {
    private static let source: [(String, String, String, [String])] = [
        ("Low Tide Radio", "Halden Pier", "2026", ["Lamps on the Water", "The Harbor Hums", "Salt Glass", "Breakwater", "Last Ferry", "Low Tide Radio"]),
        ("Barcode", "Mono Ward", "2025", ["Checkout", "Barcode", "Self Service", "Night Shift", "Receipt"]),
        ("Paper Summit", "Orrin Vale", "2024", ["Base Camp", "Paper Summit", "Thin Air", "Fold Here", "Descent"]),
        ("Second Moon", "Tall Rooms", "2026", ["Orbit Song", "Second Moon", "Tidal Lock", "Far Side", "Eclipse Party"]),
        ("Glass Weather", "Ines Corrow", "2023", ["Forecast", "Glass Weather", "Pressure Drop", "Clear by Noon"]),
        ("Static Garden", "Fen & Lark", "2025", ["Seeds", "Static Garden", "Copper Vines", "Hum", "Perennial"]),
        ("Night Architecture", "Halden Pier", "2022", ["Stairwell", "Glass Block", "Atrium", "Load Bearing"]),
        ("Soft Machines", "Mono Ward", "2021", ["Idle", "Soft Machines", "Belt Drive", "Warranty Void"]),
    ]
    public static let albums: [Collection] = source.enumerated().map {
        Collection(id: "a\($0.offset)", kind: .album, title: $0.element.0, subtitle: $0.element.1, artwork: .pattern($0.offset), year: $0.element.2)
    }
    public static let tracks: [Track] = source.enumerated().flatMap { a, s in
        s.3.enumerated().map { n, title in
            Track(id: "t\(a)-\(n)", title: title, artist: s.1, artistID: s.1, album: s.0, albumID: "a\(a)",
                  duration: TimeInterval(150 + (a * 37 + n * 53) % 140), artwork: .pattern(a), isExplicit: (a + n) % 7 == 3)
        }
    }
    public static let artists: [Artist] = {
        var seen = Set<String>()
        return source.enumerated().compactMap { seen.insert($0.element.1).inserted ? Artist(id: $0.element.1, name: $0.element.1, artwork: .pattern($0.offset)) : nil }
    }()
    public static let mixes: [Collection] = [
        Collection(id: "m0", kind: .mix, title: "Daily Mix 1", subtitle: "Halden Pier, Tall Rooms and more", artwork: .pattern(3)),
        Collection(id: "m1", kind: .mix, title: "Daily Mix 2", subtitle: "Mono Ward, Orrin Vale and more", artwork: .pattern(1)),
        Collection(id: "m2", kind: .mix, title: "Daily Discovery", subtitle: "Songs you haven't heard", artwork: .pattern(5)),
        Collection(id: "m3", kind: .mix, title: "New Arrivals", subtitle: "Fresh from artists you like", artwork: .pattern(2)),
    ]
    public static let playlists: [Collection] = ["Late Drive", "Slow Mornings", "Loud, Please", "Deep Focus"].enumerated().map {
        Collection(id: "p\($0.offset)", kind: .playlist, title: $0.element, subtitle: "Playlist", artwork: .pattern(($0.offset * 3 + 4) % 8))
    }
    public static func tracks(in c: Collection) -> [Track] {
        if c.kind == .album { return tracks.filter { $0.albumID == c.id } }
        let step = 2 + (Int(c.id.dropFirst()) ?? 0)
        let all = tracks.enumerated().filter { $0.offset % step == 0 }.map(\.element)
        return step == 2 ? all + [all[1], all[4]] : all // One playlist has repeats to find.
    }
    /// A made-up year of listening, the same on every launch.
    public static let plays: [Play] = {
        var n: UInt64 = 7
        func roll(_ m: Int) -> Int { n = n &* 6364136223846793005 &+ 1442695040888963407; return Int((n >> 33) % UInt64(m)) }
        return (0..<2400).map { _ in
            let hour = [8, 9, 12, 13, 17, 18, 19, 20, 21, 21, 22, 23][roll(12)], day = Calendar.current.startOfDay(for: .now).addingTimeInterval(-86_400 * Double(roll(350)))
            let t = tracks[min(roll(tracks.count), roll(tracks.count))]
            return Play(date: min(.now, day + Double(hour * 3600 + roll(3600))), seconds: t.duration, track: t)
        }.sorted { $0.date < $1.date }
    }()
    /// With made-up timing for each word, evenly spread through its line.
    public static let lyrics: Lyrics = {
        var l = lineLyrics
        for i in l.lines.indices where !l.lines[i].text.isEmpty {
            let from = l.lines[i].time ?? 0, to = i + 1 < l.lines.count ? l.lines[i + 1].time ?? from + 3 : from + 3, all = l.lines[i].text.split(separator: " "), each = (to - from) * 0.85 / Double(all.count)
            l.lines[i].words = all.enumerated().map { n, w in LyricWord(text: w + (n + 1 < all.count ? " " : ""), start: from + Double(n) * each, end: from + Double(n + 1) * each) }
        }
        return l
    }()
    private static let lineLyrics = Lyrics(lrc: """
    [00:00.50]We left the lamps on
    [00:04.00]all along the water
    [00:08.00]Turn it up until
    [00:11.50]the harbor hums
    [00:16.00]
    [00:19.00]I can hear you now
    [00:23.00]under every engine
    [00:27.00]Count the tide back in
    [00:31.00]until the morning comes
    [00:36.00]And if the signal fades
    [00:40.00]I'll follow it by hand
    [00:44.00]One light, then the next
    [00:48.00]all the way to land
    """)
}
