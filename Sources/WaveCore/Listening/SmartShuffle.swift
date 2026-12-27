import Foundation

/// Random, but the same artist doesn't come up twice in a row when that can be avoided, and songs heard lately wait until the end.
public enum SmartShuffle {
    public static func order(_ tracks: [Track], heard: Set<String> = []) -> [Track] {
        var g = SystemRandomNumberGenerator(); return order(tracks, heard: heard, using: &g)
    }
    public static func order(_ tracks: [Track], heard: Set<String> = [], using g: inout some RandomNumberGenerator) -> [Track] {
        apart(spread(tracks.filter { !heard.contains($0.id) }, &g) + spread(tracks.filter { heard.contains($0.id) }, &g))
    }
    private static func artist(_ t: Track) -> String { t.artistID ?? t.artist }
    /// Places each artist's songs at even distances through the list, with some chance in it.
    private static func spread(_ tracks: [Track], _ g: inout some RandomNumberGenerator) -> [Track] {
        var placed: [(at: Double, track: Track)] = []
        for (_, songs) in Dictionary(grouping: tracks, by: artist).sorted(by: { $0.key < $1.key }) {
            let gap = 1 / Double(songs.count), first = Double.random(in: 0..<gap, using: &g)
            for (n, t) in songs.shuffled(using: &g).enumerated() { placed.append((first + gap * (Double(n) + Double.random(in: -0.2...0.2, using: &g)), t)) }
        }
        return placed.sorted { $0.at < $1.at }.map(\.track)
    }
    private static func apart(_ tracks: [Track]) -> [Track] {
        var t = tracks
        for i in t.indices.dropFirst() where artist(t[i]) == artist(t[i - 1]) {
            if let j = t[i...].firstIndex(where: { artist($0) != artist(t[i - 1]) }) { t.insert(t.remove(at: j), at: i) }
        }
        return t
    }
}

/// Songs that are in a list more than once.
public enum Duplicates {
    public struct Group: Identifiable, Sendable, Equatable {
        public var tracks: [Track]
        /// The very same recording. Otherwise it's the same song from another release.
        public var isExact: Bool
        public var id: String { tracks[0].entryID ?? tracks[0].id }
    }
    public static func find(_ tracks: [Track]) -> [Group] {
        var parent = Array(tracks.indices), seen: [String: Int] = [:]
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { i = parent[i] }; return i }
        for (i, t) in tracks.enumerated() {
            let title = plain(t.title)
            var keys = ["id " + t.id, "song \(t.artistID ?? t.artist.lowercased()) \(title.isEmpty ? t.title : title)"] // Some titles are only symbols.
            if let isrc = t.isrc { keys.append("isrc " + isrc.uppercased()) }
            for k in keys { if let first = seen[k] { parent[max(root(i), root(first))] = min(root(i), root(first)) } else { seen[k] = i } }
        }
        return Dictionary(grouping: tracks.indices, by: root).filter { $0.value.count > 1 }.sorted { $0.key < $1.key }.map { _, all in
            let t = all.map { tracks[$0] }
            return Group(tracks: t, isExact: Set(t.map(\.id)).count == 1 || (t.allSatisfy { $0.isrc != nil } && Set(t.map(\.isrc)).count == 1))
        }
    }
    /// The title without what changes between releases. Live, remix and acoustic versions stay different.
    static func plain(_ title: String) -> String {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        // Most titles have nothing to take off, and looking for it is slow.
        guard folded.utf8.contains(where: { "([-".utf8.contains($0) }) else { return folded.filter { $0.isLetter || $0.isNumber } }
        return folded
            .replacing(/\s*[\(\[][^\)\]]*(remaster|feat\.|ft\.|with |explicit|album version|single version)[^\)\]]*[\)\]]/, with: "")
            .replacing(/\s+-\s+[^-]*(remaster|album version|single version)[^-]*$/, with: "")
            .filter { $0.isLetter || $0.isNumber }
    }
}
