import Foundation

/// What Wave keeps on this Mac and never sends to Tidal: pins, folders and saved queues.
public struct LocalLibrary: Codable, Equatable, Sendable {
    public enum Pin: Codable, Hashable, Sendable, Identifiable {
        case collection(Collection), artist(Artist)
        public var id: String { switch self { case .collection(let c): "\(c.kind.rawValue)/\(c.id)"; case .artist(let a): "artist/\(a.id)" } }
        public var title: String { switch self { case .collection(let c): c.title; case .artist(let a): a.name } }
        public var artwork: Artwork { switch self { case .collection(let c): c.artwork; case .artist(let a): a.artwork } }
    }
    public struct Folder: Codable, Hashable, Sendable, Identifiable {
        public var id = UUID(), name: String, playlists: [String] = [], isOpen = true
        public init(name: String, playlists: [String] = []) { self.name = name; self.playlists = playlists }
    }
    public struct SavedQueue: Codable, Hashable, Sendable, Identifiable {
        public var id = UUID(), name: String, date: Date, tracks: [Track], index: Int, position: TimeInterval
        public init(name: String, date: Date = .now, tracks: [Track], index: Int, position: TimeInterval) { self.name = name; self.date = date; self.tracks = tracks; self.index = index; self.position = position }
    }
    public var pins: [Pin] = [], folders: [Folder] = [], queues: [SavedQueue] = []
    public init() {}

    public func isPinned(_ p: Pin) -> Bool { pins.contains { $0.id == p.id } }
    public mutating func togglePin(_ p: Pin) { if isPinned(p) { pins.removeAll { $0.id == p.id } } else { pins.append(p) } }
    /// Puts a playlist in one folder and takes it out of any other. Nil takes it out of all of them.
    public mutating func move(playlist id: String, to folder: UUID?) {
        for i in folders.indices { folders[i].playlists.removeAll { $0 == id }; if folders[i].id == folder { folders[i].playlists.append(id); folders[i].isOpen = true } }
    }
    public func folder(of playlist: String) -> Folder? { folders.first { $0.playlists.contains(playlist) } }
    public func loose(_ playlists: [Collection]) -> [Collection] { let filed = Set(folders.flatMap(\.playlists)); return playlists.filter { !filed.contains($0.id) } }
}
