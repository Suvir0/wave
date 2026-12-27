import Foundation

/// A copy of a song that can be played.
public enum Pick: Equatable, Sendable {
    /// A file can be on this Mac or come from the server.
    case tidal(Track), file(URL, AudioQuality)
    var isFromServer: Bool { if case .file(let u, _) = self { !u.isFileURL } else { false } }
}
/// The copies of a song, best first.
public struct Choice: Equatable, Sendable {
    public var picks: [Pick]
    /// False while Tidal might have a better copy that hasn't been looked for.
    public var isSure: Bool
    public init(_ picks: [Pick], isSure: Bool = true) { self.picks = picks; self.isSure = isSure }
}

/// Finds every copy of a song and puts them in the order the person asked for.
@MainActor public final class SourceFinder {
    public var rules: SourceRules { didSet { if rules.isStrict != oldValue.isStrict { matches = [:]; onServer = [:]; onTidal = [:] } } }
    public var files = FileLibrary() { didSet { matches = [:] } }
    public var server = FileLibrary() { didSet { onServer = [:] } }
    /// Where a song on the server can be played from. Nil without a server.
    public var stream: ((MusicFile.Remote) -> URL)?
    /// Looks for a song on Tidal. Nil while no account is connected.
    public var search: ((Track, _ strictly: Bool) async throws -> Track?)?
    private let exists: (String) -> Bool
    private var matches: [String: Track?] = [:], onServer: [String: Track?] = [:], onTidal: [String: Track?] = [:]
    public init(rules: SourceRules, exists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) { self.rules = rules; self.exists = exists }

    /// The file with the same recording as a song from elsewhere, or as a file that's gone.
    public func file(like t: Track) -> Track? { Self.find(t, in: files, rules.isStrict, &matches) }
    /// The same, on the server.
    public func onServer(like t: Track) -> Track? { Self.find(t, in: server, rules.isStrict, &onServer) }
    private static func find(_ t: Track, in l: FileLibrary, _ strictly: Bool, _ known: inout [String: Track?]) -> Track? {
        guard !l.isEmpty else { return nil }
        if let k = known[t.id] { return k }
        let f = l.match(t, strictly: strictly); known[t.id] = .some(f); return f
    }
    private typealias Copy = (url: URL, quality: AudioQuality)
    private func usable(_ t: Track?) -> Copy? { t.flatMap(files.file).flatMap { exists($0.path) ? ($0.url, $0.quality) : nil } }
    private func reachable(_ t: Track?) -> Copy? {
        guard let t, !t.isUnavailable, let stream, let f = server.file(t), let r = f.remote else { return nil }
        return (stream(r), f.quality)
    }
    /// The copies on this Mac and on the server, best first.
    private func own(_ t: Track) -> [Copy] {
        let mac = usable(files.track(t.id)) ?? usable(file(like: t)), far = reachable(server.track(t.id)) ?? reachable(onServer(like: t))
        guard let mac, let far else { return [mac, far].compactMap(\.self) }
        // Between equals, the file here needs no network.
        let serverFirst = switch rules.own { case .files: false; case .server: true; case .best: far.quality.tier > mac.quality.tier }
        return serverFirst ? [far, mac] : [mac, far]
    }

    public func choice(_ t: Track) -> Choice {
        guard !t.isTidals else { return Choice(order(rules.swapsToFiles ? own(t) : [], t.isUnavailable ? nil : t)) }
        let own = own(t), only = own.map { Pick.file($0.url, $0.quality) }
        guard rules.swapsToTidal, search != nil else { return Choice(only) }
        if let known = onTidal[t.id] { return Choice(order(own, known.flatMap { $0.isUnavailable ? nil : $0 })) }
        return Choice(only, isSure: own.first.map { !rules.isWorthLooking(file: $0.quality.tier) } ?? false)
    }
    private func order(_ own: [Copy], _ tidal: Track?) -> [Pick] {
        var picks = own.map { Pick.file($0.url, $0.quality) }
        guard let tidal else { return picks }
        // Nearly everything on Tidal is lossless, so that's the guess when it doesn't say.
        let better = own.first.map { rules.better(file: $0.quality.tier, tidal: tidal.quality?.tier ?? .lossless) } ?? .tidal
        picks.insert(.tidal(tidal), at: better == .file ? picks.count : 0)
        return picks
    }
    /// The same, after asking Tidal if that could matter.
    public func look(_ t: Track) async -> Choice {
        let now = choice(t)
        guard !now.isSure, await tidalTrack(for: t) != nil else { return Choice(now.picks) }
        return choice(t)
    }
    /// The song on Tidal that matches one of the person's own. The outer nil means Tidal couldn't be asked.
    public func tidalTrack(for t: Track) async -> Track?? {
        if t.isTidals { return .some(t) }
        if let known = onTidal[t.id] { return .some(known) }
        guard let search, let found = try? await search(t, rules.isStrict) else { return nil }
        onTidal[t.id] = .some(found); return .some(found)
    }
    public func forgetTidal() { onTidal = [:] }
}
