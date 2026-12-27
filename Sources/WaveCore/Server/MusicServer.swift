import CryptoKit
import Foundation
import Security

public enum ServerError: LocalizedError, Equatable {
    case badAddress, needsHTTPS, wrongLogin, badKey, noKeys, notAllowed, notAServer, untrusted, unreachable, keychain(Int32), other(String)
    public var errorDescription: String? {
        switch self {
        case .badAddress: "That address doesn't look right. It should look like https://music.example.com or 192.168.1.20:4533."
        case .needsHTTPS: "This server needs an address that starts with https://, because your login would travel over the internet. Plain http:// only works on your own network, with a number like 192.168.1.20, a name without dots or one that ends in .local."
        case .wrongLogin: "The server didn't accept that username and password."
        case .badKey: "The server didn't accept that API key. It may have been deleted."
        case .noKeys: "This server doesn't take API keys. Use your username and password, or update Navidrome to 0.65 or newer."
        case .notAllowed: "Your account on the server isn't allowed to do that."
        case .notAServer: "There's no Navidrome server at that address."
        case .untrusted: "This Mac doesn't trust the server's certificate."
        case .unreachable: "Wave can't reach the server. Check that it's on, and that Wave is allowed in System Settings > Privacy & Security > Local Network."
        case .keychain(let code): "The Mac Keychain couldn't save your login (error \(code))."
        case .other(let why): "The server said: \(why)"
        }
    }
    /// Trying again later could work without the person doing anything.
    public var isTemporary: Bool { switch self { case .unreachable, .other, .notAServer: true; default: false } }
}

/// How to get into a server. The password itself is never kept, only the scrambled form the server checks.
public struct ServerLogin: Codable, Equatable, Sendable {
    public enum Secret: Codable, Equatable, Sendable { case key(String), token(String, salt: String) }
    public var base: URL, user: String, secret: Secret

    public init(address: String, key: String) throws { base = try Self.base(address); user = ""; secret = .key(key) }
    public init(address: String, user: String, password: String) throws {
        base = try Self.base(address); self.user = user
        let salt = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        secret = .token(Insecure.MD5.hash(data: Data((password + salt).utf8)).map { String(format: "%02x", $0) }.joined(), salt: salt) // What the Subsonic API asks for.
    }
    /// Tells one server and person from another, without saying which.
    public var mark: String { MusicFile.mark("\(base.absoluteString)\n\(user)") }
    public var name: String { base.host() ?? base.absoluteString }

    /// Fills in what people leave out, and refuses to send a login over the internet unprotected.
    static func base(_ typed: String) throws -> URL {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines), given = text.contains("://")
        guard !text.isEmpty, var c = URLComponents(string: given ? text : "http://" + text), let host = c.host, !host.isEmpty, c.user == nil, c.password == nil else { throw ServerError.badAddress }
        c.scheme = given ? c.scheme?.lowercased() : isLocal(host) ? "http" : "https"
        guard c.scheme == "http" || c.scheme == "https" else { throw ServerError.badAddress }
        guard c.scheme == "https" || isLocal(host) else { throw ServerError.needsHTTPS }
        c.query = nil; c.fragment = nil
        // People paste the address of the page they're looking at.
        c.path = c.path.replacing(/\/(?:app|rest)(?:\/.*)?$/, with: ""); while c.path.hasSuffix("/") { c.path.removeLast() }
        guard let u = c.url else { throw ServerError.badAddress }; return u
    }
    /// The names and numbers macOS allows plain http for.
    static func isLocal(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: ["[", "]"])
        if h.contains(":") { return h == "::1" || h.hasPrefix("fe80:") || h.hasPrefix("fc") || h.hasPrefix("fd") }
        let n = h.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        if n.count == 4, let a = n[0], let b = n[1], n[2] != nil, n[3] != nil { return a == 10 || a == 127 || a == 192 && b == 168 || a == 172 && (16...31).contains(b) || a == 169 && b == 254 || a == 100 && (64...127).contains(b) }
        return !h.contains(".") || h.hasSuffix(".local") || h.hasSuffix(".localhost")
    }

    /// The full address of a request. It holds the login, so it must never be saved or shown.
    func url(_ endpoint: String, _ more: [(String, String)] = []) -> URL {
        let login: [(String, String)] = switch secret { case .key(let k): [("apiKey", k)]; case .token(let t, let s): [("u", user), ("t", t), ("s", s)] }
        var c = URLComponents(url: base.appending(path: "rest").appending(path: endpoint), resolvingAgainstBaseURL: false)!
        // A plus sign means a space to many servers, and URLComponents leaves it alone.
        func safe(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.intersection(.init(charactersIn: "\0"..."\u{7f}")).union(.init(charactersIn: "-._~"))) ?? "" }
        c.percentEncodedQuery = (login + [("v", "1.16.1"), ("c", "Wave"), ("f", "json")] + more).map { "\($0)=\(safe($1))" }.joined(separator: "&")
        return c.url!
    }
    /// The original file, not a smaller version made for streaming.
    public func stream(_ id: String) -> URL { url("stream", [("id", id), ("format", "raw")]) }
    public func cover(_ id: String, size: Int) -> URL { url("getCoverArt", [("id", id), ("size", "\(size)")]) }
}

/// A cover on the server. Songs get saved in lists and shown to other apps, so their covers carry an address without the login.
public enum ServerCover {
    public static func url(_ id: String) -> URL { var c = URLComponents(); c.scheme = "wave-server"; c.host = "cover"; c.queryItems = [.init(name: "id", value: id)]; return c.url! }
    public static func id(_ u: URL) -> String? { u.scheme == "wave-server" ? URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value : nil }
}

public protocol ServerStore: Sendable { func load() -> ServerLogin?; func save(_ l: ServerLogin?) throws }
public struct ServerKeychain: ServerStore {
    private var item: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.wave.player", kSecAttrAccount: "music-server"] }
    public init() {}
    public func load() -> ServerLogin? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(ServerLogin.self, from: d)
    }
    public func save(_ l: ServerLogin?) throws {
        guard let l else { SecItemDelete(item as CFDictionary); return }
        let data = [kSecValueData: try JSONEncoder().encode(l)] as [CFString: Any]
        var status = SecItemUpdate(item as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(data) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw ServerError.keychain(status) }
    }
}

/// Everything known about a server's music. Holds nothing secret, so it can be kept in a file.
public struct ServerMusic: Codable, Equatable, Sendable {
    public struct List: Codable, Equatable, Sendable { public var id: String, name: String, changed: String?, songs: [String] }
    /// Whose music this is. See `ServerLogin.mark`.
    public var owner = "", songs: [MusicFile] = [], lists: [List] = [], likes: Set<String> = []
    /// The server's last look through its folders. The same as before means the same songs.
    public var scan: String?
    public init() {}
}

/// Talks to Navidrome, or anything else that speaks the Subsonic API.
public actor MusicServer {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let send: Send, file: URL?, page: Int
    /// `file` is where the list of songs is kept between launches.
    public init(file: URL? = nil, page: Int = 1000, send: Send? = nil) {
        self.file = file; self.page = page
        self.send = send ?? { [session = Self.session()] in try await session.data(for: $0) }
    }
    /// Keeps no cache or cookies, since every address holds the login.
    public static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral; c.urlCache = nil; c.httpShouldSetCookies = false; c.timeoutIntervalForRequest = 20; c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c)
    }

    // MARK: Asking
    private func ask(_ l: ServerLogin, _ endpoint: String, _ more: [(String, String)] = []) async throws -> Reply {
        var r = URLRequest(url: l.url(endpoint, more)); r.setValue("Wave/1.0", forHTTPHeaderField: "User-Agent")
        let data: Data, response: URLResponse
        do { (data, response) = try await send(r) } catch let e as URLError {
            // URLError's own text can include the address, which holds the login.
            switch e.code {
            case .cancelled: throw CancellationError()
            case .appTransportSecurityRequiresSecureConnection: throw ServerError.needsHTTPS
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .secureConnectionFailed: throw ServerError.untrusted
            default: throw ServerError.unreachable
            }
        }
        if let h = response as? HTTPURLResponse, h.statusCode >= 500 { throw ServerError.unreachable }
        guard let reply = (try? JSONDecoder().decode(Envelope.self, from: data))?.reply else { throw ServerError.notAServer }
        guard reply.status == "ok" else {
            switch reply.error?.code {
            case 40: throw ServerError.wrongLogin
            case 44: throw ServerError.badKey
            case 10, 42: if case .key = l.secret, endpoint == "ping" { throw ServerError.noKeys }
            case 50: throw ServerError.notAllowed
            default: break
            }
            throw ServerError.other(reply.error?.message ?? "something went wrong")
        }
        return reply
    }
    /// Checks a login, and finds out whose key it is.
    public func check(_ l: ServerLogin) async throws -> ServerLogin {
        var l = l; _ = try await ask(l, "ping")
        if case .key = l.secret, l.user.isEmpty { l.user = (try? await ask(l, "tokenInfo"))?.tokenInfo?.username ?? "" }
        return l
    }
    public func like(_ id: String, _ on: Bool, _ l: ServerLogin) async throws { _ = try await ask(l, on ? "star" : "unstar", [("id", id)]) }
    /// Counts as a play on the server.
    public func played(_ id: String, at date: Date, _ l: ServerLogin) async throws { _ = try await ask(l, "scrobble", [("id", id), ("time", "\(Int(date.timeIntervalSince1970 * 1000))"), ("submission", "true")]) }
    public func lyrics(_ id: String, _ l: ServerLogin) async -> Lyrics? {
        guard let all = (try? await ask(l, "getLyricsBySongId", [("id", id)]))?.lyricsList?.structuredLyrics else { return nil }
        guard let best = all.first(where: { $0.synced == true }) ?? all.first, let lines = best.line, lines.contains(where: { !($0.value ?? "").isEmpty }) else { return nil }
        var out = Lyrics(plain: lines.map { $0.value ?? "" }.joined(separator: "\n"))
        if best.synced == true, lines.allSatisfy({ $0.start != nil }) {
            // A positive offset means the words come sooner.
            out.lines = lines.enumerated().map { LyricLine(id: $0, time: max(0, Double(($1.start ?? 0) - (best.offset ?? 0)) / 1000), text: ($1.value ?? "").trimmingCharacters(in: .whitespaces)) }
        }
        return out
    }
    /// A copy of a song's file, for measuring. The caller deletes it.
    public static func download(_ u: URL, kind: String) async -> URL? {
        guard let (at, r) = try? await session().download(from: u) else { return nil }
        let to = URL.temporaryDirectory.appending(path: "wave-\(UUID().uuidString).\(kind.filter(\.isLetter))")
        guard (r as? HTTPURLResponse)?.statusCode == 200, (try? FileManager.default.moveItem(at: at, to: to)) != nil else { try? FileManager.default.removeItem(at: at); return nil }
        return to
    }

    // MARK: Everything on it
    public func saved(for l: ServerLogin) -> ServerMusic? {
        guard let file, let d = try? Data(contentsOf: file), let m = try? JSONDecoder().decode(ServerMusic.self, from: d), m.owner == l.mark else { return nil }
        return m
    }
    public func forget() { if let file { try? FileManager.default.removeItem(at: file) } }
    /// Gets what changed since `old`. Songs are only read again after the server has looked through its folders.
    public func sync(_ l: ServerLogin, since old: ServerMusic?, progress: @Sendable (_ songs: Int) async -> Void = { _ in }) async throws -> ServerMusic {
        var new = ServerMusic(); new.owner = l.mark
        let old = old?.owner == l.mark ? old : nil
        let status = try? await ask(l, "getScanStatus").scanStatus
        // While the server is looking, the list can still change, so it's read again next time.
        let scan = status.flatMap { s in s.scanning == true ? nil : s.lastScan.map { "\($0) \(s.count ?? 0)" } }
        if let old, let scan, scan == old.scan { new.songs = old.songs; new.scan = scan } else {
            var seen = Set<String>(), at = 0
            while true {
                let got = try await ask(l, "search3", [("query", ""), ("artistCount", "0"), ("albumCount", "0"), ("songCount", "\(page)"), ("songOffset", "\(at)")]).searchResult3?.song ?? []
                let fresh = got.filter { seen.insert($0.id).inserted }
                new.songs += fresh.compactMap(\.file); at += got.count
                await progress(new.songs.count); try Task.checkCancellation()
                if got.count < page || fresh.isEmpty { break } // Servers that ignore the offset would never end.
            }
            new.scan = scan
        }
        new.likes = Set((try await ask(l, "getStarred2").starred2?.song ?? []).map(\.id))
        for p in try await ask(l, "getPlaylists").playlists?.playlist ?? [] {
            if p.readonly != true, let same = old?.lists.first(where: { $0.id == p.id }), same.changed == p.changed, same.changed != nil { var s = same; s.name = p.name; new.lists.append(s); continue }
            guard let songs = try? await ask(l, "getPlaylist", [("id", p.id)]).playlist?.entry else { continue }
            new.lists.append(.init(id: p.id, name: p.name, changed: p.changed, songs: songs.map(\.id))); try Task.checkCancellation()
        }
        if new != old { keep(new) }
        return new
    }
    private func keep(_ m: ServerMusic) {
        guard let file, let d = try? JSONEncoder().encode(m) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); try? d.write(to: file, options: .atomic)
    }
}

// MARK: What the server sends
private struct Envelope: Decodable { var reply: Reply; enum CodingKeys: String, CodingKey { case reply = "subsonic-response" } }
private struct Reply: Decodable {
    struct Problem: Decodable { var code: Int?, message: String? }
    struct Songs: Decodable { var song: [ServerSong]? }
    struct Lists: Decodable { var playlist: [List]? }
    struct List: Decodable { var id: String, name: String, changed: String?, readonly: Bool?, entry: [ServerSong]? }
    struct Scan: Decodable { var scanning: Bool?, count: Int?, lastScan: String? }
    struct Token: Decodable { var username: String? }
    struct Words: Decodable { var structuredLyrics: [Verse]? }
    struct Verse: Decodable { var synced: Bool?, offset: Int?, line: [Line]? }
    struct Line: Decodable { var start: Int?, value: String? }
    var status: String, error: Problem?, searchResult3: Songs?, starred2: Songs?, playlists: Lists?, playlist: List?, scanStatus: Scan?, tokenInfo: Token?, lyricsList: Words?
}
struct ServerSong: Decodable {
    var id: String, title: String?, artist: String?, displayArtist: String?, displayAlbumArtist: String?, album: String?, albumId: String?, track: Int?, discNumber: Int?, year: Int?, coverArt: String?, size: Int?, suffix: String?, duration: Double?, bitRate: Int?, bitDepth: Int?, samplingRate: Int?
    var path: String?, created: String?, isrc: [String]?, explicitStatus: String?, isVideo: Bool?

    /// Lossless formats, including ones macOS can't play.
    private static let whole: Set<String> = ["flac", "alac", "wav", "wave", "aif", "aiff", "aifc", "wv", "ape", "tta", "tak", "dsf", "dff", "shn"]
    var file: MusicFile? {
        guard isVideo != true else { return nil }
        // Navidrome fills in names like "[Unknown Album]" for songs without tags.
        func text(_ s: String?) -> String? { s.flatMap { $0.isEmpty || $0.hasPrefix("[Unknown ") && $0.hasSuffix("]") ? nil : $0 } }
        func number(_ n: Int?) -> Int? { n.flatMap { $0 > 0 ? $0 : nil } }
        let kind = suffix?.lowercased() ?? ""
        // An .m4a can be either. Only a lossless one has a bit depth.
        let isWhole = Self.whole.contains(kind) || kind == "m4a" && (bitDepth ?? 0) > 0 && (bitRate ?? 0) > 330
        let codec = switch kind { case "m4a", "mp4": isWhole ? "ALAC" : "AAC"; case "opus": "Opus"; case "wav", "wave", "aif", "aiff", "aifc": "PCM"; case "": "Audio"; default: kind.uppercased() }
        let added = created.flatMap { try? Date($0.replacing(/\.\d+/, with: ""), strategy: .iso8601) } ?? .distantPast
        return MusicFile(path: path ?? id, size: size ?? 0, modified: added, added: added, title: text(title) ?? "Untitled", artist: text(displayArtist) ?? text(artist) ?? "Unknown artist", albumArtist: text(displayAlbumArtist), album: text(album) ?? "",
                         number: number(track), disc: number(discNumber), year: number(year).map(String.init), isrc: isrc?.first.map { $0.uppercased().filter { $0.isLetter || $0.isNumber } }.flatMap(text),
                         isExplicit: explicitStatus == "explicit" ? true : explicitStatus == "clean" ? false : nil, duration: duration ?? 0,
                         quality: AudioQuality(codec: codec, isLossless: isWhole, bitDepth: isWhole ? number(bitDepth) : nil, sampleRate: number(samplingRate), kbps: number(bitRate)), cover: text(coverArt), remote: .init(id: id, album: text(albumId), kind: kind))
    }
}
