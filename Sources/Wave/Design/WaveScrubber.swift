import SwiftUI
import WaveCore

/// The seek bar: a line that ripples while music plays and settles flat when it stops.
struct WaveScrubber: View {
    var player: Player
    var height: CGFloat = 22
    var onSeek: (TimeInterval) -> Void
    @Environment(AppModel.self) private var model
    @State private var drag: Double?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let clock = player.clock
        GeometryReader { geo in
            WaveLine(shape: model.prefs.seekBar == .waveform ? model.waveforms.shown : nil, clock: clock, held: drag, big: hovering || drag != nil, look: .init(still: reduceMotion || !model.prefs.animates, waves: model.prefs.waveHeight, thick: model.prefs.seekThickness, speed: model.prefs.seekSpeed, knob: model.prefs.seekKnob, rate: model.pace.wave, version: Look.current.version))
                .contentShape(.rect).onHover { hovering = $0 }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag = min(max(0, ($0.location.x - 5) / max(1, geo.size.width - 10)), 1) }
                    .onEnded { _ in if let drag { onSeek(drag * clock.duration) }; drag = nil })
                .overlay(alignment: .topLeading) {
                    if let drag {
                        Text((drag * clock.duration).clock).font(.ui(size: 11, weight: .medium)).monospacedDigit()
                            .padding(.horizontal, 7).padding(.vertical, 3).surface(.capsule, heavy: true)
                            .fixedSize().offset(x: drag * geo.size.width - 18, y: -26)
                    }
                }
        }
        .frame(height: model.prefs.seekBar == .waveform ? height * 1.4 : height)
        .accessibilityElement().accessibilityLabel("Position")
        .accessibilityValue("\(clock.position(at: .now).clock) of \(clock.duration.clock)")
        .accessibilityAdjustableAction { onSeek(player.position(at: .now) + ($0 == .increment ? 10 : -10)) }
    }
}

/// Plain layers, nudged along by a `Ticker` while music plays.
private struct WaveLine: NSViewRepresentable {
    /// The song's own waveform, drawn as bars instead of the line.
    var shape: Waveform?
    var clock: Player.Clock, held: Double?, big: Bool, look: Style
    struct Style: Equatable { var still = false, waves = 0.2, thick = 2.5, speed = 1.0, knob = true, rate: Float = 30, version = 0 }
    func makeNSView(context: Context) -> Line { Line() }
    func updateNSView(_ v: Line, context: Context) { v.show(shape, clock, held, big, look) }

    final class Line: NSView {
        private let rail = CALayer(), clip = CALayer(), wave = CAShapeLayer(), knob = CALayer()
        private let ahead = CALayer(), rest = CAShapeLayer() // The bars still to come.
        private var shape: Waveform?
        private var clock = Player.Clock(), held: Double?, big = false, look = Style(), drawn = CGSize.zero, rippling = false
        private lazy var ticker = Ticker(self) { [weak self] in self?.place() }
        private static let length = 2 * Double.pi / 0.17, edge = 5.0

        init() {
            super.init(frame: .zero)
            wantsLayer = true; layer?.masksToBounds = false
            clip.masksToBounds = true; clip.anchorPoint = .init(x: 0, y: 0.5); rail.anchorPoint = .init(x: 1, y: 0.5); rail.cornerRadius = 1.25
            style()
            for w in [wave, rest] { w.fillColor = nil; w.lineCap = .round; w.lineJoin = .round; w.anchorPoint = .zero }
            ahead.masksToBounds = true; ahead.anchorPoint = .init(x: 0, y: 0.5); ahead.addSublayer(rest)
            knob.bounds = .init(x: 0, y: 0, width: 8, height: 8); knob.cornerRadius = 4
            clip.addSublayer(wave); for l in [rail, ahead, clip, knob] { layer?.addSublayer(l) }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
        override func layout() { super.layout(); if bounds.size != drawn { drawn = bounds.size; ripple(animated: false); place() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); for w in [wave, rest] { w.contentsScale = window?.backingScaleFactor ?? 2 }; paint(); ripple(animated: false); place(); ticker.moved() }

        private func style() { wave.lineWidth = look.thick; rail.cornerRadius = look.thick / 2; rest.lineWidth = look.thick; knob.isHidden = !look.knob || shape != nil; rail.isHidden = shape != nil; ahead.isHidden = shape == nil }
        func show(_ s: Waveform?, _ c: Player.Clock, _ h: Double?, _ b: Bool, _ l: Style) {
            let reshaped = s != shape, switched = (s == nil) != (shape == nil); shape = s
            let restyled = l != look || switched
            if restyled { let repaint = l.version != look.version; look = l; CATransaction.begin(); CATransaction.setDisableActions(true); style(); CATransaction.commit(); if repaint { paint() } }
            let moved = c != clock || h != held || restyled, turned = c.isPlaying != clock.isPlaying || restyled
            if b != big { big = b; knob.transform = CATransform3DMakeScale(b ? 1.375 : 1, b ? 1.375 : 1, 1) }
            clock = c; held = h
            if turned || reshaped { ripple(animated: !switched) }
            if moved { place() }
        }
        private func paint() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                CATransaction.begin(); CATransaction.setDisableActions(true)
                rail.backgroundColor = NSColor(Color.inkFaint).cgColor; wave.strokeColor = Look.current.accent.ns.cgColor; knob.backgroundColor = Look.current.accent.ns.cgColor; rest.strokeColor = NSColor(Color.ink.opacity(0.3)).cgColor
                CATransaction.commit()
            }
        }
        private func path(_ amplitude: Double) -> CGPath {
            let p = CGMutablePath(), mid = drawn.height / 2
            for x in stride(from: 0.0, through: drawn.width + Self.length, by: 2) { let pt = CGPoint(x: x, y: mid + sin(x * 0.17) * amplitude); if x == 0 { p.move(to: pt) } else { p.addLine(to: pt) } }
            return p
        }
        private func bars(_ s: Waveform) -> CGPath {
            let p = CGMutablePath(), mid = drawn.height / 2, span = drawn.width - 10, n = max(1, Int(span / (look.thick + 2))), step = span / Double(n), tall = max(0, drawn.height - look.thick - 1)
            for (i, h) in s.bars(n).enumerated() { let x = (Double(i) + 0.5) * step, half = max(0.05, (h ?? 0) * tall / 2); p.move(to: .init(x: x, y: mid - half)); p.addLine(to: .init(x: x, y: mid + half)) }
            return p
        }
        private func ripple(animated: Bool) {
            guard drawn.width > 0, window != nil else { return }
            if let shape {
                let to = bars(shape); rippling = false
                CATransaction.begin(); CATransaction.setDisableActions(true); wave.position.x = 0
                for w in [wave, rest] {
                    w.removeAnimation(forKey: "size")
                    if animated, !look.still, w.path != to { let a = CABasicAnimation(keyPath: "path"); a.fromValue = w.presentation()?.path ?? w.path; a.toValue = to; a.duration = 0.35; a.timingFunction = .init(name: .easeOut); w.add(a, forKey: "size") }
                    w.path = to
                }
                CATransaction.commit(); return
            }
            let on = clock.isPlaying && !look.still && look.waves > 0, to = path(on ? drawn.height * look.waves : 0)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            if animated {
                let a = CABasicAnimation(keyPath: "path"); a.fromValue = wave.presentation()?.path ?? wave.path; a.toValue = to; a.duration = 0.45; a.timingFunction = .init(name: .easeInEaseOut)
                wave.add(a, forKey: "size")
            }
            wave.path = to
            CATransaction.commit()
            rippling = on
        }
        /// Puts everything where the song is now.
        private func place() {
            guard drawn.width > 20 else { return }
            let d = max(clock.duration, 0.01), at = clock.position(at: .now)
            let p = min(max(held ?? at / d, 0), 1), span = drawn.width - 10, mid = drawn.height / 2, h = drawn.height
            // Without a ripple, only the slow crawl toward the end is left.
            ticker.rate = !clock.isPlaying || at >= d ? 0 : rippling && look.rate > 0 ? Double(look.rate) : 4
            func x(_ p: Double) -> Double { Self.edge + span * p }
            func room(_ p: Double) -> Double { max(0, drawn.width - 2 - x(p) - 9) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            clip.position = .init(x: Self.edge, y: mid); clip.bounds = .init(x: 0, y: 0, width: x(p) - Self.edge, height: h)
            rail.position = .init(x: drawn.width - 2, y: mid); rail.bounds = .init(x: 0, y: 0, width: room(p), height: look.thick)
            knob.position = .init(x: x(p), y: mid)
            // The same bars, starting where the played ones stop.
            if shape != nil { ahead.position = .init(x: x(p), y: mid); ahead.bounds = .init(x: x(p) - Self.edge, y: 0, width: max(0, Self.edge + span - x(p)), height: h) }
            if rippling, look.rate > 0 { let turn = 2 * .pi / 3.6 / look.speed; wave.position.x = Self.length * ((CACurrentMediaTime() / turn).truncatingRemainder(dividingBy: 1) - 1) }
            CATransaction.commit()
        }
    }
}

struct PositionLabel: View {
    var player: Player
    /// Counts down to the end instead.
    var isRemaining = false
    @State private var shown = 0
    var body: some View {
        Text(isRemaining ? "-" + max(0, player.duration - TimeInterval(shown)).clock : TimeInterval(shown).clock).font(.ui(size: 11)).monospacedDigit().foregroundStyle(Color.inkSoft).frame(minWidth: 30, alignment: isRemaining ? .leading : .trailing)
            .task(id: player.clock) {
                // Wakes once a second, right as the number changes.
                while !Task.isCancelled {
                    let now = player.position(at: .now); if shown != Int(now) { shown = Int(now) }
                    guard player.isPlaying else { return }
                    try? await Task.sleep(for: .seconds(1 - now.truncatingRemainder(dividingBy: 1) + 0.01))
                }
            }.accessibilityHidden(true)
    }
}
