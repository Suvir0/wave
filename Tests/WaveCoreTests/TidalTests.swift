import Foundation
import Testing
@testable import WaveCore

/// Answers requests from a script, so no test touches the network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, String) -> (Int, [String: String], String)
    nonisolated(unsafe) static var handlers: [String: Handler] = [:]
    static let lock = NSLock()
    static func session(_ h: @escaping Handler) -> URLSession {
        let key = UUID().uuidString
        lock.withLock { handlers[key] = h }
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubProtocol.self]; c.httpAdditionalHeaders = ["X-Stub": key]
        return URLSession(configuration: c)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let h = Self.lock.withLock { Self.handlers[request.value(forHTTPHeaderField: "X-Stub") ?? ""] }!
        var body = Data()
        if let s = request.httpBodyStream { s.open(); var b = [UInt8](repeating: 0, count: 4096); while case let n = s.read(&b, maxLength: 4096), n > 0 { body.append(contentsOf: b[..<n]) } }
        let (code, headers, text) = h(request, String(decoding: body, as: UTF8.self))
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
}
final class MemoryStore: TokenStore, @unchecked Sendable {
    let lock = NSLock(); var token: TidalToken?
    init(_ t: TidalToken?) { token = t }
    func load() -> TidalToken? { lock.withLock { token } }
    func save(_ t: TidalToken?) { lock.withLock { token = t } }
}
final class Log: @unchecked Sendable { let lock = NSLock(); private var a: [String] = []; func add(_ s: String) { lock.withLock { a.append(s) } }; var all: [String] { lock.withLock { a } } }
private func token(_ a: String, valid: Bool = true) -> TidalToken { TidalToken(access: a, refresh: "R1", expires: Date(timeIntervalSinceNow: valid ? 3600 : -5)) }

@Suite struct TidalAuthTests {
    @Test func pkceMatchesTheStandard() { #expect(TidalAuth.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM") }
    @Test func callbackIsChecked() throws {
        #expect(try TidalAuth.code(from: URL(string: "wave://callback?code=abc&state=s")!, state: "s") == "abc")
        #expect(throws: TidalAuthError.badResponse) { try TidalAuth.code(from: URL(string: "wave://callback?code=abc&state=x")!, state: "s") }
        #expect(throws: TidalAuthError.denied("no")) { try TidalAuth.code(from: URL(string: "wave://callback?error=access_denied&error_description=no&state=s")!, state: "s") }
    }
    @Test func signInExchangesTheCodeWithoutASecret() async throws {
        let log = Log(), store = MemoryStore(nil)
        let auth = TidalAuth(clientID: "id", store: store, session: StubProtocol.session { _, body in log.add(body); return (200, [:], #"{"access_token":"A","refresh_token":"R","expires_in":3600}"#) })
        try await auth.signIn { url in
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "state" }!.value!
            return URL(string: "wave://callback?code=c1&state=\(state)")!
        }
        #expect(store.load()?.access == "A"); #expect(try await auth.accessToken() == "A")
        #expect(log.all[0].contains("code_verifier=") && log.all[0].contains("redirect_uri=wave%3A%2F%2Fcallback") && !log.all[0].contains("secret"))
    }
    @Test func callersShareOneRefresh() async throws {
        let log = Log(), store = MemoryStore(token("old", valid: false))
        let auth = TidalAuth(clientID: "id", store: store, session: StubProtocol.session { _, b in log.add(b); Thread.sleep(forTimeInterval: 0.05); return (200, [:], #"{"access_token":"new","expires_in":3600}"#) })
        async let a = auth.accessToken(), b = auth.accessToken()
        #expect(try await [a, b] == ["new", "new"]); #expect(log.all.count == 1); #expect(store.load()?.refresh == "R1")
    }
    @Test func onlyARefusalSignsOut() async throws {
        let down = MemoryStore(token("old", valid: false)), refused = MemoryStore(token("old", valid: false))
        await #expect(throws: URLError.self) { try await TidalAuth(clientID: "id", store: down, session: StubProtocol.session { _, _ in (503, [:], "") }).accessToken() }
        #expect(down.load() != nil)
        await #expect(throws: TidalAuthError.signedOut) { try await TidalAuth(clientID: "id", store: refused, session: StubProtocol.session { _, _ in (400, [:], #"{"error":"invalid_grant"}"#) }).accessToken() }
        #expect(refused.load() == nil)
    }
}

@Suite struct TidalAPITests {
    static func api(_ h: @escaping StubProtocol.Handler) -> TidalAPI { TidalAPI(auth: TidalAuth(clientID: "id", store: MemoryStore(token("A")), session: StubProtocol.session { _, _ in (200, [:], #"{"access_token":"B","expires_in":3600}"#) }), session: StubProtocol.session(h)) }
    static func page(_ id: String, next: String?) -> String { """
        {"data":[{"id":"\(id)","type":"tracks","meta":{"addedAt":"2026-01-01T00:00:00Z","itemId":"e\(id)"}},{"id":"v\(id)","type":"videos"}],"links":{"self":"x"\(next.map { ",\"meta\":{\"nextCursor\":\"\($0)\"}" } ?? "")},
        "included":[{"id":"\(id)","type":"tracks","attributes":{"title":"Song","version":"Live","duration":"PT1H2M3S","explicit":true},"relationships":{"artists":{"data":[{"id":"9","type":"artists"}],"links":{"self":"x"}},"albums":{"data":[{"id":"7","type":"albums"}]},"radio":{"links":{"self":"y"}}}},
        {"id":"9","type":"artists","attributes":{"name":"Ann"}},{"id":"7","type":"albums","attributes":{"title":"LP"},"relationships":{"coverArt":{"data":[{"id":"c","type":"artworks"}]}}},
        {"id":"c","type":"artworks","attributes":{"mediaType":"IMAGE","files":[{"href":"https://x/1280","meta":{"width":1280,"height":1280}},{"href":"https://x/80","meta":{"width":80,"height":80}},{"href":"https://x/640","meta":{"width":640,"height":640}}]}}]}
        """ }
    @Test func readsEveryPage() async throws {
        let log = Log(), got = Log()
        let api = Self.api { r, _ in let u = r.url!.absoluteString; log.add(u); return (200, [:], u.contains("cursor") ? Self.page("2", next: nil) : Self.page("1", next: "n+1")) }
        try await api.savedTracks { for t in $0 { got.add("\(t.id) \(t.title) \(t.artist) \(t.album) \(Int(t.duration)) \(t.artwork == .remote(URL(string: "https://x/640")!)) \(t.entryID ?? "")") } }
        #expect(got.all == ["1 Song (Live) Ann LP 3723 true e1", "2 Song (Live) Ann LP 3723 true e2"])
        #expect(log.all.count == 2 && log.all[1].contains("page%5Bcursor%5D=n%2B1"))
    }
    @Test func waitsWhenLimitedAndRefreshesWhenRejected() async throws {
        let log = Log()
        let api = Self.api { r, _ in
            log.add(r.value(forHTTPHeaderField: "Authorization")!)
            return switch log.all.count { case 1: (429, ["Retry-After": "0"], ""); case 2: (401, [:], ""); default: (200, [:], Self.page("1", next: nil)) }
        }
        try await api.savedTracks { _ in }
        #expect(log.all == ["Bearer A", "Bearer A", "Bearer B"])
    }
    @Test func duplicatesAreReported() async throws {
        let log = Log()
        let api = Self.api { r, b in log.add(b); return b.contains("FAIL") ? (409, [:], "{}") : (200, [:], "{}") }
        await #expect(throws: TidalAPIError.duplicate) { try await api.add(["1"], toPlaylist: "p") }
        try await api.add(["1"], toPlaylist: "p", allowDuplicates: true); #expect(log.all.count == 2)
    }
    @Test func movesUseEntryIDs() async throws {
        let log = Log(), api = Self.api { r, b in log.add("\(r.httpMethod!) \(b)"); return (200, [:], "") }
        func t(_ i: String) -> Track { Track(id: i, title: "", artist: "", duration: 0, entryID: "e" + i) }
        try await api.move(t("1"), before: t("2"), inPlaylist: "p"); try await api.move(t("1"), before: nil, inPlaylist: "p")
        #expect(log.all[0].hasPrefix("PATCH") && log.all[0].contains(#""positionBefore":"e2""#)); #expect(!log.all[1].contains("positionBefore"))
    }
    /// Tidal refuses more than 10 includes and counts each parent of a nested one.
    @Test func searchStaysUnderTheIncludeLimit() async throws {
        let log = Log(), api = Self.api { r, _ in log.add(URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems?.first { $0.name == "include" }?.value ?? ""); return (200, [:], #"{"data":[]}"#) }
        #expect(try await api.search("x").isEmpty)
        for include in log.all {
            var all = Set<String>()
            for path in include.split(separator: ",") { let p = path.split(separator: "."); for n in 1...p.count { all.insert(p[..<n].joined(separator: ".")) } }
            #expect(all.count <= 10)
        }
    }
    /// Tidal leaves `availability` out entirely when a release can't stream.
    static func release(_ id: String, _ code: String, live: Bool) -> String {
        page(id, next: nil).replacingOccurrences(of: #""title":"Song","#, with: #""title":"Song","isrc":"\#(code)",\#(live ? #""availability":["STREAM","DJ"],"# : "")"#)
    }
    static let me = #"{"data":{"id":"1","type":"users","attributes":{"country":"US"}}}"#
    static let list = Collection(id: "p", kind: .playlist, title: "", subtitle: "")

    @Test func deadReleasesAreSwappedByRecording() async throws {
        let log = Log(), kept = Box()
        let api = Self.api { r, b in
            let u = r.url!.absoluteString; log.add(u + b)
            return (200, [:], u.contains("users/me") ? Self.me : u.contains("isrc") ? Self.release("new", "X1", live: true) : Self.release("old", "X1", live: false))
        }
        try await api.tracks(in: Self.list) { await kept.add($0) }
        let t = try #require(await kept.all.first)
        #expect(t.id == "new" && t.savedID == "old" && t.entryID == "eold" && !t.isUnavailable)
        try await api.remove(t, fromPlaylist: "p")
        #expect(log.all.last!.contains(#""id":"old""#))
    }
    @Test(arguments: [("PT1H2M4S", true), ("PT3M0S", false)]) func reissuesMustMatchClosely(length: String, same: Bool) async throws {
        let kept = Box()
        let api = Self.api { r, _ in
            let u = r.url!.absoluteString
            if u.contains("users/me") { return (200, [:], Self.me) }
            guard u.contains("searchResults") else { return (200, [:], Self.release("old", "X1", live: false)) }
            let found = Self.release("new", "X2", live: true).replacingOccurrences(of: "PT1H2M3S", with: length).replacingOccurrences(of: "Live\"", with: "Live (Album Version)\"")
            let included = found[found.range(of: #""included":"#)!.lowerBound...]
            return (200, [:], #"{"data":{"id":"s","type":"searchResults","relationships":{"tracks":{"data":[{"id":"new","type":"tracks"}]}}},"# + included)
        }
        try await api.tracks(in: Self.list) { await kept.add($0) }
        let t = try #require(await kept.all.first)
        #expect(t.id == (same ? "new" : "old") && t.isUnavailable == !same)
    }
    @Test func repeatsMeanSomethingIsMissing() async throws {
        let log = Log(), kept = Box()
        let api = Self.api { r, _ in
            let u = r.url!.absoluteString; log.add(u)
            let second = u.contains("cursor"), byName = u.contains("sort=title")
            return (200, [:], Self.page(second && byName ? "2" : "1", next: second ? nil : "n"))
        }
        try await api.savedTracks { await kept.add($0) }
        #expect(await kept.all.map(\.id) == ["1", "2"]); #expect(log.all.count == 4)
    }
    @Test func historyFromOlderVersionsStillLoads() throws {
        let old = #"{"id":"1","title":"T","artist":"A","album":"","duration":1,"artwork":{"none":{}},"isExplicit":false}"#
        #expect(try JSONDecoder().decode(Track.self, from: Data(old.utf8)).isUnavailable == false)
    }
    @Test func mergingKeepsTheNewestFirst() {
        func t(_ id: String, _ day: String?) -> Track { var t = Track(id: id, title: "", artist: "", duration: 0); t.added = day; return t }
        #expect([t("a", "2026-03"), t("b", "2026-01")].merging([t("c", "2026-02"), t("a", "2026-03"), t("new", nil)]).map(\.id) == ["new", "a", "c", "b"])
    }
}
private actor Box { var all: [Track] = []; func add(_ t: [Track]) { all += t } }
