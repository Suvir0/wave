import CryptoKit
import Foundation
import Security

public struct TidalToken: Codable, Equatable, Sendable {
    public var access: String
    public var refresh: String?
    public var expires: Date
}

public enum TidalAuthError: LocalizedError, Equatable {
    case signedOut, cancelled, denied(String), badResponse, keychain(Int32)
    public var errorDescription: String? {
        switch self {
        case .signedOut: "Connect your Tidal library to continue."
        case .cancelled: "Sign-in was cancelled."
        case .denied(let why): "Tidal didn't approve the sign-in: \(why)"
        case .badResponse: "Tidal's sign-in sent back something unexpected. Try again."
        case .keychain(let code): "The Mac Keychain couldn't save your sign-in (error \(code))."
        }
    }
}

public protocol TokenStore: Sendable {
    func load() -> TidalToken?
    func save(_ token: TidalToken?) throws
}

public struct KeychainStore: TokenStore {
    private var item: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.wave.player", kSecAttrAccount: "tidal-library"] }
    public init() {}
    public func load() -> TidalToken? {
        var out: CFTypeRef?
        let query = item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(TidalToken.self, from: data)
    }
    public func save(_ token: TidalToken?) throws {
        guard let token else { SecItemDelete(item as CFDictionary); return }
        let data = [kSecValueData: try JSONEncoder().encode(token)] as [CFString: Any]
        var status = SecItemUpdate(item as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(data) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw TidalAuthError.keychain(status) }
    }
}

/// Signs in with OAuth and PKCE on Tidal's own page. Wave never sees the password and needs no client secret.
public actor TidalAuth {
    public static let redirect = "wave://callback"
    static let scopes = "user.read collection.read collection.write playlists.read playlists.write search.read recommendations.read"
    private let clientID: String
    private let store: any TokenStore
    private let session: URLSession
    private var token: TidalToken?
    private var didLoad = false
    private var refreshing: Task<TidalToken, Error>?

    public init(clientID: String, store: any TokenStore = KeychainStore(), session: URLSession = URLSession(configuration: .ephemeral)) {
        self.clientID = clientID; self.store = store; self.session = session
    }

    public var isSignedIn: Bool { current() != nil }
    private func current() -> TidalToken? {
        if !didLoad { token = store.load(); didLoad = true }
        return token
    }

    static func random() -> String { Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }).base64URL }
    static func challenge(_ verifier: String) -> String { Data(SHA256.hash(data: Data(verifier.utf8))).base64URL }
    static func authorizeURL(clientID: String, challenge: String, state: String) -> URL {
        var c = URLComponents(string: "https://login.tidal.com/authorize")!
        c.queryItems = [.init(name: "response_type", value: "code"), .init(name: "client_id", value: clientID), .init(name: "redirect_uri", value: redirect),
                        .init(name: "scope", value: scopes), .init(name: "code_challenge_method", value: "S256"), .init(name: "code_challenge", value: challenge), .init(name: "state", value: state)]
        return c.url!
    }
    static func code(from callback: URL, state: String) throws -> String {
        let q = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func v(_ n: String) -> String? { q.first { $0.name == n }?.value }
        guard v("state") == state else { throw TidalAuthError.badResponse }
        if let e = v("error") { throw TidalAuthError.denied(v("error_description") ?? e) }
        guard let code = v("code") else { throw TidalAuthError.badResponse }
        return code
    }

    /// `present` shows Tidal's page and returns the address it sends the person back to.
    public func signIn(present: @Sendable (URL) async throws -> URL) async throws {
        let verifier = Self.random(), state = Self.random()
        let back = try await present(Self.authorizeURL(clientID: clientID, challenge: Self.challenge(verifier), state: state))
        let new = try await request(["grant_type": "authorization_code", "code": try Self.code(from: back, state: state), "redirect_uri": Self.redirect, "code_verifier": verifier], keeping: nil)
        try store.save(new); token = new; didLoad = true
    }
    public func signOut() { refreshing?.cancel(); refreshing = nil; token = nil; didLoad = true; try? store.save(nil) }

    /// A usable access token, refreshed first when it's about to expire. Callers at the same time share one refresh.
    public func accessToken(rejected: String? = nil) async throws -> String {
        guard let now = current() else { throw TidalAuthError.signedOut }
        if now.expires > Date(timeIntervalSinceNow: 60), now.access != rejected { return now.access }
        if let refreshing { return try await refreshing.value.access }
        guard let refresh = now.refresh else { signOut(); throw TidalAuthError.signedOut }
        let task = Task { try await request(["grant_type": "refresh_token", "refresh_token": refresh], keeping: refresh) }
        refreshing = task; defer { refreshing = nil }
        do {
            let new = try await task.value
            guard token != nil else { throw TidalAuthError.signedOut }
            token = new; try? store.save(new); return new.access
        } catch let e as TidalAuthError { signOut(); if case .denied = e { throw TidalAuthError.signedOut }; throw e }
    }

    private struct Response: Decodable { var access_token: String, refresh_token: String?, expires_in: Double }
    private struct Failure: Decodable { var error: String?, error_description: String? }
    private func request(_ fields: [String: String], keeping old: String?) async throws -> TidalToken {
        var r = URLRequest(url: URL(string: "https://auth.tidal.com/v1/oauth2/token")!); r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(fields.merging(["client_id": clientID]) { $1 }.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: .unreserved)!)" }.joined(separator: "&").utf8)
        let (data, response) = try await session.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Only a clear "no" ends the sign-in. An outage must not.
        if (400..<500).contains(status), status != 429 {
            let f = try? JSONDecoder().decode(Failure.self, from: data)
            throw TidalAuthError.denied(f?.error_description ?? f?.error ?? "error \(status)")
        }
        guard status == 200, let t = try? JSONDecoder().decode(Response.self, from: data) else { throw URLError(.badServerResponse) }
        return TidalToken(access: t.access_token, refresh: t.refresh_token ?? old, expires: Date(timeIntervalSinceNow: t.expires_in))
    }
}

extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}
extension CharacterSet {
    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
