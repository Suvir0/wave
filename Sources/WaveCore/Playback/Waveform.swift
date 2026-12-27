import Accelerate
import AVFoundation
import Foundation

/// How loud a song is from start to end. Only these numbers are ever kept, never sound.
public struct Waveform: Equatable, Sendable {
    public static let count = 240
    /// Zero means not heard yet. The rest runs from -60 dB to full loudness.
    public private(set) var parts: [UInt8]
    public init() { parts = .init(repeating: 0, count: Self.count) }
    public init?(_ d: Data) { guard d.count == Self.count else { return nil }; parts = [UInt8](d) }
    public var data: Data { Data(parts) }
    public var isEmpty: Bool { parts.allSatisfy { $0 == 0 } }
    /// The last moments of a song are often cut short, so a few gaps are fine.
    public var isComplete: Bool { parts.count { $0 == 0 } <= 4 }

    public static func part(at position: TimeInterval, of duration: TimeInterval) -> Int? {
        guard duration > 0, position >= 0, position < duration else { return nil }
        return min(count - 1, Int(position / duration * Double(count)))
    }
    /// `power` is the average of the squared samples, where 1 is as loud as it gets.
    public mutating func set(_ part: Int, power: Double) {
        guard parts.indices.contains(part), power.isFinite else { return }
        let db = min(0, max(-60, 10 * log10(max(power, 1e-9))))
        parts[part] = UInt8(1 + ((db + 60) / 60 * 254).rounded())
    }
    /// Heights from 0 to 1 against the loudest part, for this many bars. Nil where nothing was heard yet.
    public func bars(_ n: Int) -> [Double?] {
        guard n > 0 else { return [] }
        let loud = parts.map { $0 == 0 ? nil : pow(10, (Double($0 - 1) / 254 * 60 - 60) / 20) }
        let top = max(loud.compactMap { $0 }.max() ?? 1, 0.001)
        return (0..<n).map { i in
            let from = i * Self.count / n, heard = loud[from..<max(from + 1, (i + 1) * Self.count / n)].compactMap { $0 }
            return heard.isEmpty ? nil : pow(heard.reduce(0, +) / Double(heard.count) / top, 1.2)
        }
    }
}

public extension Waveform {
    /// Works out a file's whole waveform at once, without playing it.
    @concurrent static func measure(_ url: URL) async -> Waveform? {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 16384) else { return nil }
        var sums = [Double](repeating: 0, count: count), counts = sums
        while f.framePosition < f.length, !Task.isCancelled {
            let at = f.framePosition
            guard (try? f.read(into: b)) != nil, b.frameLength > 0, let d = b.floatChannelData else { break }
            let part = min(count - 1, Int(Double(at) / Double(f.length) * Double(count)))
            for c in 0..<Int(b.format.channelCount) { var mean: Float = 0; vDSP_measqv(d[c], 1, &mean, vDSP_Length(b.frameLength)); sums[part] += Double(mean) * Double(b.frameLength); counts[part] += Double(b.frameLength) }
        }
        guard !Task.isCancelled else { return nil }
        var w = Waveform(), last = 0.0
        for i in 0..<count { if counts[i] > 0 { last = sums[i] / counts[i] }; w.set(i, power: last) } // Very short songs have fewer pieces than parts.
        return w
    }
}

/// Averages what's heard into the parts of one song's waveform.
public struct WaveformMeter: Sendable {
    public private(set) var waveform: Waveform
    private var part = -1, sum = 0.0, count = 0.0
    public init(_ w: Waveform = .init()) { waveform = w }
    /// Returns whether the waveform changed.
    public mutating func add(_ power: Double, at position: TimeInterval, of duration: TimeInterval) -> Bool {
        guard let now = Waveform.part(at: position, of: duration) else { return false }
        var changed = false
        if now != part { changed = finish(); part = now }
        sum += power; count += 1
        return changed
    }
    public mutating func finish() -> Bool {
        defer { part = -1; sum = 0; count = 0 }
        guard part >= 0, count > 0 else { return false }
        let before = waveform; waveform.set(part, power: sum / count)
        return waveform != before
    }
}
