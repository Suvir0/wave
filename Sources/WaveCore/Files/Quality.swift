import Foundation

/// How good a recording sounds, whether it's a file or a stream.
public struct AudioQuality: Codable, Hashable, Sendable {
    /// Steps a listener would care about. Two songs on the same step count as equal.
    public enum Tier: Int, Codable, Sendable, Comparable, CaseIterable {
        case low, good, lossless, hiRes
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    public var codec: String, isLossless: Bool, bitDepth: Int?, sampleRate: Int?, kbps: Int?
    public init(codec: String, isLossless: Bool, bitDepth: Int? = nil, sampleRate: Int? = nil, kbps: Int? = nil) {
        self.codec = codec; self.isLossless = isLossless; self.bitDepth = bitDepth; self.sampleRate = sampleRate; self.kbps = kbps
    }
    public var tier: Tier {
        if isLossless { return (bitDepth ?? 16) > 16 || (sampleRate ?? 44100) > 48000 ? .hiRes : .lossless }
        return (kbps ?? 0) >= 220 ? .good : .low
    }
    public func format(isOnServer: Bool = false) -> StreamFormat { StreamFormat(codec: codec, bitDepth: isLossless ? bitDepth : nil, sampleRate: isLossless ? sampleRate : nil, kbps: kbps, isFile: !isOnServer, isOnServer: isOnServer) }
}

/// Which copy of a song plays when there's more than one.
public struct SourceRules: Equatable, Sendable {
    public enum Side: Sendable { case file, tidal }
    public var order: Preferences.SourceOrder, tie: Preferences.SourceSide, limit: AudioQuality.Tier
    /// Files may stand in for Tidal's songs, and Tidal's for files.
    public var swapsToFiles: Bool, swapsToTidal: Bool, isStrict: Bool
    /// Which of the person's own copies comes first.
    public var own: Preferences.OwnOrder
    public init(_ p: Preferences) {
        order = p.sourceOrder; tie = p.sourceTie; swapsToFiles = p.swapsToFiles; swapsToTidal = p.swapsToTidal; isStrict = p.matchesStrictly; own = p.ownOrder
        limit = switch p.tidalLimit { case .low: .good; case .high: .lossless; case .max: .hiRes }
    }
    public func better(file: AudioQuality.Tier, tidal: AudioQuality.Tier) -> Side {
        let tidal = min(tidal, limit)
        return switch order {
        case .files: .file
        case .tidal: .tidal
        case .best: file == tidal ? (tie == .files ? .file : .tidal) : file > tidal ? .file : .tidal
        }
    }
    /// Whether looking a file up on Tidal could change what plays.
    func isWorthLooking(file: AudioQuality.Tier) -> Bool { swapsToTidal && better(file: file, tidal: .hiRes) == .tidal }
}

/// Decides whether two entries are the same recording.
public enum SameSong {
    public static func title(_ t: String) -> String { let p = Duplicates.plain(t); return p.isEmpty ? t.lowercased() : p }
    /// Every name in an artist line, so "A feat. B" still matches "A, B".
    public static func artists(_ line: String) -> Set<String> {
        let split = line.replacing(/\s+(?:feat\.?|ft\.?|featuring|with|x|and)\s+/.ignoresCase(), with: ";")
        return Set(split.split { ",;&/\0".contains($0) }.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty })
    }
    public static func matches(_ a: Track, _ b: Track, strictly: Bool) -> Bool {
        if let x = a.isrc, let y = b.isrc, x.caseInsensitiveCompare(y) == .orderedSame { return true }
        return !strictly && abs(a.duration - b.duration) <= 3 && title(a.title) == title(b.title) && !artists(a.artist).isDisjoint(with: artists(b.artist))
    }
}
