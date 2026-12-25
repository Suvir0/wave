import CryptoKit
import Foundation
import Security

public struct LastFMAccount: Codable, Equatable, Sendable { public var key: String, secret: String, session: String, user: String }

public enum LastFMError: LocalizedError, Equatable {
    case notApproved, badKey, signedOut, offline, refused(String)
    public var errorDescription: String? {
        switch self {
        case .notApproved: "Last.fm hasn't seen your approval yet. Approve Wave on its page, then try again."
        case .badKey: "Last.fm doesn't accept that API key and shared secret."
        case .signedOut: "Last.fm ended the connection. Connect again."
        case .offline: "Last.fm can't be reached right now."
        case .refused(let why): "Last.fm said: \(why)"
        }
    }
}

public protocol LastFMStore: Sendable { func load() -> LastFMAccount?; func save(_ a: LastFMAccount?) }
public struct LastFMKeychain: LastFMStore {
    private var item: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.wave.player", kSecAttrAccount: "lastfm"] }
    public init() {}
    public func load() -> LastFMAccount? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(LastFMAccount.self, from: d)
    }
    public func save(_ a: LastFMAccount?) {
        guard let a, let d = try? JSONEncoder().encode(a) else { SecItemDelete(item as CFDictionary); return }
        if SecItemUpdate(item as CFDictionary, [kSecValueData: d] as CFDictionary) == errSecItemNotFound { SecItemAdd(item.merging([kSecValueData: d]) { $1 } as CFDictionary, nil) }
    }
}

/// Sends listens to Last.fm. The person approves Wave on Last.fm's own page, so Wave never sees their password.
public actor LastFM {
    public typealias Send = @Sendable (URLRequest) async throws -> Data
    private let store: any LastFMStore, send: Send, file: URL?
    private var account: LastFMAccount?, didLoad = false
    private var pending: (key: String, secret: String, token: String)?
    private var waiting: [Play] = [], isSending = false

    /// `file` holds listens that couldn't be sent yet.
    public init(store: any LastFMStore = LastFMKeychain(), file: URL? = nil, send: @escaping Send = { try await URLSession.shared.data(for: $0).0 }) {
        self.store = store; self.file = file; self.send = send
        if let file, let d = try? Data(contentsOf: file) { waiting = (try? JSONDecoder().decode([Play].self, from: d)) ?? [] }
    }
    public var user: String? { current()?.user }
    public var waitingCount: Int { waiting.count }
    private func current() -> LastFMAccount? { if !didLoad { account = store.load(); didLoad = true }; return account }

    /// Step one: the page on which to approve Wave.
    public func begin(key: String, secret: String) async throws -> URL {
        let r = try await call(["method": "auth.getToken"], key, secret)
        guard let token = r["token"] as? String else { throw LastFMError.offline }
        pending = (key, secret, token)
        var c = URLComponents(string: "https://www.last.fm/api/auth/")!
        c.queryItems = [.init(name: "api_key", value: key), .init(name: "token", value: token)]
        return c.url!
    }
    /// Step two, after approving. Returns the person's Last.fm name.
    public func finish() async throws -> String {
        guard let p = pending else { throw LastFMError.signedOut }
        let r = try await call(["method": "auth.getSession", "token": p.token], p.key, p.secret)
        guard let s = r["session"] as? [String: Any], let key = s["key"] as? String, let name = s["name"] as? String else { throw LastFMError.offline }
        let a = LastFMAccount(key: p.key, secret: p.secret, session: key, user: name)
        store.save(a); account = a; didLoad = true; pending = nil
        return name
    }
    public func disconnect() { store.save(nil); account = nil; didLoad = true; pending = nil; waiting = []; keep() }

    public func nowPlaying(_ t: Track) async {
        guard let a = current() else { return }
        _ = try? await call(["method": "track.updateNowPlaying", "sk": a.session].merging(Self.fields(t)) { $1 }, a.key, a.secret) // Never retried, as Last.fm asks.
    }
    /// Sends a listen along with any that are still waiting, oldest first.
    public func scrobble(_ p: Play) async throws { waiting.append(p); keep(); try await sendWaiting() }
    public func sendWaiting() async throws {
        guard let a = current(), !isSending else { return }
        isSending = true; defer { isSending = false }
        while !waiting.isEmpty {
            let batch = Array(waiting.prefix(50)); var f = ["method": "track.scrobble", "sk": a.session]
            for (i, p) in batch.enumerated() { f["timestamp[\(i)]"] = String(Int(p.date.timeIntervalSince1970)); for (k, v) in Self.fields(p.track) { f["\(k)[\(i)]"] = v } }
            do { _ = try await call(f, a.key, a.secret) }
            catch LastFMError.refused { } // Sent wrongly, so sending it again can't help.
            catch { if error as? LastFMError == .signedOut { store.save(nil); account = nil }; throw error }
            waiting.removeFirst(min(batch.count, waiting.count)); keep()
        }
    }
    private func keep() {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(waiting).write(to: file, options: .atomic)
    }

    static func fields(_ t: Track) -> [String: String] {
        var f = ["artist": t.artist, "track": t.title]
        if !t.album.isEmpty { f["album"] = t.album }; if t.duration > 0 { f["duration"] = String(Int(t.duration)) }
        return f
    }
    static func signature(_ f: [String: String], secret: String) -> String {
        let text = f.sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined() + secret
        return Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() // MD5 is what Last.fm requires.
    }
    private func call(_ fields: [String: String], _ key: String, _ secret: String) async throws -> [String: Any] {
        var f = fields; f["api_key"] = key; f["api_sig"] = Self.signature(f, secret: secret); f["format"] = "json"
        var r = URLRequest(url: URL(string: "https://ws.audioscrobbler.com/2.0/")!); r.httpMethod = "POST"; r.timeoutInterval = 20
        r.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type"); r.setValue("Wave/1.0", forHTTPHeaderField: "User-Agent")
        r.httpBody = Data(f.map { "\($0.addingPercentEncoding(withAllowedCharacters: .unreserved)!)=\($1.addingPercentEncoding(withAllowedCharacters: .unreserved)!)" }.joined(separator: "&").utf8)
        guard let d = try? await send(r), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw LastFMError.offline }
        if let code = j["error"] as? Int {
            let e: LastFMError = switch code { case 14: .notApproved; case 4, 9, 15: .signedOut; case 10, 13, 26: .badKey; case 8, 11, 16, 29: .offline; default: .refused(j["message"] as? String ?? "error \(code)") }
            throw e
        }
        return j
    }
}
