import AppKit
import SwiftUI
import WaveCore

/// Everything Wave shows outside its own window: floating lyrics, the song card and ambient mode.
@MainActor
final class Overlays {
    private unowned let model: AppModel
    private var lyrics: NSPanel?, card: NSPanel?, ambient: NSWindow?
    private var hiding: Task<Void, Never>?, lastSong: String?, awake: (any NSObjectProtocol)?
    init(model: AppModel) { self.model = model }

    /// A window with no frame that never takes the keyboard and follows you to every desktop.
    private func panel(_ size: NSSize, _ view: some View) -> NSPanel {
        let p = NSPanel(contentRect: .init(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isFloatingPanel = true; p.level = .statusBar; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.backgroundColor = .clear; p.isOpaque = false; p.hasShadow = false; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.animationBehavior = .none
        let h = NSHostingView(rootView: view.environment(model).foregroundStyle(Color.ink).tint(Color.accent)); h.sizingOptions = []
        p.contentView = h; return p
    }

    // MARK: Floating lyrics
    func showLyrics(_ on: Bool, locked: Bool) {
        guard on else { lyrics?.orderOut(nil); lyrics = nil; return }
        if lyrics == nil {
            let p = panel(.init(width: 900, height: 170), FloatingLyrics())
            p.title = "Floating Lyrics"
            if let s = NSScreen.main?.visibleFrame { p.setFrameOrigin(.init(x: s.midX - 450, y: s.minY + 40)) }
            if !model.isSample { p.setFrameAutosaveName("floatingLyrics") }
            p.orderFrontRegardless(); lyrics = p
        }
        lyrics?.ignoresMouseEvents = locked
    }

    // MARK: Song card
    func songChanged() {
        let id = model.player.current?.id, first = lastSong == nil
        guard id != lastSong, model.player.isPlaying, let t = model.player.current, !t.title.isEmpty else { return }
        lastSong = id
        if model.prefs.songPopup, !first, !NSApp.isActive, ambient == nil { showCard() }
    }
    func showCard() {
        let p = card ?? panel(.init(width: 380, height: 110), SongCard { [weak self] in self?.hideCard(); self?.model.showWave() }); card = p
        p.title = "Now Playing"
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let s = screen?.visibleFrame else { return }
        let at = model.prefs.popupCorner, left = at == .topLeft || at == .bottomLeft, low = at == .bottomLeft || at == .bottomRight
        let to = NSPoint(x: left ? s.minX : s.maxX - 380, y: low ? s.minY : s.maxY - 110)
        if !p.isVisible { p.setFrameOrigin(.init(x: to.x + (left ? -24 : 24), y: to.y)); p.alphaValue = 0 }
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.3; c.timingFunction = .init(name: .easeOut); p.animator().alphaValue = 1; p.animator().setFrame(.init(origin: to, size: p.frame.size), display: true) }
        hiding?.cancel()
        hiding = Task { try? await Task.sleep(for: .seconds(model.prefs.popupSeconds)); if !Task.isCancelled { hideCard() } }
    }
    private func hideCard() {
        hiding?.cancel(); guard let p = card else { return }; card = nil
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.3; p.animator().alphaValue = 0 } completionHandler: { MainActor.assumeIsolated { p.orderOut(nil) } }
    }

    // MARK: Ambient mode
    func toggleAmbient() { ambient == nil ? openAmbient() : closeAmbient() }
    private func openAmbient() {
        // The display Wave isn't on, when there is one.
        let own = NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.contains("main") == true }?.screen ?? NSScreen.main
        guard let screen = NSScreen.screens.first(where: { $0 != own }) ?? own else { return }
        let w = AmbientWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.title = "Ambient"; w.level = .statusBar; w.collectionBehavior = [.fullScreenAuxiliary, .stationary]; w.backgroundColor = .black; w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .darkAqua)
        w.close = { [weak self] in self?.closeAmbient() }
        let h = NSHostingView(rootView: AmbientView().environment(model).environment(\.colorScheme, .dark).foregroundStyle(Color.ink).tint(Color.accent)); h.sizingOptions = []
        w.contentView = h; w.setFrame(screen.frame, display: true); w.makeKeyAndOrderFront(nil)
        ambient = w; model.isAmbientOpen = true
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Ambient mode is showing")
    }
    func closeAmbient() { ambient?.orderOut(nil); ambient = nil; model.isAmbientOpen = false; if let awake { ProcessInfo.processInfo.endActivity(awake) }; awake = nil }
}
private final class AmbientWindow: NSWindow {
    var close: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { close() } else { super.keyDown(with: e) } }
}

/// The line being sung, over every other window. Drag it anywhere.
struct FloatingLyrics: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    var body: some View {
        let size = 26 * model.prefs.floatingScale
        LiveLyric { line, next, sings in
            VStack(spacing: size * 0.22) {
                if let line, !line.text.isEmpty {
                    SungLine(line: line, sings: sings, size: size).id(line.id).transition(.opacity)
                    if model.prefs.floatingNext, let next, !next.text.isEmpty { Text(next.text).font(.face(size: size * 0.55, weight: .semibold)).foregroundStyle(Color.inkSoft) }
                } else if let t = model.player.current {
                    Text(t.title).font(.face(size: size * 0.8, weight: .bold))
                    Text(model.lyrics?.isSynced == true ? next?.text ?? t.artist : t.artist).font(.face(size: size * 0.55, weight: .semibold)).foregroundStyle(Color.inkSoft)
                } else { Text("Nothing playing").font(.face(size: size * 0.7, weight: .semibold)).foregroundStyle(Color.inkSoft) }
            }
            .lineLimit(1).minimumScaleFactor(0.45).multilineTextAlignment(.center).animation(.smooth(duration: 0.25), value: line?.id)
        }
        .padding(.horizontal, 30).padding(.vertical, 14).modifier(Backing(kind: model.prefs.floatingBacking))
        .overlay(alignment: .topTrailing) {
            if hovering {
                HStack(spacing: 0) {
                    IconButton(symbol: "textformat.size.smaller", label: "Smaller", size: 11) { model.prefs.floatingScale = max(0.7, model.prefs.floatingScale - 0.1) }
                    IconButton(symbol: "textformat.size.larger", label: "Larger", size: 11) { model.prefs.floatingScale = min(1.8, model.prefs.floatingScale + 0.1) }
                    IconButton(symbol: "lock.open", label: "Lock, so clicks pass through", size: 11) { model.prefs.floatingLocked = true }
                    IconButton(symbol: "xmark", label: "Close", size: 11) { model.prefs.floatingLyrics = false }
                }.surface(.capsule, heavy: true).offset(x: 6, y: -20)
            }
        }
        .gesture(WindowDragGesture()).allowsWindowActivationEvents(true).onHover { hovering = $0 }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

private struct Backing: ViewModifier {
    var kind: Preferences.Backing
    func body(content: Content) -> some View {
        switch kind {
        case .glass: content.surface(.rect(cornerRadius: 24, style: .continuous), heavy: true)
        case .solid: content.background(Color.canvas, in: .rect(cornerRadius: 24, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.hairline))
        case .none: content.shadow(color: Color.canvas.opacity(0.9), radius: 3).contentShape(.rect)
        }
    }
}
private struct SongCard: View {
    @Environment(AppModel.self) private var model
    var open: () -> Void
    var body: some View {
        if let t = model.player.current {
            Button(action: open) {
                HStack(spacing: 13) {
                    ArtworkView(artwork: t.artwork, radius: 9, size: .small).frame(width: 56)
                    VStack(alignment: .leading, spacing: 2) { Text(t.title).font(.ui(size: 14, weight: .semibold)); Text(t.artist).font(.ui(size: 12)).foregroundStyle(Color.inkSoft) }.lineLimit(1)
                    Spacer(minLength: 0)
                }.padding(11).frame(width: 330).contentShape(.rect).surface(.rect(cornerRadius: 20, style: .continuous), heavy: true)
            }.buttonStyle(.plain).accessibilityLabel("Now playing \(t.title) by \(t.artist). Open Wave").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct AmbientView: View {
    @Environment(AppModel.self) private var model
    @State private var moved = false
    @State private var drift = CGSize.zero
    @State private var hide: Task<Void, Never>?
    var body: some View {
        @Bindable var model = model
        GeometryReader { geo in
            let u = min(geo.size.width / 16, geo.size.height / 9) * model.prefs.ambientScale
            ZStack {
                MovingGlow(artwork: model.player.current?.artwork ?? .none, moves: model.prefs.ambientMoves)
                HStack(alignment: .center, spacing: u * 0.8) {
                    if let t = model.player.current {
                        if model.prefs.ambientCover { ArtworkView(artwork: t.artwork, radius: 20, size: .large).frame(width: u * 4.6).shadow(color: .black.opacity(0.4), radius: 40, y: 20) }
                        VStack(alignment: .leading, spacing: u * 0.12) {
                            if model.prefs.ambientClock { clock(u).padding(.bottom, u * 0.35) }
                            Text(t.title).font(.face(size: u * 0.5, weight: .bold)).lineLimit(2)
                            Text(t.artist).font(.face(size: u * 0.3, weight: .medium)).opacity(0.7).lineLimit(1)
                            if model.prefs.ambientLyrics {
                                LiveLyric { line, _, sings in
                                    ZStack(alignment: .leading) { if let line, !line.text.isEmpty { SungLine(line: line, sings: sings, size: u * 0.4).id(line.id).transition(.opacity) } }
                                        .frame(maxWidth: .infinity, minHeight: u * 1.1, alignment: .topLeading).animation(.smooth(duration: 0.4), value: line?.id)
                                }.padding(.top, u * 0.4)
                            }
                        }.frame(width: u * 7, alignment: .leading)
                    } else { clock(u * 1.4) }
                }.offset(drift)
            }.frame(width: geo.size.width, height: geo.size.height)
        }
        .overlay(alignment: .topTrailing) {
            if moved {
                HStack(spacing: 4) {
                    Toggle("Clock", isOn: $model.prefs.ambientClock); Toggle("Lyrics", isOn: $model.prefs.ambientLyrics)
                    IconButton(symbol: "backward.fill", label: "Previous") { model.engine.previous() }; PlayButton(isPlaying: model.player.isPlaying) { model.playPause() }; IconButton(symbol: "forward.fill", label: "Next") { model.engine.next() }
                    IconButton(symbol: "xmark", label: "Close ambient mode") { model.overlays.closeAmbient() }
                }.toggleStyle(.button).buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 8).surface(.capsule, heavy: true).padding(28).transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .onContinuousHover { if case .active = $0 { reveal() } }.onAppear { reveal() }
        .task { // Moves everything a little now and then, so nothing burns into the screen.
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)); withAnimation(.easeInOut(duration: 8)) { drift = .init(width: .random(in: -24...24), height: .random(in: -24...24)) } }
        }
    }
    private func clock(_ u: CGFloat) -> some View {
        TimelineView(.everyMinute) { t in Text(time(t.date)).font(.face(size: u * 1.7, weight: .thin)).monospacedDigit().tracking(-u * 0.04) }
    }
    private func time(_ d: Date) -> String {
        let f = Date.FormatStyle.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()
        return switch model.prefs.clockStyle { case .system: d.formatted(f); case .twelve: d.formatted(f.locale(.init(identifier: "en_US"))); case .day: d.formatted(f.locale(.init(identifier: "en_GB"))) }
    }
    private func reveal() {
        if !moved { withAnimation(.smooth(duration: 0.25)) { moved = true } }
        hide?.cancel(); hide = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { withAnimation(.smooth(duration: 0.6)) { moved = false }; NSCursor.setHiddenUntilMouseMoves(true) } }
    }
}

/// A cover's colors, slowly turning over each other. Core Animation does all of it.
struct MovingGlow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var artwork: Artwork, moves = true
    @State private var soft: SoftImage?
    var body: some View {
        ZStack { Color.canvas; Turning(image: soft?.image, still: reduceMotion || !moves || !model.prefs.animates || !model.pace.moves); Color.canvas.opacity(0.25 + 0.45 * (soft?.brightness ?? 0)) }
            .task(id: artwork) { if let s = await SoftImage.load(artwork) { soft = s } }.accessibilityHidden(true)
    }
    private struct Turning: NSViewRepresentable {
        var image: CGImage?, still: Bool
        func makeNSView(context: Context) -> Layers { Layers() }
        func updateNSView(_ v: Layers, context: Context) { v.show(image, still) }
    }
    private final class Layers: NSView {
        private let all = (0..<3).map { _ in CALayer() }, masks = (0..<3).map { _ in CAGradientLayer() }
        private var shown: CGImage?, still = false
        init() {
            super.init(frame: .zero); wantsLayer = true; layer?.masksToBounds = true
            for (n, l) in all.enumerated() {
                l.contentsGravity = .resizeAspectFill; layer?.addSublayer(l)
                guard n > 0 else { continue }
                let m = masks[n]; m.type = .radial; m.colors = [NSColor.black.cgColor, NSColor.clear.cgColor]; m.startPoint = .init(x: 0.5, y: 0.5); m.endPoint = .init(x: 1, y: 1); l.mask = m; l.opacity = 0.85
            }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true)
            let d = hypot(bounds.width, bounds.height)
            for (n, l) in all.enumerated() {
                let side = d * [1.05, 0.95, 0.8][n], at = [CGPoint(x: 0.5, y: 0.5), .init(x: 0.2, y: 0.7), .init(x: 0.85, y: 0.25)][n]
                l.bounds = .init(x: 0, y: 0, width: side, height: side); l.position = .init(x: bounds.width * at.x, y: bounds.height * at.y); masks[n].frame = l.bounds
            }
            CATransaction.commit(); turn()
        }
        func show(_ i: CGImage?, _ s: Bool) {
            if s != still { still = s; turn() }
            guard i !== shown else { return }; let first = shown == nil; shown = i
            for l in all { if !first { let f = CATransition(); f.type = .fade; f.duration = 2; l.add(f, forKey: "fade") }; l.contents = i }
        }
        private lazy var ticker = Ticker(self) { [weak self] in self?.turn() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); ticker.moved() }
        private func turn() {
            ticker.rate = still ? 0 : 24
            CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
            for (n, l) in all.enumerated() {
                let gone = still ? 0 : CACurrentMediaTime() / [120, 75, 95][n]
                l.setAffineTransform(.init(rotationAngle: Double(n) * 2.1 + [1.0, -1, 1][n] * 2 * .pi * gone.truncatingRemainder(dividingBy: 1)))
            }
        }
    }
}

// MARK: Menu bar
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        switch model.prefs.menuBarText {
        case .none: Image(systemName: "waveform").accessibilityLabel("Wave")
        case .song: HStack { Image(systemName: "waveform"); if let t = model.player.current { Text(short("\(t.title) – \(t.artist)")) } }
        case .lyric: LiveLyric { line, _, _ in HStack { Image(systemName: "waveform"); if let line, !line.text.isEmpty, model.player.isPlaying { Text(short(line.text)) } else if let t = model.player.current { Text(short(t.title)) } } }
        }
    }
    private func short(_ s: String) -> String { s.count > 42 ? s.prefix(41) + "…" : s }
}
struct MenuBarPlayer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        VStack(spacing: 14) {
            if let t = model.player.current {
                HStack(spacing: 13) {
                    ArtworkView(artwork: t.artwork, radius: 9, size: .card).frame(width: 68)
                    VStack(alignment: .leading, spacing: 2) { Text(t.title).font(.ui(size: 14, weight: .semibold)).lineLimit(2); Text(t.artist).font(.ui(size: 12)).foregroundStyle(Color.inkSoft).lineLimit(1) }
                    Spacer(minLength: 0)
                    IconButton(symbol: model.player.isLiked ? "heart.fill" : "heart", label: model.player.isLiked ? "Unlike" : "Like") { model.engine.toggleLike() }
                }
                if model.lyrics?.isSynced == true {
                    LiveLyric { line, next, sings in
                        ZStack { if let line, !line.text.isEmpty { SungLine(line: line, sings: sings, size: 16).id(line.id).transition(.opacity) } else { Text(next?.text ?? "").font(.ui(size: 16, weight: .bold)).foregroundStyle(Color.inkFaint) } }
                            .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 42).animation(.smooth(duration: 0.25), value: line?.id)
                    }
                }
                HStack(spacing: 10) { PositionLabel(player: model.player); WaveScrubber(player: model.player) { model.engine.seek(to: $0) }; EndLabel() }
                HStack(spacing: 14) {
                    ShuffleButton()
                    IconButton(symbol: "backward.fill", label: "Previous", size: 17) { model.engine.previous() }
                    PlayButton(isPlaying: model.player.isPlaying, size: 44) { model.playPause() }
                    IconButton(symbol: "forward.fill", label: "Next", size: 17) { model.engine.next() }
                    RepeatButton()
                }
            } else { Text("Nothing playing").font(.ui(size: 13)).foregroundStyle(Color.inkSoft).padding(.vertical, 24) }
            HStack(spacing: 2) {
                Button("Open Wave") { model.showWave() }.buttonStyle(GlassButtonStyle(height: 28))
                Spacer()
                SleepControl()
                IconButton(symbol: "captions.bubble", label: "Floating lyrics", size: 13, isOn: model.prefs.floatingLyrics) { model.prefs.floatingLyrics.toggle() }
                IconButton(symbol: "sparkles.tv", label: "Ambient mode", size: 13, isOn: model.isAmbientOpen) { model.overlays.toggleAmbient() }
                IconButton(symbol: "gearshape", label: "Settings", size: 13) { NSApp.activate(); openSettings() }
                IconButton(symbol: "power", label: "Quit Wave", size: 13) { NSApp.terminate(nil) }
            }
        }
        .padding(16).frame(width: 330).foregroundStyle(Color.ink).tint(Color.accent).environment(\.cornerScale, model.prefs.cornerScale)
        .background { if model.prefs.glowAmount > 0.01, let a = model.player.current?.artwork { Glow(artwork: a).opacity(model.prefs.glowAmount * 0.5) } }
    }
}
