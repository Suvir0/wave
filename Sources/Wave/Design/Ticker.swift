import AppKit

/// Moves things a few times a second while their window can be seen.
///
/// Core Animation could do this alone with a low frame rate, but on a screen with a changing refresh rate that request
/// holds the whole Mac to it: a seek bar at 24 frames a second made every app and the pointer run at 24 too.
/// Single updates from a timer ask for nothing, so never set `preferredFrameRateRange` below the screen's own rate.
@MainActor final class Ticker {
    private weak var view: NSView?
    private let step: () -> Void
    private var timer: DispatchSourceTimer?, running = 0.0, watching: NSObjectProtocol?
    /// Updates a second. Zero stops it.
    var rate = 0.0 { didSet { if rate != oldValue { look() } } }
    init(_ view: NSView, _ step: @escaping () -> Void) { self.view = view; self.step = step }
    isolated deinit { timer?.cancel(); if let watching { NotificationCenter.default.removeObserver(watching) } }

    /// Call when the view gets a window or loses it.
    func moved() {
        if let watching { NotificationCenter.default.removeObserver(watching) }; watching = nil
        if let w = view?.window { watching = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } } }
        look()
    }
    private func look() {
        let want = view?.window?.occlusionState.contains(.visible) == true ? rate : 0
        guard want != running else { return }
        running = want; timer?.cancel(); timer = nil
        guard want > 0 else { return }
        let t = DispatchSource.makeTimerSource(queue: .main); t.schedule(deadline: .now(), repeating: 1 / want, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.step() } }
        timer = t; t.resume()
    }
}
