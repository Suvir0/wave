import Foundation

/// Playlists and likes kept on this Mac. Unlike Tidal's playlists, these can mix files with Tidal's songs.
public struct OwnLists: Codable, Equatable, Sendable {
    public struct Playlist: Codable, Hashable, Sendable, Identifiable {
        public var id: String, name: String, tracks: [Track], date: Date
        public init(name: String, tracks: [Track] = []) { id = "mine:" + UUID().uuidString; self.name = name; date = .now; self.tracks = []; add(tracks) }
        public mutating func add(_ new: [Track]) { tracks += new.map { var t = $0; t.entryID = UUID().uuidString; return t } }
        public var collection: Collection {
            var c = Collection(id: id, kind: .playlist, title: name, subtitle: tracks.count == 1 ? "1 song" : "\(tracks.count) songs", artwork: tracks.lazy.map(\.artwork).first { $0 != .none } ?? .none)
            c.isEditable = true; c.added = date.formatted(.iso8601); return c
        }
    }
    public var playlists: [Playlist] = []
    /// Liked files. Tidal's songs are liked on Tidal.
    public var likes: [Track] = []
    public init() {}
    public subscript(id: String) -> Playlist? {
        get { playlists.first { $0.id == id } }
        set { if let i = playlists.firstIndex(where: { $0.id == id }) { if let newValue { playlists[i] = newValue } else { playlists.remove(at: i) } } }
    }
}
