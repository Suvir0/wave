import Foundation

public enum TidalAPIError: LocalizedError, Equatable {
    case duplicate, busy, notFound, refused(Int, String?)
    public var errorDescription: String? {
        switch self {
        case .duplicate: "That song is already in the playlist."
        case .busy: "Tidal is limiting requests. Wait a moment, then try again."
        case .notFound: "Tidal doesn't have this any more."
        case .refused(let code, let why): why ?? "Tidal returned an error (\(code))."
        }
    }
}

public struct SearchResults: Sendable, Equatable {
    public var tracks: [Track] = [], albums: [Collection] = [], artists: [Artist] = [], playlists: [Collection] = []
    public var isEmpty: Bool { tracks.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty }
    public init(tracks: [Track] = [], albums: [Collection] = [], artists: [Artist] = [], playlists: [Collection] = []) {
        self.tracks = tracks; self.albums = albums; self.artists = artists; self.playlists = playlists
    }
}
public enum Saved: String, Sendable { case tracks = "userCollectionTracks", albums = "userCollectionAlbums", artists = "userCollectionArtists", playlists = "userCollectionPlaylists"
    var type: String { switch self { case .tracks: "tracks"; case .albums: "albums"; case .artists: "artists"; case .playlists: "playlists" } }
}

/// Tidal's official public API: browsing and library only. Playback goes through the Tidal app.
public actor TidalAPI {
    static let base = URL(string: "https://openapi.tidal.com/v2")!
    private static let trackParts = ["artists", "albums", "albums.coverArt"]
    private let auth: TidalAuth
    private let session: URLSession
    private var country: String?
    #if DEBUG
    /// Items Tidal listed without details.
    public var unresolved: [String] = []
    #endif

    public init(auth: TidalAuth, session: URLSession = URLSession(configuration: .ephemeral)) { self.auth = auth; self.session = session }

    // MARK: Library
    /// Calls `page` with each batch as it arrives, so a big library shows up right away.
    /// Batches run newest first, except for stragglers: sort by `added` to put those in place.
    public func savedTracks(page: @Sendable ([Track]) async -> Void) async throws {
        try await saved(.tracks, Self.trackParts, "title") { i, r in await page(await self.current(r.compactMap(i.track))) }
    }
    public func savedAlbums(page: @Sendable ([Collection]) async -> Void) async throws {
        try await saved(.albums, ["artists", "coverArt"], "title") { i, r in await page(r.compactMap(i.collection)) }
    }
    public func savedArtists(page: @Sendable ([Artist]) async -> Void) async throws {
        try await saved(.artists, ["profileArt"], "name") { i, r in await page(r.compactMap(i.artist)) }
    }
    public func savedPlaylists(page: @Sendable ([Collection]) async -> Void) async throws {
        try await saved(.playlists, ["coverArt"], "name") { i, r in await page(r.compactMap(i.collection)) }
    }
    /// Tidal's newest-first paging breaks up things saved at the same moment, repeating some and leaving out as many.
    /// A repeat therefore means something is missing, and a second pass by name finds it.
    private func saved(_ kind: Saved, _ parts: [String], _ name: String, each: (ResourceIndex, [JSONAPIDocument.Resource]) async -> Void) async throws {
        var seen = Set<String>(), repeats = false
        for query in [[:], ["sort": name]] where query.isEmpty || repeats {
            try await pages("\(kind.rawValue)/me/relationships/items", include: Self.items(parts), query: query) { i, r in
                let new = r.filter { seen.insert($0.id).inserted }
                if new.count < r.count { repeats = true }
                if !new.isEmpty { await each(i, new) }
            }
        }
    }
    public func ownPlaylists() async throws -> [Collection] {
        var all: [Collection] = []
        try await pages("playlists", include: ["coverArt"], query: ["filter[owners.id]": "me"]) { i, r in all += r.compactMap(i.collection) }
        return all.map { var c = $0; c.isEditable = c.kind == .playlist; return c }
    }
    public func mixes() async throws -> [Collection] {
        var all: [Collection] = [], failure: Error?
        for kind in ["userDailyMixes", "userDiscoveryMixes", "userNewReleaseMixes"] {
            // A new account may lack one of these, which shouldn't hide the others.
            do { try await pages("\(kind)/me/relationships/items", include: Self.items(["coverArt"])) { i, r in all += r.compactMap(i.collection).map { var c = $0; c.kind = .mix; return c } } }
            catch let e as TidalAPIError { failure = e }
        }
        if all.isEmpty, let failure, failure as? TidalAPIError != .notFound { throw failure }
        return all
    }
    public func setSaved(_ saved: Bool, _ id: String, in kind: Saved) async throws {
        _ = try await send(saved ? "POST" : "DELETE", "\(kind.rawValue)/me/relationships/items", body: ["data": [["id": id, "type": kind.type]]])
    }

    // MARK: Browsing
    public func tracks(in c: Collection, page: @Sendable ([Track]) async -> Void) async throws {
        try await pages("\(c.kind == .album ? "albums" : "playlists")/\(Self.escape(c.id))/relationships/items", include: Self.items(Self.trackParts), localized: true) { i, r in await page(await self.current(r.compactMap(i.track))) }
    }
    public func topTracks(of artist: String) async throws -> [Track] {
        try await firstPage("artists/\(Self.escape(artist))/relationships/tracks", include: ["tracks"] + Self.trackParts.map { "tracks.\($0)" }, query: ["collapseBy": "FINGERPRINT"]) { $0.compactMap($1.track) }
    }
    public func albums(of artist: String) async throws -> [Collection] {
        var all: [Collection] = []
        try await pages("artists/\(Self.escape(artist))/relationships/albums", include: ["albums", "albums.artists", "albums.coverArt"], localized: true, limit: 5) { i, r in all += r.compactMap(i.collection) }
        // Tidal lists every edition of a release. Show each title once.
        var seen = Set<String>()
        return all.filter { seen.insert($0.title.lowercased()).inserted }
    }
    public func artist(_ id: String) async throws -> Artist? {
        let d = try await get("artists/\(Self.escape(id))", ["include": "profileArt", "countryCode": try await countryCode()])
        return d.data?.all.first.flatMap(ResourceIndex(d).artist)
    }
    public func album(_ id: String) async throws -> Collection? {
        let d = try await get("albums/\(Self.escape(id))", ["include": "artists,coverArt", "countryCode": try await countryCode()])
        return d.data?.all.first.flatMap(ResourceIndex(d).collection)
    }
    /// The radio station Tidal makes from a song or an artist. It's a mix, so it opens like one.
    public func radio(track id: String) async throws -> Collection? { try await radio("tracks", id) }
    public func radio(artist id: String) async throws -> Collection? { try await radio("artists", id) }
    private func radio(_ type: String, _ id: String) async throws -> Collection? {
        try await firstPage("\(type)/\(Self.escape(id))/relationships/radio", include: ["radio", "radio.coverArt"]) { $0.compactMap($1.collection) }.first.map { var c = $0; c.kind = .mix; return c }
    }
    public func search(_ text: String) async throws -> SearchResults {
        // Tidal allows 10 includes per request and counts every parent, so playlists are fetched separately.
        async let main = search(text, ["tracks.artists", "tracks.albums.coverArt", "albums.artists", "albums.coverArt", "artists.profileArt"])
        async let lists = search(text, ["playlists.coverArt"])
        let d = try await main, p = try await lists
        var out = SearchResults()
        if let top = d.data?.all.first {
            let i = ResourceIndex(d, localized: true)
            out = SearchResults(tracks: i.linked(top, "tracks").compactMap(i.track), albums: i.linked(top, "albums").compactMap(i.collection), artists: i.linked(top, "artists").compactMap(i.artist))
        }
        if let top = p.data?.all.first { let i = ResourceIndex(p); out.playlists = i.linked(top, "playlists").compactMap(i.collection) }
        return out
    }
    private func search(_ text: String, _ include: [String]) async throws -> JSONAPIDocument {
        try await get("searchResults", ["filter[query]": String(text.prefix(256)), "include": include.joined(separator: ","), "countryCode": try await countryCode()])
    }
    public func suggestions(_ text: String) async throws -> [String] {
        let d = try await get("searchSuggestions", ["filter[query]": String(text.prefix(256)), "countryCode": try await countryCode()])
        return d.data?.all.first?.attributes?.suggestions?.map(\.query) ?? []
    }

    // MARK: Playlists
    public func createPlaylist(named name: String) async throws -> Collection? {
        let d = try await send("POST", "playlists", body: ["data": ["type": "playlists", "attributes": ["name": name, "accessType": "UNLISTED"]]])
        return d?.data?.all.first.flatMap(ResourceIndex(d!).collection).map { var c = $0; c.isEditable = true; return c }
    }
    public func renamePlaylist(_ id: String, to name: String) async throws {
        _ = try await send("PATCH", "playlists/\(Self.escape(id))", body: ["data": ["id": id, "type": "playlists", "attributes": ["name": name]]])
    }
    public func deletePlaylist(_ id: String) async throws { _ = try await send("DELETE", "playlists/\(Self.escape(id))") }
    /// Throws `.duplicate` if a song is already there, unless `allowDuplicates`. Goes 20 songs at a time, so earlier groups may have been added by then.
    public func add(_ tracks: [String], toPlaylist id: String, allowDuplicates: Bool = false) async throws {
        for start in stride(from: 0, to: tracks.count, by: 20) {
            let part = tracks[start..<min(start + 20, tracks.count)].map { ["id": $0, "type": "tracks"] }
            do { _ = try await send("POST", "playlists/\(Self.escape(id))/relationships/items", body: ["data": part, "meta": ["onDuplicates": allowDuplicates ? "ADD" : "FAIL"]]) }
            catch TidalAPIError.refused(409, _) { throw TidalAPIError.duplicate }
        }
    }
    public func remove(_ track: Track, fromPlaylist id: String) async throws {
        guard let entry = track.entryID else { throw TidalAPIError.notFound }
        _ = try await send("DELETE", "playlists/\(Self.escape(id))/relationships/items", body: ["data": [["id": track.libraryID, "type": "tracks", "meta": ["itemId": entry]]]])
    }
    /// Moves a song in front of `next`, or to the end when that's nil.
    public func move(_ track: Track, before next: Track?, inPlaylist id: String) async throws {
        guard let entry = track.entryID else { throw TidalAPIError.notFound }
        var body: [String: Any] = ["data": [["id": track.libraryID, "type": "tracks", "meta": ["itemId": entry]]]]
        if let before = next?.entryID { body["meta"] = ["positionBefore": before] }
        _ = try await send("PATCH", "playlists/\(Self.escape(id))/relationships/items", body: body)
    }

    /// Swaps songs that can't stream any more for a current release of the same recording.
    /// Songs with no current release stay in the list, marked unavailable.
    func current(_ tracks: [Track]) async -> [Track] {
        let gone = tracks.filter(\.isUnavailable), codes = Set(gone.compactMap(\.isrc))
        guard !gone.isEmpty else { return tracks }
        var found = codes.isEmpty ? [:] : await streamable(Array(codes)) // One release for each, which may be the dead one again.
        for code in codes where found[code] == nil && !Task.isCancelled { found[code] = await streamable([code])[code] } // Every release of one song.
        var out = tracks
        for (n, old) in tracks.enumerated() where old.isUnavailable && !Task.isCancelled {
            var new = old.isrc.flatMap { found[$0] }
            if new == nil { new = await lookalike(old) }
            guard var new else { continue }
            new.entryID = old.entryID; new.savedID = old.id; new.added = old.added
            out[n] = new
        }
        return out
    }
    private func streamable(_ codes: [String]) async -> [String: Track] {
        let q = ["filter[isrc]": codes.joined(separator: ","), "include": Self.trackParts.joined(separator: ",")]
        guard let country = try? await countryCode(), let d = try? await get("tracks", q.merging(["countryCode": country]) { $1 }) else { return [:] }
        let playable = (d.data?.all ?? []).compactMap(ResourceIndex(d, localized: true).track).filter { !$0.isUnavailable && $0.isrc != nil }
        return Dictionary(playable.map { ($0.isrc!, $0) }, uniquingKeysWith: { a, _ in a })
    }
    /// Labels sometimes reissue a song under a new recording ID. Everything a listener would notice has to match.
    private func lookalike(_ old: Track) async -> Track? {
        guard let artist = old.artistID, let d = try? await search("\(old.title) \(old.artist)", ["tracks.artists", "tracks.albums.coverArt"]), let top = d.data?.all.first else { return nil }
        func plain(_ title: String) -> String { title.replacingOccurrences(of: " (Album Version)", with: "", options: .caseInsensitive) }
        let i = ResourceIndex(d, localized: true)
        return i.linked(top, "tracks").compactMap(i.track).first {
            !$0.isUnavailable && $0.artistID == artist && $0.isExplicit == old.isExplicit && abs($0.duration - old.duration) <= 2 && plain($0.title).compare(plain(old.title), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    /// The song on Tidal with the same recording as a file, if there is one.
    public func match(_ t: Track, strictly: Bool) async throws -> Track? {
        if let code = t.isrc, let hit = await streamable([code]).values.first { return hit }
        if strictly { return nil }
        let d = try await search("\(t.title) \(t.artist.components(separatedBy: ", ")[0])", ["tracks.artists", "tracks.albums.coverArt"])
        guard let top = d.data?.all.first else { return nil }
        let i = ResourceIndex(d, localized: true)
        let same = i.linked(top, "tracks").compactMap(i.track).filter { !$0.isUnavailable && SameSong.matches($0, t, strictly: false) }
        return same.max { ($0.quality?.tier ?? .lossless) < ($1.quality?.tier ?? .lossless) }
    }

    // MARK: Requests
    private static func items(_ parts: [String]) -> [String] { ["items"] + parts.map { "items.\($0)" } }
    static func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .unreserved) ?? "" }

    private func countryCode() async throws -> String {
        if let country { return country }
        let found = try await get("users/me", [:]).data?.all.first?.attributes?.country ?? "US"
        country = found; return found
    }
    public func forgetAccount() { country = nil }

    private func pages(_ path: String, include: [String], query: [String: String] = [:], localized: Bool = false, limit: Int = 500, each: (ResourceIndex, [JSONAPIDocument.Resource]) async -> Void) async throws {
        var q = query.merging(["include": include.joined(separator: ",")]) { $1 }
        if localized { q["countryCode"] = try await countryCode() }
        for _ in 0..<limit {
            try Task.checkCancellation()
            let d = try await get(path, q)
            #if DEBUG
            let known = ResourceIndex(d); unresolved += (d.data?.all ?? []).filter { known.full($0) == nil }.map { "\($0.type)/\($0.id)" }
            #endif
            await each(ResourceIndex(d, localized: localized), d.data?.all ?? [])
            guard let next = d.nextCursor, next != q["page[cursor]"] else { return }
            q["page[cursor]"] = next
        }
    }
    private func firstPage<T>(_ path: String, include: [String], query: [String: String] = [:], _ read: ([JSONAPIDocument.Resource], ResourceIndex) -> [T]) async throws -> [T] {
        let d = try await get(path, query.merging(["include": include.joined(separator: ","), "countryCode": try await countryCode()]) { $1 })
        return read(d.data?.all ?? [], ResourceIndex(d, localized: true))
    }
    static func url(_ path: String, _ query: [String: String]) -> URL {
        var c = URLComponents(string: base.absoluteString + "/" + path)!
        if !query.isEmpty { c.percentEncodedQuery = query.sorted { $0.key < $1.key }.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&") }
        return c.url!
    }
    private func get(_ path: String, _ query: [String: String]) async throws -> JSONAPIDocument {
        try JSONDecoder().decode(JSONAPIDocument.self, from: try await perform(URLRequest(url: Self.url(path, query))))
    }
    #if DEBUG
    /// A read-only look at Tidal's raw answer.
    public func raw(_ path: String, _ query: [String: String], country: Bool = false) async throws -> String {
        var q = query; if country { q["countryCode"] = try await countryCode() }
        return String(decoding: try await perform(URLRequest(url: Self.url(path, q))), as: UTF8.self)
    }
    #endif
    private func send(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> JSONAPIDocument? {
        var r = URLRequest(url: Self.url(path, [:])); r.httpMethod = method
        r.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key") // Makes the retries below safe.
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body); r.setValue("application/vnd.api+json", forHTTPHeaderField: "Content-Type") }
        let data = try await perform(r)
        return try? JSONDecoder().decode(JSONAPIDocument.self, from: data)
    }
    private struct Failure: Decodable { struct Item: Decodable { var detail: String? }; var errors: [Item]? }
    private func perform(_ request: URLRequest) async throws -> Data {
        var r = request, rejected: String?
        r.setValue("application/vnd.api+json", forHTTPHeaderField: "Accept"); r.timeoutInterval = 20
        for attempt in 0..<5 {
            let token = try await auth.accessToken(rejected: rejected)
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await session.data(for: r)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            switch http.statusCode {
            case 200..<300: return data
            case 401 where rejected == nil: rejected = token
            case 429, 500..<600:
                if attempt == 4 { throw http.statusCode == 429 ? TidalAPIError.busy : .refused(http.statusCode, nil) }
                let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? pow(2, Double(attempt)) * 0.5
                try await Task.sleep(for: .seconds(min(wait, 30)))
            case 404: throw TidalAPIError.notFound
            default: throw TidalAPIError.refused(http.statusCode, (try? JSONDecoder().decode(Failure.self, from: data))?.errors?.first?.detail)
            }
        }
        throw TidalAPIError.busy
    }
}
