import SwiftUI
import WaveCore

/// The player: the song and its controls, then everything else. Clicking the song opens Stage.
struct PlayerBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let track = model.player.current {
            let docked = model.prefs.playerStyle == .docked
            GlassEffectContainer(spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    bar(track, wide: true).frame(minWidth: 800)
                    bar(track, wide: false)
                }
            }.frame(maxWidth: docked ? .infinity : model.prefs.playerWidth).padding(.horizontal, docked ? 0 : 18).padding(.bottom, docked ? 0 : 16)
        }
    }
    @ViewBuilder func bar(_ track: Track, wide: Bool) -> some View {
        let p = model.prefs, high = p.playerHeight, shown = wide ? p.buttons : p.buttons.filter { $0 != .share && $0 != .volume && $0 != .speakers }.prefix(4) + p.buttons.filter { $0 == .speakers }
        let song = HStack(spacing: 10) {
            Button { withAnimation(.smooth(duration: 0.4)) { model.isStageOpen = true } } label: {
                HStack(spacing: 10) {
                    if p.playerCover != .hidden { ArtworkView(artwork: track.artwork, radius: p.playerCover == .round ? 100 : 7, size: .small).frame(width: high - 20) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.ui(size: 13, weight: .semibold)).lineLimit(1)
                        Text(track.artist).font(.ui(size: 12)).foregroundStyle(Color.inkSoft).lineLimit(1)
                    }.frame(width: wide ? 140 : 104, alignment: .leading)
                }.contentShape(.rect)
            }.buttonStyle(.plain).help("Open now playing").accessibilityLabel("\(track.title) by \(track.artist). Open now playing")
                .contextMenu { TrackMenu(track: track, playlist: nil) }
            HStack(spacing: 2) {
                if p.playerModes, wide { ShuffleButton() }
                IconButton(symbol: "backward.fill", label: "Previous") { model.engine.previous() }
                PlayButton(isPlaying: model.player.isPlaying) { model.playPause() }
                IconButton(symbol: "forward.fill", label: "Next") { model.engine.next() }
                if p.playerModes, wide { RepeatButton() }
            }
            if p.playerTimes { PositionLabel(player: model.player) }
            WaveScrubber(player: model.player) { model.engine.seek(to: $0) }.frame(minWidth: 60)
            if wide {
                if p.playerTimes { EndLabel() }
                if p.showsQuality { QualityBadge(format: model.player.format) }
            }
        }.padding(.leading, p.playerCover == .hidden ? 20 : 10).padding(.trailing, 16).frame(height: high)
        let rest = HStack(spacing: 0) { ForEach(shown, id: \.self) { PlayerButtonView(kind: $0, panel: model.panel) } }.padding(.horizontal, 12).frame(height: high)
        if p.playerStyle == .docked { HStack(spacing: 0) { song; rest }.overlay(alignment: .top) { Color.hairline.frame(height: 1) }.surface(.rect(cornerRadius: 0), heavy: true) }
        else { HStack(spacing: 8) { song.surface(.capsule); if !shown.isEmpty { rest.surface(.capsule) } } }
    }
}
struct ShuffleButton: View { @Environment(AppModel.self) private var model
    var body: some View { IconButton(symbol: "shuffle", label: "Shuffle", isOn: model.player.isShuffled) { model.engine.toggleShuffle() } } }
struct RepeatButton: View { @Environment(AppModel.self) private var model
    var body: some View { IconButton(symbol: model.player.repeatMode == .one ? "repeat.1" : "repeat", label: "Repeat", isOn: model.player.repeatMode != .off) { model.engine.setRepeat(model.player.repeatMode.next) } } }

/// One of the buttons people can pick and arrange.
struct PlayerButtonView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var kind: Preferences.PlayerButton, panel: SidePanel?
    var body: some View {
        switch kind {
        case .like: IconButton(symbol: model.player.isLiked ? "heart.fill" : "heart", label: model.player.isLiked ? "Unlike" : "Like") { model.engine.toggleLike() }
        case .lyrics: IconButton(symbol: "quote.bubble", label: "Lyrics", isOn: panel == .lyrics) { model.toggle(.lyrics) }
        case .queue: IconButton(symbol: "list.bullet", label: "Queue", isOn: panel == .queue) { model.toggle(.queue) }
        case .sleep: SleepControl(always: model.isStageOpen || model.prefs.playerModes)
        case .share: IconButton(symbol: "square.and.arrow.up", label: "Share") { if let t = model.player.current { model.share = .song(t) } }
        case .volume: VolumeControl()
        case .speakers: SpeakerControl()
        case .mini: IconButton(symbol: "pip.enter", label: "Mini player") { openWindow(id: "mini") }
        case .ambient: IconButton(symbol: "sparkles.tv", label: "Ambient mode", isOn: model.isAmbientOpen) { model.overlays.toggleAmbient() }
        case .floating: IconButton(symbol: "captions.bubble", label: "Floating lyrics", isOn: model.prefs.floatingLyrics) { model.prefs.floatingLyrics.toggle() }
        }
    }
}

/// The song's length, or the time left.
struct EndLabel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.prefs.showsRemaining { PositionLabel(player: model.player, isRemaining: true) }
        else { Text(model.player.duration.clock).font(.ui(size: 11)).monospacedDigit().foregroundStyle(Color.inkSoft) }
    }
}

struct VolumeControl: View {
    @Environment(AppModel.self) private var model
    @State private var open = false
    var body: some View {
        let icon = model.player.volume == 0 ? "speaker.slash" : "speaker.wave.2"
        if model.prefs.showsVolume {
            HStack(spacing: 4) { Image(systemName: icon).font(.ui(size: 13, weight: .medium)).foregroundStyle(Color.inkSoft).frame(width: 24).accessibilityHidden(true); slider.controlSize(.small).frame(width: 84) }.padding(.leading, 6)
        } else {
            IconButton(symbol: icon, label: "Volume") { open.toggle() }
                .popover(isPresented: $open, arrowEdge: .top) { slider.frame(width: 160).padding(14) }
        }
    }
    var slider: some View { Slider(value: Binding { model.player.volume } set: { model.engine.setVolume($0) }, in: 0...1).accessibilityLabel("Volume").tint(Color.accent) }
}

struct MiniPlayer: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    var body: some View {
        ZStack(alignment: .bottom) {
            ArtworkView(artwork: model.player.current?.artwork ?? .none, radius: 0)
            VStack(spacing: 6) {
                Text(model.player.current?.title ?? "Nothing playing").font(.ui(size: 13, weight: .semibold)).lineLimit(1)
                Text(model.player.current?.artist ?? "").font(.ui(size: 12)).foregroundStyle(Color.inkSoft).lineLimit(1)
                WaveScrubber(player: model.player) { model.engine.seek(to: $0) }
                HStack(spacing: 12) {
                    IconButton(symbol: "backward.fill", label: "Previous") { model.engine.previous() }
                    PlayButton(isPlaying: model.player.isPlaying) { model.playPause() }
                    IconButton(symbol: "forward.fill", label: "Next") { model.engine.next() }
                }
            }.padding(12).frame(maxWidth: .infinity).surface(.rect(cornerRadius: 18), heavy: true).padding(10)
        }.frame(width: model.prefs.miniSize, height: model.prefs.miniSize).ignoresSafeArea().foregroundStyle(Color.ink)
    }
}
