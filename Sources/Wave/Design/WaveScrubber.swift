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
            WaveLine(clock: clock, held: drag, big: hovering || drag != nil, look: .init(still: reduceMotion || !model.prefs.animates, waves: model.prefs.waveHeight, thick: model.prefs.seekThickness, speed: model.prefs.seekSpeed, knob: model.prefs.seekKnob, rate: model.pace.wave, version: Look.current.version))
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
        .frame(height: height)
        .accessibilityElement().accessibilityLabel("Position")
        .accessibilityValue("\(clock.position(at: .now).clock) of \(clock.duration.clock)")
        .accessibilityAdjustableAction { onSeek(player.position(at: .now) + ($0 == .increment ? 10 : -10)) }
    }
}

/// Hands the whole animation to Core Animation, so Wave itself does no work while music plays.
private struct WaveLine: NSViewRepresentable {
    var clock: Player.Clock, held: Double?, big: Bool, look: Style
    struct Style: Equatable { var still = false, waves = 0.2, thick = 2.5, speed = 1.0, knob = true, rate: Float = 30, version = 0 }
    func makeNSView(context: Context) -> Line { Line() }
    func updateNSView(_ v: Line, context: Context) { v.show(clock, held, big, look) }

    final class Line: NSView {
        private let rail = CALayer(), clip = CALayer(), wave = CAShapeLayer(), knob = CALayer()
        private var clock = Player.Clock(), held: Double?, big = false, look = Style(), drawn = CGSize.zero, rippling = false
        private static let length = 2 * Double.pi / 0.17, edge = 5.0

        init() {
            super.init(frame: .zero)
            wantsLayer = true; layer?.masksToBounds = false
            clip.masksToBounds = true; clip.anchorPoint = .init(x: 0, y: 0.5); rail.anchorPoint = .init(x: 1, y: 0.5); rail.cornerRadius = 1.25
            style()
            wave.fillColor = nil; wave.lineCap = .round; wave.lineJoin = .round; wave.anchorPoint = .zero
            knob.bounds = .init(x: 0, y: 0, width: 8, height: 8); knob.cornerRadius = 4
            clip.addSublayer(wave); for l in [rail, clip, knob] { layer?.addSublayer(l) }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }
        override func layout() { super.layout(); if bounds.size != drawn { drawn = bounds.size; ripple(animated: false); place() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); wave.contentsScale = window?.backingScaleFactor ?? 2; paint(); ripple(animated: false); place() }

        private func style() { wave.lineWidth = look.thick; rail.cornerRadius = look.thick / 2; knob.isHidden = !look.knob }
        func show(_ c: Player.Clock, _ h: Double?, _ b: Bool, _ l: Style) {
            let restyled = l != look
            if restyled { let repaint = l.version != look.version; look = l; CATransaction.begin(); CATransaction.setDisableActions(true); style(); CATransaction.commit(); if repaint { paint() }; wave.removeAnimation(forKey: "roll") }
            let moved = c != clock || h != held || restyled, turned = c.isPlaying != clock.isPlaying || restyled
            if b != big { big = b; knob.transform = CATransform3DMakeScale(b ? 1.375 : 1, b ? 1.375 : 1, 1) }
            clock = c; held = h
            if turned { ripple(animated: true) }
            if moved { place() }
        }
        private func paint() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                CATransaction.begin(); CATransaction.setDisableActions(true)
                rail.backgroundColor = NSColor(Color.inkFaint).cgColor; wave.strokeColor = Look.current.accent.ns.cgColor; knob.backgroundColor = Look.current.accent.ns.cgColor
                CATransaction.commit()
            }
        }
        private func path(_ amplitude: Double) -> CGPath {
            let p = CGMutablePath(), mid = drawn.height / 2
            for x in stride(from: 0.0, through: drawn.width + Self.length, by: 2) { let pt = CGPoint(x: x, y: mid + sin(x * 0.17) * amplitude); if x == 0 { p.move(to: pt) } else { p.addLine(to: pt) } }
            return p
        }
        private func ripple(animated: Bool) {
            guard drawn.width > 0, window != nil else { return }
            let on = clock.isPlaying && !look.still && look.waves > 0, to = path(on ? drawn.height * look.waves : 0)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            if animated {
                let a = CABasicAnimation(keyPath: "path"); a.fromValue = wave.presentation()?.path ?? wave.path; a.toValue = to; a.duration = 0.45; a.timingFunction = .init(name: .easeInEaseOut)
                wave.add(a, forKey: "size")
            }
            wave.path = to
            if on, look.rate > 0, wave.animation(forKey: "roll") == nil {
                let a = CABasicAnimation(keyPath: "position.x"); a.fromValue = -Self.length; a.toValue = 0; a.duration = 2 * .pi / 3.6 / look.speed; a.repeatCount = .infinity
                a.preferredFrameRateRange = .init(minimum: 15, maximum: look.rate, preferred: look.rate); wave.add(a, forKey: "roll")
            }
            CATransaction.commit()
            rippling = on
            if !on { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in if let self, !self.rippling { self.wave.removeAnimation(forKey: "roll") } } }
        }
        /// Puts everything where the song is now and sets it moving toward the end.
        private func place() {
            guard drawn.width > 20 else { return }
            let now = Date.now, d = max(clock.duration, 0.01), at = clock.position(at: now), wait = max(0, clock.date.timeIntervalSince(now))
            let p = min(max(held ?? at / d, 0), 1), span = drawn.width - 10, mid = drawn.height / 2, h = drawn.height
            let moves = held == nil && clock.isPlaying && wait < 5 && at < d
            func x(_ p: Double) -> Double { Self.edge + span * p }
            func room(_ p: Double) -> Double { max(0, drawn.width - 2 - x(p) - 9) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            clip.position = .init(x: Self.edge, y: mid); clip.bounds = .init(x: 0, y: 0, width: x(p) - Self.edge, height: h)
            rail.position = .init(x: drawn.width - 2, y: mid); rail.bounds = .init(x: 0, y: 0, width: room(p), height: look.thick)
            knob.position = .init(x: x(p), y: mid)
            for (l, key, to) in [(clip, "bounds.size.width", span), (rail, "bounds.size.width", 0), (knob, "position.x", x(1))] {
                guard moves else { l.removeAnimation(forKey: "go"); continue }
                let a = CABasicAnimation(keyPath: key); a.toValue = to; a.duration = d - at; a.fillMode = .forwards; a.isRemovedOnCompletion = false
                a.preferredFrameRateRange = .init(minimum: 2, maximum: 8, preferred: 4); l.add(a, forKey: "go")
            }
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
