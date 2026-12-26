import Foundation
import Testing
@testable import WaveCore

struct WaveformTests {
    @Test func fillsInAsTheSongPlays() {
        var m = WaveformMeter()
        // One quiet half and one loud half, ten readings a second. Each part is a second long.
        for i in 0..<2400 { _ = m.add(i < 1200 ? 0.01 : 0.25, at: Double(i) / 10, of: 240) }
        #expect(m.waveform.parts[239] == 0 && m.waveform.isComplete)
        #expect(m.finish() && m.waveform.parts[239] != 0)
        let b = m.waveform.bars(60).compactMap { $0 }
        #expect(b.count == 60 && abs(b[59] - 1) < 0.001 && abs(b[0] - pow(0.2, 1.2)) < 0.01)
        #expect(Waveform(m.waveform.data) == m.waveform)
    }
    @Test func leavesUnheardPartsEmpty() {
        var m = WaveformMeter()
        for i in 0..<20 { _ = m.add(0, at: 100 + Double(i) / 10, of: 240) }
        _ = m.finish()
        #expect(m.waveform.parts.count { $0 != 0 } == 2 && m.waveform.parts[100] == 1 && !m.waveform.isComplete)
        #expect(Waveform().isEmpty && Waveform().bars(500).count == 500 && Waveform().bars(500).allSatisfy { $0 == nil })
        #expect(Waveform(Data([1, 2])) == nil)
        #expect(Waveform.part(at: 240, of: 240) == nil && Waveform.part(at: 5, of: 0) == nil && Waveform.part(at: -1, of: 9) == nil)
    }
    /// A shared theme can choose the look, but not start listening.
    @Test func themesCannotTurnOnMeasuring() {
        #expect(!Preferences.lookKeys.contains("measuresWaveform") && Preferences.personalKeys.contains("measuresWaveform"))
        var p = Preferences(); p.merge(["seekBar": .text("Waveform"), "measuresWaveform": .bool(true)] as [String: Value])
        #expect(p.seekBar == .waveform && !p.measuresWaveform)
    }
}
