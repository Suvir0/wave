import SwiftUI
import WaveCore

extension Speaker {
    var symbol: String {
        switch kind { case .builtIn: "laptopcomputer"; case .airPlay: "airplayaudio"; case .bluetooth: "headphones"; case .display: "display"; case .other: "hifispeaker" }
    }
}
extension AppModel {
    func openSpeakerSettings() { if let u = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?output") { NSWorkspace.shared.open(u) } }
    /// The current speaker's own correction. Positive shows lyrics sooner.
    var speakerTiming: Double {
        get { speakers.current.flatMap { prefs.speakerTiming[$0.id] } ?? 0 }
        set { if let s = speakers.current { prefs.speakerTiming[s.id] = abs(newValue) < 0.025 ? nil : newValue } }
    }
    func matchSpeaker() { player.lag = speakers.delay - speakerTiming }
    /// The current song's own correction, since people time lyrics by hand and differ by half a second. Positive shows them sooner.
    var songTiming: Double {
        get { player.current.flatMap { prefs.songTiming[$0.id] } ?? 0 }
        set { if let t = player.current { let v = (newValue * 10).rounded() / 10; prefs.songTiming[t.id] = v == 0 ? nil : min(max(v, -3), 3) } }
    }
    /// How much sooner to show lyrics, from both the setting for every song and this song's own.
    var lyricShift: Double { prefs.lyricOffset + songTiming }
}

/// Where the music plays, and how lyrics keep up with it.
struct SpeakerControl: View {
    @Environment(AppModel.self) private var model
    @State private var open = false
    var body: some View {
        let now = model.speakers.current
        IconButton(symbol: "airplayaudio", label: now.map { "Speakers: \($0.name)" } ?? "Speakers", isOn: now?.kind == .airPlay) { model.speakers.refresh(); open.toggle() }
            .popover(isPresented: $open, arrowEdge: .top) { SpeakerList { open = false }.environment(model) }
    }
}
private struct SpeakerList: View {
    @Environment(AppModel.self) private var model
    var close: () -> Void
    var body: some View {
        @Bindable var model = model
        let s = model.speakers
        VStack(alignment: .leading, spacing: 2) {
            Text("Play on").font(.ui(size: 11, weight: .semibold)).foregroundStyle(Color.inkSoft).padding(.horizontal, 8).padding(.bottom, 4)
            ForEach(s.all) { one in
                SpeakerRow(symbol: one.symbol, name: one.name, isOn: one.id == s.current?.id) { s.use(one) }
            }
            Divider().padding(.vertical, 6)
            SpeakerRow(symbol: "airplayaudio", name: "Find AirPlay Speakers…", isOn: false) { close(); model.openSpeakerSettings() }
            Text("Pick one in Sound settings. It then shows up here.").font(.ui(size: 11)).foregroundStyle(Color.inkSoft).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8)
            if let now = s.current {
                Divider().padding(.vertical, 6)
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text("Lyrics on this speaker"); Spacer(); Text(Self.label(model.speakerTiming)).foregroundStyle(Color.inkSoft).monospacedDigit() }.font(.ui(size: 12))
                    Slider(value: $model.speakerTiming, in: -3...3).controlSize(.small).tint(Color.accent).accessibilityLabel("Lyrics timing on \(now.name)").accessibilityValue(Self.label(model.speakerTiming))
                    if s.delay > 0.05 { Text("Already matched to its \(s.delay.formatted(.number.precision(.fractionLength(1)))) s delay.").font(.ui(size: 11)).foregroundStyle(Color.inkSoft) }
                }.padding(.horizontal, 8)
            }
        }.padding(12).frame(width: 270)
    }
    private static func label(_ v: Double) -> String { abs(v) < 0.025 ? "On time" : String(format: "%.2f s %@", abs(v), v > 0 ? "earlier" : "later") }
}
private struct SpeakerRow: View {
    var symbol: String, name: String, isOn: Bool, action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(isOn ? Color.accent : Color.inkSoft)
                Text(name).lineLimit(1); Spacer(minLength: 8)
                if isOn { Image(systemName: "checkmark").font(.ui(size: 11, weight: .semibold)).foregroundStyle(Color.accent) }
            }.font(.ui(size: 13)).padding(.horizontal, 8).frame(height: 30)
                .background(hovering ? Color.ink.opacity(0.08) : .clear, in: .rect(cornerRadius: 7)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
