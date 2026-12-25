import AppKit

/// Makes a mouse wheel scroll smoothly. A wheel sends separate clicks and macOS jumps the page at each one,
/// so this turns every click into a short glide, sent on as the kind of events a trackpad makes. Trackpads are left alone.
/// Many mice report fine steps marked "precise", as trackpads do. What gives a wheel away is that it never says a gesture began.
@MainActor
final class WheelGlide: NSObject {
    static let shared = WheelGlide()
    private var monitor: Any?
    private var link: CADisplayLink?
    private weak var view: NSScrollView?
    private var sideways = false, left = 0.0, owed = 0.0, last = 0.0, began = false
    var isOn = true
    /// How far one step of the wheel goes. macOS sends bigger steps when the wheel spins faster.
    var step = 40.0
    private static let ease = 0.075

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            MainActor.assumeIsolated { self?.take(e) ?? false } ? nil : e
        }
    }
    /// Returns whether the click was handled here.
    func take(_ e: NSEvent) -> Bool {
        guard isOn, e.phase.isEmpty, e.momentumPhase.isEmpty, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return false }
        let side = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY), lines = side ? e.scrollingDeltaX : e.scrollingDeltaY
        guard lines != 0 else { return link != nil }
        guard let target = Self.scroller(under: e, sideways: side) else { return false }
        if target !== view || side != sideways { stop(); view = target; sideways = side }
        // Fine steps are already in points. Coarse ones count lines.
        let push = e.hasPreciseScrollingDeltas ? lines * step / 40 : (lines < 0 ? -1 : 1) * max(1, abs(lines)) * step
        if push * left < 0 { left = 0; owed = 0 } // Turning back takes effect at once.
        left = min(max(left + push, -4000), 4000)
        if link == nil { last = 0; link = target.displayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common) }
        return true
    }
    /// The innermost view under the pointer that has somewhere to go in that direction.
    private static func scroller(under e: NSEvent, sideways: Bool) -> NSScrollView? {
        guard let root = e.window?.contentView else { return nil }
        var v = root.hitTest(root.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow)
        while let now = v {
            if let s = now as? NSScrollView, let doc = s.documentView {
                if sideways ? doc.frame.width > s.contentView.bounds.width + 1 : doc.frame.height > s.contentView.bounds.height + 1 { return s }
            }
            v = now.superview
        }
        return nil
    }
    /// How far the page can still move: positive is toward the start.
    private static func room(_ s: NSScrollView, _ sideways: Bool, towardStart: Bool) -> Double {
        let b = s.contentView.bounds, i = s.contentView.contentInsets, size = s.documentView?.frame.size ?? .zero
        let at = sideways ? b.minX : b.minY, start = sideways ? -i.left : -i.top
        let end = max(start, sideways ? size.width - b.width + i.right : size.height - b.height + i.bottom)
        return towardStart ? max(0, at - start) : -max(0, end - at)
    }
    @objc private func tick(_ l: CADisplayLink) {
        guard let view, view.window != nil else { return stop() }
        let dt = last == 0 ? l.targetTimestamp - l.timestamp : min(0.05, l.timestamp - last); last = l.timestamp
        let room = Self.room(view, sideways, towardStart: left > 0)
        if abs(left) > abs(room) { left = room }
        let move = left * (1 - exp(-dt / Self.ease)); left -= move; owed += move
        // Whole points only; the rest carries over to the next frame.
        var whole = owed.rounded(.towardZero)
        let done = abs(left) < 0.6
        if done { whole = (owed + left).rounded() }
        if whole != 0 { send(whole, began ? .changed : .began); began = true; owed -= whole }
        if done { stop() }
    }
    private func stop() {
        link?.invalidate(); link = nil; left = 0; owed = 0
        if began { began = false; send(0, .ended) }
    }
    private func send(_ points: Double, _ phase: NSEvent.Phase) {
        guard let view, let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: sideways ? 0 : Int32(points), wheel2: sideways ? Int32(points) : 0, wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        // CGScrollPhase: began 1, changed 2, ended 4.
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase == .began ? 1 : phase == .changed ? 2 : 4)
        e.location = CGEvent(source: nil)?.location ?? .zero
        if let n = NSEvent(cgEvent: e) { view.scrollWheel(with: n) }
    }
}
