import SwiftUI
import WaveCore

/// The current song's waveform, measured while it plays and remembered for next time.
@MainActor @Observable
final class Waveforms {
    private(set) var shown = Waveform()
    /// Tidal is playing but only silence arrives, which is what macOS gives when it hasn't been allowed.
    private(set) var hearsNothing = false
    @ObservationIgnored private var meter = WaveformMeter()
    @ObservationIgnored private var song: String?
    @ObservationIgnored private var isChanged = false
    @ObservationIgnored private var saved: [String: Data] = [:]
    @ObservationIgnored private let tap = LoudnessTap()
    @ObservationIgnored private var listening = false
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var hasHeard = false
    @ObservationIgnored private var silentSince: Date?
    @ObservationIgnored private var settled = false
    @ObservationIgnored private var measuring: String?
    @ObservationIgnored private let isSample: Bool
    private static let limit = 5000

    init(isSample: Bool) {
        self.isSample = isSample
        if isSample { for i in 0..<Waveform.count { let x = Double(i); shown.set(i, power: pow(0.12 + 0.3 * abs(sin(x * 0.045)) + 0.22 * abs(sin(x * 1.7) * cos(x * 0.31)), 2)) }; return }
        saved = (try? JSONDecoder().decode([String: Data].self, from: Data(contentsOf: Files.waveforms))) ?? [:]
    }

    func follow(_ p: Player, isSettled: Bool, isOn: Bool, file: URL? = nil, kind: String? = nil) {
        settled = isSettled
        if p.current?.id != song {
            finish(); song = p.current?.id; measuring = nil
            meter = WaveformMeter(song.flatMap { saved[$0] }.flatMap(Waveform.init) ?? .init()); shown = meter.waveform
        }
        if let file, let song, measuring != song, !meter.waveform.isComplete {
            // A file can be read ahead, so its whole shape shows right away.
            measuring = song
            Task { [weak self] in
                var here: URL? = file
                if !file.isFileURL {
                    // A song from the server has to be fetched to be measured, which isn't worth it for one that's skipped.
                    try? await Task.sleep(for: .seconds(4))
                    guard self?.song == song else { return }
                    here = await MusicServer.download(file, kind: kind ?? "")
                }
                guard let here else { return }
                let w = await Waveform.measure(here)
                if !file.isFileURL { try? FileManager.default.removeItem(at: here) }
                guard let self, let w, self.song == song else { return }
                self.meter = WaveformMeter(w); self.shown = w; self.isChanged = !self.isSample
            }
        }
        let want = isOn && p.isPlaying && song != nil && !meter.waveform.isComplete
        if !isOn { hearsNothing = false }
        guard want != listening else { return }
        listening = want; turn += 1; silentSince = nil
        if want { listen(p) } else { tap.stop(); if meter.finish() { shown = meter.waveform; isChanged = true } }
    }
    private func listen(_ p: Player) {
        let mine = turn
        tap.start(app: TidalAppEngine.bundleID) { [weak self, weak p] power, at in
            Task { @MainActor in if let self, let p, self.turn == mine { self.add(power, at, p) } }
        }
    }
    private func add(_ power: Double, _ at: Date, _ p: Player) {
        let c = p.clock
        guard settled, c.isPlaying, p.volume > 0.03 else { silentSince = nil; return }
        if power > 1e-9 { hasHeard = true; silentSince = nil; if hearsNothing { hearsNothing = false } }
        else if !hasHeard {
            let since = silentSince ?? at; silentSince = since
            if at.timeIntervalSince(since) > 6, !hearsNothing { hearsNothing = true }
            return
        }
        guard at.timeIntervalSince(c.date) > 0.4 else { return } // Right after a start or a jump, the sound is still catching up.
        if meter.add(power / (p.volume * p.volume), at: c.position(at: at) - 0.05, of: c.duration) { shown = meter.waveform; isChanged = true }
    }
    /// Keeps what was heard of the last song.
    func finish() {
        if meter.finish() { isChanged = true }
        guard isChanged, let song else { return }; isChanged = false
        saved[song] = meter.waveform.data
        while saved.count > Self.limit, let old = saved.keys.first(where: { $0 != song }) { saved[old] = nil }
        if let d = try? JSONEncoder().encode(saved) { try? Files.write(d, to: Files.waveforms) }
    }
}
