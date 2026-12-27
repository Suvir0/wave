import Foundation

/// The parts of Tidal's JSON:API format that Wave reads.
struct JSONAPIDocument: Decodable, Sendable {
    var data: OneOrMany<Resource>?
    var included: [Resource]?
    var links: Links?
    var nextCursor: String? { links?.meta?.nextCursor }

    struct Links: Decodable { struct Meta: Decodable { var nextCursor: String? }; var meta: Meta? }
    struct Ref: Hashable { var type: String, id: String }
    struct Resource: Decodable, Sendable {
        struct Meta: Decodable { var itemId: String?, addedAt: String? }
        var id: String, type: String
        var attributes: Attributes?
        var relationships: [String: Relationship]?
        var meta: Meta?
        var ref: Ref { Ref(type: type, id: id) }
    }
    struct Relationship: Decodable { var data: OneOrMany<Resource>? }
    struct Attributes: Decodable {
        struct File: Decodable { struct Meta: Decodable { var width: Int? }; var href: URL; var meta: Meta? }
        struct Suggestion: Decodable { var query: String }
        var title: String?, name: String?, version: String?, duration: String?, explicit: Bool?
        var releaseDate: String?, country: String?, playlistType: String?, albumType: String?, isrc: String?, availability: [String]?, mediaTags: [String]?, numberOfItems: Int?
        var files: [File]?, suggestions: [Suggestion]?
    }
    struct OneOrMany<T: Decodable & Sendable>: Decodable, Sendable {
        var all: [T]
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            all = c.decodeNil() ? [] : try (try? c.decode([T].self)) ?? [c.decode(T.self)]
        }
    }
}

/// Turns linked resources into Wave's models.
struct ResourceIndex: Sendable {
    typealias Resource = JSONAPIDocument.Resource
    var byRef: [JSONAPIDocument.Ref: Resource]
    /// Tidal leaves availability out for songs that can't stream, but may also leave it out when no country is known.
    let knowsAvailability: Bool
    init(_ d: JSONAPIDocument, localized: Bool = false) {
        byRef = Dictionary(((d.included ?? []) + (d.data?.all ?? []).filter { $0.attributes != nil }).map { ($0.ref, $0) }, uniquingKeysWith: { a, _ in a })
        knowsAvailability = localized || byRef.values.contains { $0.attributes?.availability != nil }
    }
    func full(_ r: Resource) -> Resource? { byRef[r.ref] ?? (r.attributes != nil ? r : nil) }
    func linked(_ r: Resource, _ name: String) -> [Resource] { (r.relationships?[name]?.data?.all ?? []).compactMap(full) }

    func artwork(_ r: Resource, _ name: String = "coverArt") -> Artwork {
        let files = (linked(r, name).first?.attributes?.files ?? []).sorted { ($0.meta?.width ?? 0) < ($1.meta?.width ?? 0) }
        return (files.first { ($0.meta?.width ?? 0) >= 480 } ?? files.last).map { .remote($0.href) } ?? .none
    }
    func names(_ r: Resource) -> String { linked(r, "artists").compactMap { $0.attributes?.name }.joined(separator: ", ") }
    func titled(_ a: JSONAPIDocument.Attributes) -> String {
        let t = a.title ?? a.name ?? ""
        return a.version.flatMap { $0.isEmpty ? nil : "\(t) (\($0))" } ?? t
    }
    func track(_ link: Resource) -> Track? {
        guard link.type == "tracks", let r = full(link), let a = r.attributes else { return nil }
        let album = linked(r, "albums").first
        var t = Track(id: r.id, title: titled(a), artist: names(r), artistID: linked(r, "artists").first?.id, album: album?.attributes?.title ?? "", albumID: album?.id,
                     duration: a.duration.flatMap(Self.seconds) ?? 0, artwork: album.map { artwork($0) } ?? .none, isExplicit: a.explicit ?? false, entryID: link.meta?.itemId)
        t.isrc = a.isrc; t.quality = a.mediaTags.flatMap(Self.quality); t.added = link.meta?.addedAt
        t.isUnavailable = knowsAvailability && a.availability?.contains("STREAM") != true
        return t
    }
    func collection(_ link: Resource) -> Collection? {
        guard let r = full(link), let a = r.attributes else { return nil }
        switch r.type {
        case "albums":
            var c = Collection(id: r.id, kind: .album, title: titled(a), subtitle: names(r), artwork: artwork(r), year: a.releaseDate.map { String($0.prefix(4)) })
            c.added = link.meta?.addedAt
            c.isShort = a.albumType == "SINGLE" || a.albumType == "EP"
            return c
        case "playlists":
            let mix = a.playlistType == "MIX"
            var c = Collection(id: r.id, kind: mix ? .mix : .playlist, title: titled(a), subtitle: a.numberOfItems.map { $0 == 1 ? "1 song" : "\($0) songs" } ?? (mix ? "Mix" : "Playlist"), artwork: artwork(r))
            c.added = link.meta?.addedAt
            return c
        default: return nil
        }
    }
    func artist(_ link: Resource) -> Artist? {
        guard link.type == "artists", let r = full(link), let name = r.attributes?.name else { return nil }
        var x = Artist(id: r.id, name: name, artwork: artwork(r, "profileArt")); x.added = link.meta?.addedAt
        return x
    }
    static func quality(_ tags: [String]) -> AudioQuality? {
        tags.contains("HIRES_LOSSLESS") ? AudioQuality(codec: "FLAC", isLossless: true, bitDepth: 24) : tags.contains("LOSSLESS") ? AudioQuality(codec: "FLAC", isLossless: true, bitDepth: 16) : nil
    }
    /// "PT1H2M58S" to seconds.
    static func seconds(_ iso: String) -> TimeInterval? {
        guard let m = iso.wholeMatch(of: /PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?/) else { return nil }
        return (m.1.flatMap { Double($0) } ?? 0) * 3600 + (m.2.flatMap { Double($0) } ?? 0) * 60 + (m.3.flatMap { Double($0) } ?? 0)
    }
}
