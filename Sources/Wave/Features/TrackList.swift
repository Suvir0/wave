import SwiftUI
import WaveCore

/// A list of songs. Drawn with AppKit rather than SwiftUI: on a 280 Hz display a frame lasts 3.6 ms,
/// which is less than SwiftUI needs to bring a row on screen.
struct TrackList: View {
    @Environment(AppModel.self) private var model
    var tracks: [Track]
    var numbered = false
    /// Set when these songs can be moved and removed.
    var playlist: WaveCore.Collection?
    /// What plays when a shortened list is started.
    var playAll: [Track]?
    /// Off while only some of a playlist is shown, since a place in between means nothing then.
    var canMove = true
    var body: some View {
        SongTable(model: model, content: .init(tracks: tracks, all: playAll ?? tracks, numbered: numbered, playlist: playlist, canMove: canMove,
                                               current: model.player.current?.id, isPlaying: model.player.isPlaying, height: model.prefs.rowHeight, corners: model.prefs.cornerScale, style: .init(model.prefs), look: Look.current.version))
            .frame(maxWidth: .infinity).frame(height: CGFloat(tracks.count) * model.prefs.rowHeight)
    }
}

private struct SongTable: NSViewRepresentable {
    var model: AppModel, content: SongListView.Content
    func makeNSView(context: Context) -> SongListView { SongListView(model: model) }
    func updateNSView(_ v: SongListView, context: Context) { v.show(content) }
}

/// Keeps only the rows near the visible part and refills them as the page scrolls.
final class SongListView: NSView {
    struct Content: Equatable {
        var tracks: [Track] = [], all: [Track] = [], numbered = false, playlist: WaveCore.Collection?, canMove = true, current: String?, isPlaying = false, height: CGFloat = 52, corners = 1.0, style = Style(Preferences()), look = 0
    }
    /// What a row shows.
    struct Style: Equatable { var covers, artist, album, time, explicit, source, lines, stripes, double: Bool
        init(_ p: Preferences) { covers = p.rowCovers; artist = p.rowArtist; album = p.rowAlbum; time = p.rowTime; explicit = p.rowExplicit; source = p.rowSource; lines = p.rowLines; stripes = p.rowStripes; double = p.click == .double }
    }
    private var rowHeight: CGFloat { content.height }
    private static let spare = 8
    private let model: AppModel
    private var content = Content()
    private var rows: [Int: SongRowView] = [:], unused: [SongRowView] = []
    private var watching: NSObjectProtocol?
    private weak var clip: NSClipView?
    private var hovered: Int?, pressed: (row: Int, at: NSPoint)?, dragged: Int?
    private var lastScroll = 0.0, settling = false

    init(model: AppModel) { self.model = model; super.init(frame: .zero); wantsLayer = true }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func show(_ new: Content) {
        guard new != content else { return }
        let sameSongs = new.tracks == content.tracks && new.numbered == content.numbered
        if new.height != content.height || new.corners != content.corners || new.style != content.style || new.look != content.look { for r in rows.values { r.removeFromSuperview() }; for r in unused { r.removeFromSuperview() }; rows = [:]; unused = []; hovered = nil }
        content = new
        if !sameSongs { for (i, r) in rows where i < new.tracks.count { fill(r, i) } }
        layoutRows(); mark()
    }

    // MARK: Rows
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let watching { NotificationCenter.default.removeObserver(watching) }
        watching = nil; clip = window == nil ? nil : enclosingScrollView?.contentView
        guard let clip else { return }
        clip.postsBoundsChangedNotifications = true
        watching = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrolled() }
        }
        layoutRows()
    }
    override func setFrameSize(_ s: NSSize) {
        let wider = s.width != frame.width
        super.setFrameSize(s)
        if wider { for r in rows.values { r.setFrameSize(.init(width: s.width, height: rowHeight)); r.needsLayout = true; r.needsDisplay = true } }
        layoutRows()
    }
    // Every row is drawn again at each step of a resize, so the ones out of sight wait until it's over.
    override func viewWillStartLiveResize() { super.viewWillStartLiveResize(); layoutRows() }
    override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); layoutRows() }
    private func layoutRows() {
        guard bounds.width > 0 else { return }
        let seen = clip.map { convert($0.bounds, from: $0) } ?? NSRect(x: 0, y: 0, width: bounds.width, height: 3000)
        let spare = inLiveResize ? 0 : Self.spare, first = max(0, Int(seen.minY / rowHeight) - spare), last = min(content.tracks.count, Int(seen.maxY / rowHeight) + 1 + spare)
        let wanted = first..<max(first, last)
        for (i, r) in rows where !wanted.contains(i) && i != dragged { rows[i] = nil; r.isHidden = true; unused.append(r) }
        for i in wanted where rows[i] == nil {
            let r = unused.popLast() ?? { let r = SongRowView(height: content.height, corners: content.corners, look: content.style); addSubview(r); return r }()
            rows[i] = r; r.isHidden = false
            r.frame = .init(x: 0, y: CGFloat(i) * rowHeight, width: bounds.width, height: rowHeight)
            fill(r, i)
        }
    }
    private func fill(_ r: SongRowView, _ i: Int) { r.show(content.tracks[i], number: content.numbered ? i + 1 : nil, stripe: content.style.stripes && i % 2 == 1); mark(r, i) }
    private func mark() { for (i, r) in rows where i < content.tracks.count { mark(r, i) } }
    private func mark(_ r: SongRowView, _ i: Int) { r.mark(isCurrent: content.tracks[i].id == content.current, isPlaying: content.isPlaying, isHovered: hovered == i, isDragged: dragged == i) }

    // MARK: Pointer
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreas.isEmpty else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseMoved(with e: NSEvent) { if !settling { hover(at: e.locationInWindow) } }
    override func mouseEntered(with e: NSEvent) { if !settling { hover(at: e.locationInWindow) } }
    override func mouseExited(with e: NSEvent) { setHovered(nil) }
    private func hover(at p: NSPoint?) {
        guard dragged == nil else { return }
        // Something may be floating above, such as the player.
        guard let p, let root = window?.contentView, root.hitTest(root.superview?.convert(p, from: nil) ?? p) === self else { return setHovered(nil) }
        setHovered(row(at: convert(p, from: nil)))
    }
    private func row(at p: NSPoint) -> Int? { let i = Int((p.y / rowHeight).rounded(.down)); return bounds.contains(p) && content.tracks.indices.contains(i) ? i : nil }
    private func setHovered(_ new: Int?) {
        guard new != hovered else { return }
        let old = hovered; hovered = new
        for i in [old, new].compactMap(\.self) where i < content.tracks.count { if let r = rows[i] { mark(r, i) } }
        toolTip = new.flatMap { content.tracks[$0].isUnavailable ? content.tracks[$0].isFile ? "The drive or folder with this file isn't connected" : content.tracks[$0].isOnServer ? "Your server is out of reach, or macOS can't play this kind of file" : "Tidal can't stream this song any more" : nil }
    }
    /// Nothing lights up while rows are sliding past the pointer.
    private func scrolled() {
        lastScroll = CACurrentMediaTime()
        if dragged == nil { setHovered(nil) }
        layoutRows()
        if !settling { settling = true; settle() }
    }
    private func settle() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            if CACurrentMediaTime() - lastScroll < 0.1 { return settle() }
            settling = false
            if let w = window, NSApp.isActive { hover(at: w.mouseLocationOutsideOfEventStream) }
        }
    }

    // MARK: Clicks, menu and reordering
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard let i = row(at: p) else { return }
        if p.x > bounds.width - 36 { setHovered(i); if let m = menu(row: i) { m.popUp(positioning: nil, at: .init(x: bounds.width - 32, y: CGFloat(i + 1) * rowHeight - 12), in: self) }; return }
        pressed = (i, p)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let pressed, content.playlist != nil, content.canMove, content.tracks.indices.contains(pressed.row), content.tracks[pressed.row].entryID != nil, let r = rows[pressed.row] else { return }
        let dy = convert(e.locationInWindow, from: nil).y - pressed.at.y
        if dragged == nil { guard abs(dy) > 6 else { return }; dragged = pressed.row; r.layer?.zPosition = 1; mark(r, pressed.row) }
        r.setFrameOrigin(.init(x: 0, y: CGFloat(pressed.row) * rowHeight + dy))
    }
    override func mouseUp(with e: NSEvent) {
        guard let start = pressed else { return }
        pressed = nil
        let p = convert(e.locationInWindow, from: nil)
        if let i = dragged {
            dragged = nil
            if let r = rows[i] { r.layer?.zPosition = 0; r.setFrameOrigin(.init(x: 0, y: CGFloat(i) * rowHeight)) }
            guard content.tracks.indices.contains(i) else { return layoutRows() } // The list got shorter while dragging.
            let to = min(max(0, i + Int(((p.y - start.at.y) / rowHeight).rounded())), content.tracks.count - 1)
            if to != i, let list = content.playlist, let entry = content.tracks[i].entryID { model.move(entry: entry, onto: content.tracks[to], in: list) }
            layoutRows(); mark(); hover(at: e.locationInWindow)
        } else if row(at: p) == start.row, !content.style.double || e.clickCount == 2 || p.x < rowHeight { press(start.row, onCover: p.x < rowHeight) }
    }
    private func press(_ i: Int, onCover: Bool = false) {
        guard content.tracks.indices.contains(i) else { return }
        if onCover, content.tracks[i].id == content.current { model.playPause() } else {
            // A list that was searched has its songs at other places than the whole one.
            let t = content.tracks[i], place = content.all.indices.contains(i) && content.all[i] == t ? i : content.all.firstIndex(of: t)
            if let place { model.pick(content.all, place) }
        }
    }
    override func menu(for e: NSEvent) -> NSMenu? { row(at: convert(e.locationInWindow, from: nil)).flatMap { setHovered($0); return menu(row: $0) } }
    private func menu(row i: Int) -> NSMenu? { NSHostingMenu(rootView: TrackMenu(track: content.tracks[i], playlist: content.playlist).environment(model)) }

    // MARK: VoiceOver
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityChildren() -> [Any]? {
        rows.keys.sorted().filter { $0 < content.tracks.count }.compactMap { i in
            guard let r = rows[i] else { return nil }
            r.onPress = { [weak self] in self?.press(i) }
            r.onMenu = { [weak self] in guard let self, let m = menu(row: i) else { return }; m.popUp(positioning: nil, at: .init(x: 60, y: CGFloat(i + 1) * rowHeight), in: self) }
            return r
        }
    }
}

final class SongRowView: NSView {
    private let cover = CoverView(), symbol = CoverView(), dots = CoverView()
    private var track: Track?, number: Int?, isCurrent = false, isPlaying = false, isHovered = false, isDragged = false
    private var loading: Task<Void, Never>?
    var onPress: () -> Void = {}, onMenu: () -> Void = {}

    private let height: CGFloat, art: CGFloat

    private let look: SongListView.Style, coverless: Bool
    private var stripe = false
    init(height: CGFloat, corners: Double, look: SongListView.Style) {
        self.height = height; self.look = look; coverless = !look.covers; art = max(26, height - 16)
        super.init(frame: .zero)
        wantsLayer = true; layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.cornerRadius = 9 * min(1.4, corners); layer?.actions = ["backgroundColor": NSNull(), "position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "hidden": NSNull(), "opacity": NSNull()]
        cover.layer?.cornerRadius = 5 * corners; cover.layer?.masksToBounds = true
        for v in [cover, symbol, dots] { addSubview(v) }
        symbol.isHidden = true; dots.isHidden = true
        cover.frame = .init(x: 10, y: (height - art) / 2, width: art, height: art); symbol.frame = cover.frame
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    func show(_ t: Track, number n: Int?, stripe s: Bool) {
        if s != stripe { stripe = s; style() }
        guard t != track || n != number else { return }
        let newCover = t.artwork != track?.artwork || n != number
        track = t; number = n; alphaValue = t.isUnavailable ? 0.4 : 1; needsDisplay = true
        if newCover { loadCover() }
    }
    func mark(isCurrent c: Bool, isPlaying p: Bool, isHovered h: Bool, isDragged d: Bool) {
        guard c != isCurrent || p != isPlaying || h != isHovered || d != isDragged else { return }
        if c != isCurrent || (number != nil && h != isHovered) { needsDisplay = true }
        isCurrent = c; isPlaying = p; isHovered = h; isDragged = d; style()
    }
    private func style() {
        let marked = isCurrent || isHovered
        cover.alphaValue = marked ? 0.45 : 1; cover.isHidden = number != nil || coverless
        symbol.isHidden = !marked || (coverless && number == nil); dots.isHidden = !isHovered || isDragged
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isDragged ? Look.current.colors.raised.ns.cgColor : isHovered ? Look.current.colors.hover.ns.cgColor : stripe ? Look.current.colors.hover.ns.withAlphaComponent(0.035).cgColor : nil
            if marked { symbol.show(symbol: isCurrent && isPlaying ? (isHovered ? "pause.fill" : "waveform") : "play.fill", 13, .bold) }
            if isHovered { dots.show(symbol: "ellipsis", 12, .semibold) }
        }
        shadow = isDragged ? { let s = NSShadow(); s.shadowColor = .black.withAlphaComponent(0.3); s.shadowBlurRadius = 10; s.shadowOffset = .init(width: 0, height: -3); return s }() : nil
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true; style(); loadCover() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { style() } }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsDisplay = true }
    override func layout() { super.layout(); dots.frame = .init(x: bounds.width - 32, y: 0, width: 22, height: bounds.height) }

    private func loadCover() {
        loading?.cancel()
        guard number == nil, !coverless, let art = track?.artwork else { cover.isHidden = true; return }
        cover.isHidden = false
        guard case .remote(let url) = art else { cover.layer?.contents = Drawn.image(art, effectiveAppearance); return }
        if let ready = ImageStore.shared.ready(url, .small) { cover.layer?.contents = ready; return }
        cover.layer?.contents = nil
        effectiveAppearance.performAsCurrentDrawingAppearance { cover.layer?.backgroundColor = Look.current.colors.raised.ns.cgColor }
        loading = Task { [weak self] in
            // Rows that are only flying past don't load anything.
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled, let image = await ImageStore.shared.load(url, .small), !Task.isCancelled else { return }
            self?.cover.layer?.contents = image
        }
    }

    // MARK: Text
    private static let cut: NSParagraphStyle = { let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; return p }()
    private static let right: NSParagraphStyle = { let p = NSMutableParagraphStyle(); p.alignment = .right; return p }()
    /// Made once for each look, since rows are drawn while the page scrolls.
    private struct Fonts { let version: Int, title = NSFont.ui(13, .medium), bold = NSFont.ui(13, .bold), small = NSFont.ui(12), digits = NSFont.ui(12).digits, index = NSFont.ui(13).digits, badge = NSFont.systemFont(ofSize: 9, weight: .bold) }
    private static var made: Fonts?
    private static var fonts: Fonts { if let m = made, m.version == Look.current.version { return m }; let m = Fonts(version: Look.current.version); made = m; return m }

    override func draw(_ dirty: NSRect) {
        guard let t = track else { return }
        func put(_ s: String, _ f: NSFont, _ c: NSColor, _ r: NSRect, _ p: NSParagraphStyle = SongRowView.cut) {
            (s as NSString).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: f, .foregroundColor: c, .paragraphStyle: p])
        }
        let fonts = Self.fonts, colors = Look.current.colors, ink = colors.ink.ns, soft = colors.soft.ns, up = ceil(fonts.title.ascender - fonts.title.descender), low = ceil(fonts.small.ascender - fonts.small.descender) + 1
        let left = coverless && number == nil ? 14 : art + 24, mid = height / 2, end = bounds.width - 46, time = look.time ? 44.0 * Look.current.scale : 0, text = max(80, end - 14 - time - left), column = number == nil && look.album ? (text - 14) / 2 : text
        if let number, !isCurrent, !isHovered {
            let s = "\(number)" as NSString, a: [NSAttributedString.Key: Any] = [.font: fonts.index, .foregroundColor: soft], w = s.size(withAttributes: a).width
            s.draw(at: .init(x: 10 + art / 2 - w / 2, y: mid - 8), withAttributes: a)
        }
        let font = isCurrent ? fonts.bold : fonts.title, marked = t.isExplicit && look.explicit, owned = !t.isTidals && look.source, badge = (marked ? 19.0 : 0) + (owned ? 19 : 0), top = look.artist ? mid - up : mid - up / 2
        if look.lines { colors.line.ns.setFill(); NSRect(x: left, y: height - 1, width: bounds.width - left - 10, height: 1).fill(using: .sourceOver) }
        put(t.title, font, isCurrent ? Look.current.accent.ns : ink, .init(x: left, y: top, width: column - badge, height: up + 1))
        if marked {
            let w = min(ceil((t.title as NSString).size(withAttributes: [.font: font]).width), column - badge), box = NSRect(x: left + w + 6, y: top + (up - 13) / 2, width: 13, height: 13)
            soft.setFill(); NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
            let a: [NSAttributedString.Key: Any] = [.font: fonts.badge, .foregroundColor: colors.canvas.ns], e = ("E" as NSString).size(withAttributes: a)
            ("E" as NSString).draw(at: .init(x: box.midX - e.width / 2, y: box.midY - e.height / 2), withAttributes: a)
        }
        if owned, let mark = Self.mark(t.isFile ? "internaldrive" : "server.rack", soft) {
            let w = min(ceil((t.title as NSString).size(withAttributes: [.font: font]).width), column - badge)
            mark.draw(in: NSRect(x: left + w + (marked ? 25 : 6), y: top + (up - mark.size.height) / 2, width: mark.size.width, height: mark.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if look.artist { put(t.artist, fonts.small, soft, .init(x: left, y: mid + 1, width: column, height: low)) }
        if number == nil, look.album { put(t.album, fonts.small, soft, .init(x: left + column + 14, y: mid - low / 2, width: column, height: low)) }
        if look.time { put(t.duration.clock, fonts.digits, soft, .init(x: end - time, y: mid - low / 2, width: time, height: low), Self.right) }
    }

    /// Marks a song that's a file on this Mac or on the server.
    private static var marks: [String: NSImage] = [:]
    private static func mark(_ symbol: String, _ c: NSColor) -> NSImage? {
        let c = NSColor(cgColor: c.cgColor) ?? c, key = "\(symbol) \(c)"
        if let d = marks[key] { return d }
        let d = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .medium).applying(.init(paletteColors: [c]))); marks[key] = d; return d
    }

    // MARK: VoiceOver
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { track.map { "\($0.title), \($0.artist)" + (isCurrent ? ", now playing" : "") } }
    override func accessibilityPerformPress() -> Bool { onPress(); return true }
    override func accessibilityPerformShowMenu() -> Bool { onMenu(); return true }
}

/// A view that only shows a picture.
private final class CoverView: NSView {
    private var shown = ""
    init() { super.init(frame: .zero); wantsLayer = true; layer?.contentsGravity = .resizeAspectFill; layer?.actions = ["contents": NSNull(), "opacity": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()] }
    required init?(coder: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    func show(symbol: String, _ size: CGFloat, _ weight: NSFont.Weight) {
        // The caller sets the theme. Fix the color now, or it's looked up later under the wrong one.
        let color = NSColor(cgColor: Look.current.colors.ink.ns.cgColor) ?? .labelColor, key = "\(symbol) \(color)"
        guard shown != key else { return }
        shown = key
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let scale = max(2, window?.backingScaleFactor ?? 2)
        layer?.contentsGravity = .center; layer?.contentsScale = scale; layer?.contents = image.layerContents(forContentsScale: scale)
    }
}

/// Drawn covers for the sample library, made once each.
@MainActor private enum Drawn {
    static var made: [String: CGImage] = [:]
    static func image(_ art: Artwork, _ look: NSAppearance) -> CGImage? {
        let dark = look.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, key = "\(art) \(dark)"
        if let have = made[key] { return have }
        let r = ImageRenderer(content: ArtworkView(artwork: art, radius: 0, size: .small).frame(width: 36, height: 36).environment(\.colorScheme, dark ? .dark : .light)); r.scale = 2
        made[key] = r.cgImage
        return made[key]
    }
}
