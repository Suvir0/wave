import Foundation

public extension Track {
    /// True for a song that is a file on this Mac rather than one of Tidal's.
    var isFile: Bool { id.hasPrefix("file:") }
    /// True for a song on the person's own server.
    var isOnServer: Bool { id.hasPrefix("server:") }
    var isTidals: Bool { !isFile && !isOnServer }
}
public extension Collection {
    enum Home: Sendable { case tidal, file, server, mine }
    /// Where it's kept: on Tidal, in the music folders, on the server, or in Wave itself.
    var home: Home { id.hasPrefix("file-") ? .file : id.hasPrefix("server-") ? .server : id.hasPrefix("mine:") ? .mine : .tidal }
}
public extension Artist { var isTidals: Bool { !id.hasPrefix("file-") && !id.hasPrefix("server-") } }

/// Everything found in the music folders or on the server, sorted into albums, artists and playlists.
public struct FileLibrary: Sendable {
    public struct List: Codable, Hashable, Sendable { public var path: String, name: String, songs: [String]; public init(path: String, name: String, songs: [String]) { self.path = path; self.name = name; self.songs = songs } }
    public private(set) var tracks: [Track] = [], albums: [Collection] = [], artists: [Artist] = [], playlists: [Collection] = []
    /// What the tracks were made from, and which one each came from. Libraries can be huge, so everything else only points into these lists.
    private var files: [MusicFile] = [], origin: [Int32] = [], at: [String: Int32] = [:]
    private var inside: [String: [Int32]] = [:], byArtist: [String: [Int32]] = [:], byCode: [String: [Int32]] = [:], byTitle: [String: [Int32]] = [:]
    /// "file" or "server", which starts the ID of everything in it.
    private var place = "file"
    public var isEmpty: Bool { tracks.isEmpty }
    public var size: Int { origin.reduce(0) { $0 + files[Int($1)].size } }
    public init() {}

    /// What's on the server. Nothing can play while it's out of reach.
    public init(_ m: ServerMusic, isAway: Bool) {
        self.init(m.songs, lists: m.lists.map { List(path: $0.id, name: $0.name, songs: $0.songs) }, place: "server") { isAway || !$0.isPlayable }
    }
    /// `away` tells whether a file is on a drive that isn't connected.
    public init(_ all: [MusicFile], lists: [List] = [], place: String = "file", away: (MusicFile) -> Bool = { _ in false }) {
        self.place = place; files = all
        // An album is its name and artist. Without an album artist, songs in one folder belong together.
        var groups: [String: [Int]] = [:]
        for (n, f) in all.enumerated() where !f.album.isEmpty {
            if let r = f.remote { groups["\n" + (r.album ?? f.album), default: []].append(n); continue } // The server has sorted them already.
            let owner = f.albumArtist.map { $0.lowercased() } ?? (f.isCompilation ? "various artists" : "in " + f.url.deletingLastPathComponent().path)
            groups["\(f.album.lowercased())\n\(owner)", default: []].append(n)
        }
        // Tags are often uneven: a song that lacks the album artist still joins its folder's album.
        for (key, songs) in groups where key.contains("\nin ") {
            let folder = all[songs[0]].url.deletingLastPathComponent().path, album = all[songs[0]].album.lowercased()
            if let other = groups.first(where: { k, v in k != key && k.hasPrefix(album + "\n") && !k.contains("\nin ") && v.contains { all[$0].url.deletingLastPathComponent().path == folder } })?.key { groups[other]! += songs; groups[key] = nil }
        }
        // The same dates and names come up again and again.
        var dates: [Date: String] = [:], people: [String: (id: String, line: String)] = [:]
        func stamp(_ d: Date) -> String { if let s = dates[d] { return s }; let s = d.formatted(.iso8601); dates[d] = s; return s }
        func person(_ line: String) -> (id: String, line: String) {
            if let p = people[line] { return p }
            let p = (artistID(line), line.utf8.contains { $0 == 0x3B || $0 == 0 } ? line.replacing(/\s*[;\0]\s*/, with: ", ") : line); people[line] = p; return p
        }
        var album = [(id: String, cover: Artwork)?](repeating: nil, count: all.count), order: [(id: String, songs: [Int])] = []
        for (_, var songs) in groups {
            songs.sort { (all[$0].disc ?? 1, all[$0].number ?? 999, all[$0].path) < (all[$1].disc ?? 1, all[$1].number ?? 999, all[$1].path) }
            let first = all[songs[0]], named = songs.lazy.compactMap { all[$0].albumArtist }.first, names = named == nil ? Set(songs.map { Self.lead(all[$0].artist) }) : []
            let owner = named ?? (names.count == 1 ? names.first! : "Various Artists")
            let id = first.remote?.album.map { "server-album:" + $0 } ?? "\(place)-album:" + MusicFile.mark("\(first.album.lowercased())\n\(owner.lowercased())\n\(owner == "Various Artists" ? first.url.deletingLastPathComponent().path : "")")
            var c = Collection(id: id, kind: .album, title: first.album, subtitle: owner, artwork: songs.lazy.map { all[$0].artwork }.first { $0 != .none } ?? .none, year: songs.lazy.compactMap { all[$0].year }.first)
            c.added = songs.map { all[$0].added }.max().map(stamp)
            albums.append(c); order.append((id, songs)); for n in songs { album[n] = (id, c.artwork) }
        }
        var made: [(track: Track, from: Int32)] = [], seen = Set<String>(); made.reserveCapacity(all.count)
        for (n, f) in all.enumerated() {
            let id = f.id; guard seen.insert(id).inserted else { continue }
            let who = person(f.artist), home = album[n]
            // The server has a cover for every song, nearly always its album's. Sharing that one saves a download per song.
            let art = f.remote != nil && home != nil && home!.cover != .none ? home!.cover : f.cover == nil ? home?.cover ?? .none : f.artwork
            var t = Track(id: id, title: f.title, artist: who.line, artistID: who.id, album: f.album, albumID: home?.id, duration: f.duration, artwork: art, isExplicit: f.isExplicit ?? false)
            t.isrc = f.isrc; t.added = stamp(f.added); t.quality = f.quality; t.isUnavailable = away(f)
            made.append((t, Int32(n)))
        }
        made.sort { ($1.track.added ?? "", $0.track.title) < ($0.track.added ?? "", $1.track.title) }
        tracks = made.map(\.track); origin = made.map(\.from)
        albums.sort { ($1.added ?? "", $0.title) < ($0.added ?? "", $1.title) }
        for (n, t) in tracks.enumerated() {
            let n = Int32(n)
            at[t.id] = n; byArtist[t.artistID ?? "", default: []].append(n)
            if let c = t.isrc { byCode[c, default: []].append(n) }
            byTitle[SameSong.title(t.title), default: []].append(n)
        }
        for (id, songs) in order { inside[id] = songs.compactMap { at[all[$0].id] } }
        for (id, songs) in byArtist where !id.isEmpty {
            let first = tracks[Int(songs[0])]
            var a = Artist(id: id, name: Self.lead(all[Int(origin[Int(songs[0])])].artist), artwork: songs.lazy.map { [tracks] in tracks[Int($0)].artwork }.first { $0 != .none } ?? .none); a.added = first.added
            artists.append(a)
        }
        artists.sort { ($1.added ?? "", $0.name) < ($0.added ?? "", $1.name) }
        for l in lists {
            let songs = l.songs.compactMap { at[place == "server" ? "server:" + $0 : MusicFile.id(path: $0)] }
            guard !songs.isEmpty else { continue }
            let id = "\(place)-list:" + MusicFile.mark(l.path)
            playlists.append(Collection(id: id, kind: .playlist, title: l.name, subtitle: songs.count == 1 ? "1 song" : "\(songs.count) songs", artwork: songs.lazy.map { [tracks] in tracks[Int($0)].artwork }.first { $0 != .none } ?? .none))
            inside[id] = songs
        }
        playlists.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    /// The artist a song is filed under, without guests.
    static func lead(_ line: String) -> String {
        let first = String(line.split { ";\0".contains($0) }.first ?? "")
        // Looking for "feat." is slow, and most names don't have an f followed by a t.
        guard first.utf8.contains(where: { $0 | 0x20 == 0x66 }), first.utf8.contains(where: { $0 | 0x20 == 0x74 }) else { return first.trimmingCharacters(in: .whitespaces) }
        return first.replacing(/\s+[\(\[]?(?:feat\.?|ft\.?|featuring)\s.*$/.ignoresCase(), with: "").trimmingCharacters(in: .whitespaces)
    }
    private func artistID(_ name: String) -> String { "\(place)-artist:" + MusicFile.mark(Self.lead(name).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)) }
    private func tracks(_ n: [Int32]?) -> [Track] { (n ?? []).map { tracks[Int($0)] } }

    public func file(_ t: Track) -> MusicFile? { at[t.id].map { files[Int(origin[Int($0)])] } }
    public func track(_ id: String) -> Track? { at[id].map { tracks[Int($0)] } }
    public func tracks(in c: Collection) -> [Track] {
        let songs = tracks(inside[c.id])
        return c.kind == .playlist ? songs.enumerated().map { n, t in var t = t; t.entryID = "\(n)"; return t } : songs
    }
    /// An artist's songs and albums. Artists from elsewhere are found by name.
    public func tracks(by a: Artist) -> [Track] { tracks(byArtist[a.id.hasPrefix(place + "-") ? a.id : artistID(a.name)]) }
    public func albums(by a: Artist) -> [Collection] { let ids = Set(tracks(by: a).compactMap(\.albumID)); return albums.filter { ids.contains($0.id) } }

    /// The best file with the same recording as this song.
    public func match(_ t: Track, strictly: Bool) -> Track? {
        guard !isEmpty else { return nil }
        let coded = t.isrc.map { tracks(byCode[$0.uppercased()]) } ?? []
        let found = coded.isEmpty && !strictly ? tracks(byTitle[SameSong.title(t.title)]).filter { f in SameSong.matches(f, t, strictly: false) && (file(f)?.isExplicit).map { $0 == t.isExplicit } ?? true } : coded
        return found.filter { $0.id != t.id && !$0.isUnavailable }.max { ($0.quality?.tier ?? .low, $0.quality?.kbps ?? 0) < ($1.quality?.tier ?? .low, $1.quality?.kbps ?? 0) }
    }
    /// What isn't in the other library as well.
    public func leavingOut(_ other: FileLibrary, strictly: Bool) -> SearchResults {
        var l = SearchResults(); let same = Set(other.tracks.compactMap { match($0, strictly: strictly)?.id })
        l.tracks = tracks.filter { !same.contains($0.id) }; l.albums = albums.leavingOut(other.albums); l.artists = artists.leavingOut(other.artists); l.playlists = playlists
        return l
    }
    public func search(_ q: String) -> SearchResults {
        let words = q.split(separator: " ")
        func hit(_ s: String) -> Bool { words.allSatisfy { s.localizedStandardContains($0) } }
        return SearchResults(tracks: tracks.filter { hit("\($0.title) \($0.artist) \($0.album)") }, albums: albums.filter { hit("\($0.title) \($0.subtitle)") }, artists: artists.filter { hit($0.name) }, playlists: playlists.filter { hit($0.title) })
    }
}
public extension Array where Element == Collection {
    /// Without albums that have the same name and artist as one of the others.
    func leavingOut(_ others: [Collection]) -> [Collection] {
        guard !others.isEmpty else { return self }
        let have = Dictionary(grouping: others) { SameSong.title($0.title) }
        return filter { a in !(have[SameSong.title(a.title)] ?? []).contains { !SameSong.artists($0.subtitle).isDisjoint(with: SameSong.artists(a.subtitle)) } }
    }
}
public extension Array where Element == Artist {
    func leavingOut(_ others: [Artist]) -> [Artist] {
        func plain(_ a: Artist) -> String { a.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let have = Set(others.map(plain)); return filter { !have.contains(plain($0)) }
    }
}
