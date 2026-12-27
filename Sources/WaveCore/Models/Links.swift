import Foundation

/// Addresses for sharing. They hold nothing but the public Tidal ID. Files and playlists on this Mac have none.
public enum ShareLinks {
    public static func tidal(_ kind: String, _ id: String) -> URL { URL(string: "https://tidal.com/\(kind)")!.appending(path: id) }
    public static func tidal(_ t: Track) -> URL? { !t.isTidals ? nil : tidal("track", t.id) }
    public static func tidal(_ c: Collection) -> URL? { c.home != .tidal ? nil : tidal(c.kind.rawValue, c.id) }
    public static func tidal(_ a: Artist) -> URL? { !a.isTidals ? nil : tidal("artist", a.id) }
    /// A page by Songlink with the song on every service, for friends without Tidal.
    public static func anywhere(_ t: Track) -> URL? { !t.isTidals ? nil : URL(string: "https://song.link/t")!.appending(path: t.id) }
    public static func anywhere(_ c: Collection) -> URL? { c.kind == .album && c.home == .tidal ? URL(string: "https://album.link/t")!.appending(path: c.id) : nil }
}
