import Foundation

public struct LyricLine: Identifiable, Hashable, Sendable {
    public var id: Int
    /// Nil when the lyrics are not synced.
    public var time: TimeInterval?
    public var text: String
    /// Empty when only the line is timed.
    public var words: [LyricWord] = []
    public var end: TimeInterval?
}

public struct Lyrics: Hashable, Sendable {
    public var lines: [LyricLine]
    public var isSynced: Bool { lines.first?.time != nil }

    public init(plain: String) {
        lines = plain.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            .map { LyricLine(id: $0.offset, time: nil, text: $0.element.trimmingCharacters(in: .whitespaces)) }
    }

    /// Parses LRC: `[mm:ss.xx] text`, several stamps per line, and an `[offset:±ms]` tag.
    public init(lrc: String) {
        var offset = 0.0
        var found: [(TimeInterval, String)] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = raw[...]
            var stamps: [TimeInterval] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<end]
                rest = rest[rest.index(after: end)...]
                let parts = tag.split(separator: ":", maxSplits: 1)
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) { stamps.append(m * 60 + s) }
                else if parts.count == 2, parts[0].lowercased() == "offset",
                        let ms = Double(parts[1].trimmingCharacters(in: .whitespaces)) { offset = ms / 1000 }
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            found += stamps.map { ($0, text) }
        }
        lines = found.sorted { $0.0 < $1.0 }.enumerated()
            .map { LyricLine(id: $0.offset, time: max(0, $0.element.0 - offset), text: $0.element.1) }
    }

    /// The line being sung, or nil before the first one.
    public func index(at position: TimeInterval) -> Int? {
        guard isSynced else { return nil }
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if (lines[mid].time ?? 0) <= position { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : low - 1
    }
}
