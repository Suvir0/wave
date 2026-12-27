import Foundation

/// Something in the library, with when it was saved. Dates compare as text; nil means just now.
public protocol Savable: Identifiable, Sendable { var added: String? { get } }
public extension Array where Element: Savable {
    /// Adds what isn't here yet and puts the newest first.
    func merging(_ more: [Element]) -> [Element] {
        var ids = Set(map(\.id))
        let all = self + more.filter { ids.insert($0.id).inserted }
        return all.enumerated().sorted { a, b in
            let (x, y) = (a.element.added ?? "~", b.element.added ?? "~")
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }
}

public struct Track: Savable, Hashable, Codable {
    public var added: String?
    public var id: String
    public var title: String
    public var artist: String
    public var artistID: String?
    public var album: String
    public var albumID: String?
    public var duration: TimeInterval
    public var artwork: Artwork
    public var isExplicit: Bool
    /// This song's place in a playlist, needed to move or remove it.
    public var entryID: String?
    /// The release saved in the library, when Tidal plays a newer one in its place.
    public var savedID: String?
    /// The recording's international ID, the same across releases.
    public var isrc: String?
    /// How good it sounds. For Tidal's songs, the best version Tidal says it has.
    public var quality: AudioQuality?
    /// True when Tidal can't stream this release.
    public var isUnavailable: Bool { get { unavailable ?? false } set { unavailable = newValue ? true : nil } }
    private var unavailable: Bool? // Optional so that songs saved by older versions still load.
    /// What library and playlist edits must refer to.
    public var libraryID: String { savedID ?? id }

    public init(id: String, title: String, artist: String, artistID: String? = nil, album: String = "",
                albumID: String? = nil, duration: TimeInterval, artwork: Artwork = .none, isExplicit: Bool = false, entryID: String? = nil) {
        self.id = id; self.title = title; self.artist = artist; self.artistID = artistID
        self.album = album; self.albumID = albumID; self.duration = duration
        self.artwork = artwork; self.isExplicit = isExplicit; self.entryID = entryID
    }
}

public enum Artwork: Hashable, Sendable, Codable {
    case none
    case remote(URL)
    /// A drawn placeholder used by the sample library.
    case pattern(Int)
}

/// An album, playlist or mix: anything with a cover and a list of songs.
public struct Collection: Savable, Hashable, Codable {
    public var added: String?
    public enum Kind: String, Sendable, Codable { case album, playlist, mix }
    public var id: String
    public var kind: Kind
    public var title: String
    public var subtitle: String
    public var artwork: Artwork
    public var year: String?
    /// True for the person's own playlists.
    public var isEditable = false
    /// True for singles and EPs.
    public var isShort = false

    public init(id: String, kind: Kind, title: String, subtitle: String, artwork: Artwork = .none, year: String? = nil) {
        self.id = id; self.kind = kind; self.title = title
        self.subtitle = subtitle; self.artwork = artwork; self.year = year
    }
}

public struct Artist: Savable, Hashable, Codable {
    public var added: String?
    public var id: String
    public var name: String
    public var artwork: Artwork
    public init(id: String, name: String, artwork: Artwork = .none) {
        self.id = id; self.name = name; self.artwork = artwork
    }
}

public enum RepeatMode: Int, Sendable, Codable {
    case off = 0, all = 1, one = 2
    public var next: RepeatMode { RepeatMode(rawValue: (rawValue + 1) % 3)! }
}

/// What the player is really streaming, as reported by the engine.
public struct StreamFormat: Hashable, Sendable, Codable {
    public var tier: String?
    public var codec: String?
    public var bitDepth: Int?
    public var sampleRate: Int?
    public var kbps: Int?
    /// True when it's a file on this Mac.
    public var isFile: Bool
    /// True when it comes from the person's own server.
    public var isOnServer: Bool
    public init(tier: String? = nil, codec: String? = nil, bitDepth: Int? = nil, sampleRate: Int? = nil, kbps: Int? = nil, isFile: Bool = false, isOnServer: Bool = false) {
        self.tier = tier; self.codec = codec; self.bitDepth = bitDepth; self.sampleRate = sampleRate; self.kbps = kbps; self.isFile = isFile; self.isOnServer = isOnServer
    }
    public var name: String {
        switch tier {
        case "HI_RES_LOSSLESS", "HI_RES": "Max"
        case "LOSSLESS": "High"
        case "HIGH", "LOW": "Low"
        default: ""
        }
    }
    /// For example "24-bit 44.1 kHz".
    public var detail: String {
        var parts: [String] = []
        if let bitDepth, bitDepth > 0 { parts.append("\(bitDepth)-bit") }
        if let sampleRate, sampleRate > 0 {
            let k = Double(sampleRate) / 1000
            parts.append((k == k.rounded() ? String(Int(k)) : String(format: "%.1f", k)) + " kHz")
        }
        if parts.isEmpty, isFile || isOnServer { return [codec, kbps.map { "\($0) kbps" }].compactMap(\.self).joined(separator: " ") }
        return parts.isEmpty ? name : parts.joined(separator: " ")
    }
}

public struct QueueItem: Identifiable, Hashable, Sendable {
    public var id: String
    public var track: Track
    public init(id: String, track: Track) { self.id = id; self.track = track }
}
