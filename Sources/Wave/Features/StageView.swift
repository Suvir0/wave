import SwiftUI
import WaveCore

/// Full-window now playing: artwork, large lyrics, nothing else.
struct StageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var awake = true
    @State private var sleeping: Task<Void, Never>?
    var body: some View {
        @Bindable var model = model
        let p = model.prefs, hides = p.stageHides && !awake
        GeometryReader { geo in
            let alone = model.stagePanel == nil
            let art = max(120, min(geo.size.width * (alone ? 0.6 : 0.36) * max(1, p.stageCover), geo.size.height - (alone ? 250 : 290), (alone ? 680 : 520) * max(1, p.stageCover)) * min(1, p.stageCover))
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: geo.size.width * 0.06) {
                    if p.stageCoverRight { side(geo) }
                    if let t = model.player.current {
                        VStack(alignment: p.stageRound ? .center : .leading, spacing: 5) {
                            ArtworkView(artwork: t.artwork, radius: p.stageRound ? 1000 : 14, size: .large).frame(width: art)
                                .scaleEffect(model.player.isPlaying || !p.stageShrinks ? 1 : 0.95).animation(.smooth(duration: 0.5), value: model.player.isPlaying)
                            if p.stageText { Text(t.title).font(.ui(size: 26, weight: .bold)).tracking(-0.4).lineLimit(2).padding(.top, 18)
                            Text(t.album.isEmpty || !p.stageAlbum ? t.artist : "\(t.artist) — \(t.album)").font(.ui(size: 15)).foregroundStyle(Color.ink.opacity(0.7)).lineLimit(1) }
                        }.frame(width: art)
                    }
                    if !p.stageCoverRight { side(geo) }
                }.frame(maxWidth: .infinity).padding(.horizontal, geo.size.width * 0.06).padding(.top, 52).frame(maxHeight: .infinity)
                .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: model.stagePanel)
                controls.padding(.horizontal, 28).padding(.bottom, 24).padding(.top, 8).opacity(hides ? 0 : 1).animation(.smooth(duration: 0.4), value: hides)
            }
        }
        .background {
            let art = model.player.current?.artwork ?? .none
            switch p.stageBackdrop {
            case .colors: Glow(artwork: art).opacity(p.glowAmount)
            case .moving: MovingGlow(artwork: art).opacity(min(1, p.glowAmount + 0.2))
            case .plain: EmptyView()
            }
        }
        .background { Backdrop() }.ignoresSafeArea()
        .onContinuousHover { if case .active = $0 { wake() } }.onAppear { wake() }
        .overlay(alignment: .topTrailing) {
            IconButton(symbol: "chevron.down", label: "Close now playing") { withAnimation(.smooth(duration: 0.4)) { model.isStageOpen = false } }
                .surface(.circle, interactive: true).keyboardShortcut(.cancelAction).padding(16).ignoresSafeArea().opacity(hides ? 0 : 1).animation(.smooth(duration: 0.4), value: hides)
        }
    }
    @ViewBuilder private func side(_ geo: GeometryProxy) -> some View {
        if let panel = model.stagePanel {
            Group { if panel == .lyrics { LyricsView(size: min(40, geo.size.width * 0.031), inset: geo.size.height * 0.28) } else { QueueView().overlay(alignment: .topTrailing) { SavedQueuesMenu() } } }
                .frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
        }
    }
    private func wake() {
        if !awake { awake = true }
        guard model.prefs.stageHides else { return }
        sleeping?.cancel(); sleeping = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { awake = false } }
    }
    /// Three pieces of glass: the buttons, the seek bar and everything else.
    var controls: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    ShuffleButton()
                    IconButton(symbol: "backward.fill", label: "Previous", size: 17) { model.engine.previous() }
                    PlayButton(isPlaying: model.player.isPlaying, size: 44) { model.playPause() }
                    IconButton(symbol: "forward.fill", label: "Next", size: 17) { model.engine.next() }
                    RepeatButton()
                }.padding(.horizontal, 14).frame(height: 68).surface(.capsule)
                HStack(spacing: 12) {
                    PositionLabel(player: model.player)
                    WaveScrubber(player: model.player, height: 30) { model.engine.seek(to: $0) }
                    EndLabel()
                    if model.prefs.showsQuality { QualityBadge(format: model.player.format) }
                }.padding(.horizontal, 20).frame(height: 68).surface(.capsule)
                HStack(spacing: 0) { ForEach(model.prefs.buttons.filter { $0 != .mini }, id: \.self) { PlayerButtonView(kind: $0, panel: model.stagePanel) } }.padding(.horizontal, 14).frame(height: 68).surface(.capsule)
            }
        }
    }
}
