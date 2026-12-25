import Foundation

/// A word, or part of one, with when it's sung.
public struct LyricWord: Hashable, Sendable {
    public var text: String, start: TimeInterval, end: TimeInterval
}

extension Lyrics {
    /// Reads LRCLIB's `lyricsfile`, a small fixed subset of YAML. Returns nil unless it has word timings.
    public init?(lyricsfile: String) {
        struct Part { var text = "", start: Double?, end: Double? }
        var found: [(line: Part, words: [Part])] = [], inLines = false, last: (depth: Int, word: Bool)?
        for raw in lyricsfile.split(whereSeparator: \.isNewline) {
            let depth = raw.prefix { $0 == " " }.count
            var rest = raw.dropFirst(depth)
            if depth == 0, !rest.hasPrefix("-") { inLines = rest.hasPrefix("lines:"); last = nil; continue }
            guard inLines else { continue }
            if rest.hasPrefix("- ") {
                rest = rest.dropFirst(2)
                if depth == 0 { found.append((Part(), [])) } else if !found.isEmpty { found[found.count - 1].words.append(Part()) }
                last = (depth, depth > 0)
            }
            guard let last, !found.isEmpty, let colon = rest.firstIndex(of: ":") else { continue }
            let n = found.count - 1, inWord = last.word && depth >= last.depth && !found[n].words.isEmpty
            let value = String(rest[rest.index(after: colon)...])
            func set(_ p: inout Part) {
                switch rest[..<colon] {
                case "text": p.text = Self.scalar(value)
                case "start_ms": p.start = Double(value.trimmingCharacters(in: .whitespaces)).map { $0 / 1000 }
                case "end_ms": p.end = Double(value.trimmingCharacters(in: .whitespaces)).map { $0 / 1000 }
                default: break
                }
            }
            if inWord { set(&found[n].words[found[n].words.count - 1]) } else { set(&found[n].line) }
        }
        let timed = found.filter { $0.line.start != nil }.sorted { $0.line.start! < $1.line.start! }
        guard timed.contains(where: { !$0.words.isEmpty }) else { return nil }
        lines = timed.enumerated().map { n, f in
            let start = f.line.start!, next = n + 1 < timed.count ? timed[n + 1].line.start! : .infinity
            let end = max(start, f.line.end ?? min(next, start + 5))
            var words: [LyricWord] = []
            for (i, w) in f.words.enumerated() where !w.text.isEmpty {
                let from = max(words.last?.start ?? 0, w.start ?? words.last?.end ?? start)
                let to = w.end ?? (i + 1 < f.words.count ? f.words[i + 1].start : nil) ?? end
                words.append(LyricWord(text: w.text, start: from, end: max(from + 0.05, to)))
            }
            // Words that don't add up to the line are more confusing than none.
            let joined = words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            func plain(_ s: String) -> String { s.filter { !$0.isWhitespace } }
            return LyricLine(id: n, time: start, text: f.line.text, words: plain(joined) == plain(f.line.text) ? words : [], end: end)
        }
    }

    /// One YAML text value: bare, 'single' or "double" quoted.
    static func scalar(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") { return s.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'") }
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") { return (try? JSONDecoder().decode(String.self, from: Data(s.utf8))) ?? String(s.dropFirst().dropLast()) }
        return s
    }
}
