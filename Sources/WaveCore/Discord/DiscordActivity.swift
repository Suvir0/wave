import Foundation

/// What friends see on a Discord profile.
public struct DiscordActivity: Encodable, Equatable, Sendable {
    struct Times: Encodable, Equatable, Sendable { var start: Int, end: Int }
    struct Assets: Encodable, Equatable, Sendable { var large_image: String, large_text: String?, large_url: String? }
    struct Button: Encodable, Equatable, Sendable { var label: String, url: String }
    var type = 2 // Listening
    var status_display_type: Int
    var details: String
    var details_url: String?
    var state: String?
    var timestamps: Times?
    var assets: Assets?
    var buttons: [Button]?

    /// `start` is when the song would have begun if it had played without a break.
    public init(_ t: Track, start: Date, duration: TimeInterval, prefs p: Preferences) {
        status_display_type = switch p.discordStatus { case .app: 0; case .artist: t.artist.isEmpty ? 2 : 1; case .song: 2 }
        details = Self.fit(t.title); state = t.artist.isEmpty ? nil : Self.fit(t.artist)
        let link = p.discordLink ? ShareLinks.tidal(t)?.absoluteString : nil
        details_url = link; buttons = link.map { [Button(label: "Open in Tidal", url: $0)] }
        if p.discordTime, duration > 0 { let ms = Int(start.timeIntervalSince1970 * 1000); timestamps = Times(start: ms, end: ms + Int(duration * 1000)) }
        if p.discordCover, case .remote(let url) = t.artwork, url.scheme == "https", url.absoluteString.count <= 256 {
            assets = Assets(large_image: url.absoluteString, large_text: p.discordAlbum && !t.album.isEmpty ? Self.fit(t.album) : nil, large_url: link)
        }
    }
    /// Discord refuses text shorter than 2 characters or longer than 128.
    static func fit(_ s: String) -> String { s.count < 2 ? s + "\u{200B}\u{200B}" : s.count > 128 ? s.prefix(127) + "…" : s }
}

/// Messages on Discord's local socket: a kind, a length and some JSON.
enum DiscordFrame {
    enum Kind: UInt32 { case handshake, frame, close, ping, pong }
    static func encode(_ kind: Kind, _ json: Data) -> Data {
        var d = Data(); for n in [kind.rawValue, UInt32(json.count)] { withUnsafeBytes(of: n.littleEndian) { d.append(contentsOf: $0) } }
        return d + json
    }
    static func header(_ d: Data) -> (kind: Kind, length: Int)? {
        let b = [UInt8](d); guard b.count == 8 else { return nil }
        func n(_ i: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(b[i + $1]) << (8 * $1) } }
        guard let k = Kind(rawValue: n(0)), n(4) <= 1 << 20 else { return nil }
        return (k, Int(n(4)))
    }
}
