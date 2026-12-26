import Foundation

/// Lyrics from lrclib.net. Sends only the song's title, artist, album and length.
public actor LRCLIB {
    private struct Record: Decodable { var instrumental: Bool?; var plainLyrics: String?; var syncedLyrics: String?; var lyricsfile: String? }
    private var cache: [String: Lyrics?] = [:]
    private var retryAfter = Date.distantPast
    private let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }

    /// The first artist alone, which is how most songs are listed, then the whole text for names such as "Tyler, The Creator".
    static func artists(_ t: Track) -> [String] { let first = t.artist.components(separatedBy: ", ")[0]; return first == t.artist ? [first] : [first, t.artist] }
    static func request(for t: Track, by artist: String? = nil) -> URLRequest {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [.init(name: "track_name", value: t.title), .init(name: "artist_name", value: artist ?? artists(t)[0]),
                        .init(name: "album_name", value: t.album), .init(name: "duration", value: String(Int(t.duration.rounded())))]
        // "+" is legal in a query but servers read it as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var r = URLRequest(url: c.url!); r.setValue("Wave/1.0", forHTTPHeaderField: "User-Agent"); r.timeoutInterval = 12
        return r
    }
    static func decode(_ data: Data) throws -> Lyrics? {
        let r = try JSONDecoder().decode(Record.self, from: data)
        if let f = r.lyricsfile, let words = Lyrics(lyricsfile: f) { return words }
        if let s = r.syncedLyrics { let l = Lyrics(lrc: s); if !l.lines.isEmpty { return l } }
        if let p = r.plainLyrics, !p.isEmpty { return Lyrics(plain: p) }
        return nil
    }
    /// The answer, if it's already known. The inner nil means there are no lyrics.
    public func ready(for t: Track) -> Lyrics?? { cache[t.id] }
    public func lyrics(for t: Track) async -> Lyrics? {
        if let hit = cache[t.id] { return hit }
        // The service asked for a pause. Wait it out: the caller cancels if the song changes.
        while Date.now < retryAfter { do { try await Task.sleep(for: .seconds(max(0.1, retryAfter.timeIntervalSinceNow))) } catch { return nil } }
        guard !t.title.isEmpty else { return nil }
        for artist in Self.artists(t) {
            guard let (data, response) = try? await session.data(for: Self.request(for: t, by: artist)), let http = response as? HTTPURLResponse else { return nil }
            switch http.statusCode {
            case 200: let l = (try? Self.decode(data)) ?? nil; cache[t.id] = .some(l); return l
            case 404: continue
            case 429, 503: retryAfter = .now + (http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 30) * 1.2; return nil
            default: return nil
            }
        }
        cache[t.id] = .some(nil)
        return nil
    }
}
