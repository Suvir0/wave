import AppKit
import SwiftUI
import WaveCore

/// Fills words in as they're sung. Each line is set up once, and then a `Ticker` only moves its time along.
struct SungLayers: NSViewRepresentable {
    struct Word: Equatable { var text: String, start: Double, end: Double, rect: CGRect, base: CGPoint }
    struct Content: Equatable { var words: [Word], font: NSFont, tracking: CGFloat, dim: Double, lift: CGFloat, rate: Float, look: Int, accent: Bool }
    var content: Content, clock: Player.Clock, offset: Double
    func makeNSView(context: Context) -> Board { Board() }
    func updateNSView(_ v: Board, context: Context) { v.show(content, clock, offset) }

    final class Board: NSView {
        private var content: Content?, clock: Player.Clock?, offset = 0.0
        private let root = CALayer()
        private lazy var ticker = Ticker(self) { [weak self] in self?.sync() }
        /// Core Animation reads a start of zero as "now", so songs begin a little later than that.
        private static let zero = 1000.0
        init() { super.init(frame: .zero); wantsLayer = true; layer?.masksToBounds = false; layer?.addSublayer(root); root.anchorPoint = .zero }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); if bounds.size != root.bounds.size { build() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { build() }; ticker.moved() }
        override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); build() }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); build() }

        func show(_ c: Content, _ k: Player.Clock, _ o: Double) {
            let new = c != content, moved = k != clock || o != offset
            content = c; clock = k; offset = o
            if new { build() } else if moved { sync() }
        }
        /// Inside `root`, time is the song's own time. It stands still between ticks.
        private func sync() {
            guard let clock, let content else { return }
            let now = clock.heard(at: .now) + offset, waits = content.words.first.map { now < $0.start - 0.1 } ?? true, over = content.words.last.map { now > $0.end } ?? true
            ticker.rate = !clock.isPlaying || over ? 0 : waits ? 15 : Double(content.rate)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            root.speed = 0; root.timeOffset = now + Self.zero
            CATransaction.commit()
        }
        private func build() {
            guard let c = content, window != nil, bounds.width > 0 else { return }
            let scale = window?.backingScaleFactor ?? 2, high = bounds.height
            CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit(); sync() }
            root.frame = bounds; root.sublayers = nil
            var ink = NSColor.white.cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance { ink = (c.accent ? Look.current.accent : Look.current.colors.ink).ns.cgColor }
            for w in c.words {
                guard let made = Self.draw(w, c, ink, scale) else { continue }
                let box = CALayer(), dim = CALayer(), lit = CALayer(), size = made.size
                // Layers here count up from the bottom.
                box.frame = .init(x: made.origin.x, y: high - made.origin.y - size.height, width: size.width, height: size.height)
                for l in [dim, lit] { l.frame = .init(origin: .zero, size: size); l.contents = made.image; l.contentsScale = scale; box.addSublayer(l) }
                dim.opacity = Float(c.dim)
                let length = max(0.02, w.end - w.start), at = w.start + Self.zero
                func add(_ l: CALayer, _ key: String, _ from: Double, _ to: Double, _ ease: CAMediaTimingFunction) {
                    let a = CABasicAnimation(keyPath: key); a.fromValue = from; a.toValue = to; a.beginTime = at; a.duration = length; a.timingFunction = ease
                    a.fillMode = .both; a.isRemovedOnCompletion = false; l.add(a, forKey: key)
                }
                // A soft edge a few letters wide moves across the word.
                let edge = min(w.rect.height * 0.45, max(w.rect.width, 1)), mask = CAGradientLayer(), wide = size.width + edge
                mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]; mask.locations = [0, NSNumber(value: size.width / wide), 1]
                mask.startPoint = .init(x: 0, y: 0.5); mask.endPoint = .init(x: 1, y: 0.5); mask.anchorPoint = .zero
                mask.bounds = .init(x: 0, y: 0, width: wide, height: size.height); mask.position = .init(x: -wide, y: 0); lit.mask = mask
                add(mask, "position.x", -wide, 0, .init(name: .linear))
                if c.lift > 0 { add(box, "transform.translation.y", 0, c.lift, .init(controlPoints: 0.33, 1, 0.68, 1)) }
                root.addSublayer(box)
            }
        }
        private static func draw(_ w: Word, _ c: Content, _ ink: CGColor, _ scale: CGFloat) -> (image: CGImage, origin: CGPoint, size: CGSize)? {
            func line(_ f: NSFont, _ track: CGFloat) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: w.text, attributes: [.font: f, .tracking: track, NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink])) }
            var l = line(c.font, c.tracking); let natural = CTLineGetTypographicBounds(l, nil, nil, nil)
            // SwiftUI may have shrunk the text to fit.
            if natural > 0, w.rect.width / natural < 0.97 { let k = w.rect.width / natural; l = line(NSFont(descriptor: c.font.fontDescriptor, size: c.font.pointSize * k) ?? c.font, c.tracking * k) }
            let pad = ceil(w.rect.height * 0.25), size = CGSize(width: ceil(w.rect.width + pad * 2), height: ceil(w.rect.height + pad * 2))
            // Whole pixels, so letters land exactly where SwiftUI put them.
            let origin = CGPoint(x: ((w.rect.minX - pad) * scale).rounded(.down) / scale, y: ((w.rect.minY - pad) * scale).rounded(.down) / scale)
            guard size.width < 8000, let g = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            g.scaleBy(x: scale, y: scale); g.setAllowsFontSmoothing(false); g.textPosition = .init(x: w.base.x - origin.x, y: size.height - (w.base.y - origin.y)); CTLineDraw(l, g)
            return g.makeImage().map { ($0, origin, size) }
        }
    }
}

/// Tells whether its window can be seen, so nothing is worked out for a covered or closed one.
struct SeenReader: NSViewRepresentable {
    @Binding var isSeen: Bool
    func makeNSView(context: Context) -> Eye { Eye() }
    func updateNSView(_ v: Eye, context: Context) { v.tell = { if isSeen != $0 { isSeen = $0 } } }
    final class Eye: NSView {
        var tell: (Bool) -> Void = { _ in }
        private var watching: NSObjectProtocol?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let watching { NotificationCenter.default.removeObserver(watching) }; watching = nil
            guard let window else { return }
            watching = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
            DispatchQueue.main.async { [weak self] in self?.look() }
        }
        private func look() { if let window { tell(window.occlusionState.contains(.visible)) } }
    }
}
