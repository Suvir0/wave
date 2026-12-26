import SwiftUI
import WaveCore

/// Lyrics that follow the song. Only the line being sung animates; everything else holds still.
struct LyricsView: View {
    @Environment(AppModel.self) private var model
    var base: CGFloat
    init(size: CGFloat, inset: CGFloat = 120) { base = size; self.inset = inset }
    private var size: CGFloat { base * (base < 25 ? model.prefs.lyricSideScale : model.prefs.lyricScale) }
    @State private var isSeen = true
    @State private var hovering = false
    var inset: CGFloat = 120
    @State private var current: Int?
    /// False once every word of the line has been sung, so nothing animates during a break.
    @State private var singing = false
    /// Off for a few seconds after scrolling by hand.
    @State private var follows = true
    @State private var resume: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private struct Moment: Equatable { var clock: Player.Clock, song: String?, offset: Double, words: Bool, seen: Bool }

    var body: some View {
        let p = model.prefs, blurs = follows && !reduceMotion && p.lyricBlur > 0 && model.pace.blurs
        if let lyrics = model.lyrics, !lyrics.lines.isEmpty {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: p.lyricAlign.stack, spacing: size * 0.62 * p.lyricSpacing) {
                        if !lyrics.isSynced { Text("These lyrics aren't synced").font(.ui(size: 12)).foregroundStyle(Color.inkSoft) }
                        ForEach(lyrics.lines) { line in
                            LyricLineView(line: line.shown(words: p.lyricWords), place: place(line.id, lyrics), blurs: blurs, sings: singing && line.id == current, size: size, still: reduceMotion || !p.animates).id(line.id)
                                .contextMenu { Button("Share Lyrics…") { model.shareLyrics(from: line.id) }; Button("Copy Line") { Share.copy(line.text) }; if lyrics.isSynced { Divider(); Button("Show Lyrics Sooner") { model.songTiming += 0.1 }; Button("Show Lyrics Later") { model.songTiming -= 0.1 } } }
                        }
                    }.padding(.vertical, inset)
                }
                .onScrollPhaseChange { _, phase in
                    guard phase == .interacting || phase == .decelerating || phase == .tracking else { return }
                    resume?.cancel(); if follows { follows = false }
                    resume = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { follows = true } }
                }
                .onChange(of: current, initial: true) { old, _ in if follows { center(proxy, animated: old != nil) } }
                .onChange(of: follows) { if follows { center(proxy, animated: true) } }
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14), .init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .bottomTrailing) { if lyrics.isSynced, base >= 25 { SongTiming().opacity(hovering ? 1 : 0).allowsHitTesting(hovering).padding(.bottom, 14).animation(.easeOut(duration: 0.15), value: hovering) } }
            .onHover { hovering = $0 }
            .background { SeenReader(isSeen: $isSeen) }
            .task(id: Moment(clock: model.player.clock, song: model.player.current?.id, offset: model.lyricShift, words: model.prefs.lyricWords, seen: isSeen)) { if isSeen { await follow(lyrics) } }
            .id(model.player.current?.id)
        } else if model.isFindingLyrics {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel("Finding lyrics")
        } else {
            ContentUnavailableView("No lyrics for this song", systemImage: "quote.bubble")
        }
    }
    private func place(_ id: Int, _ lyrics: Lyrics) -> LyricLineView.Place {
        guard lyrics.isSynced else { return .plain }
        guard let current else { return .ahead(min(id + 1, 5)) }
        return id == current ? .now : id < current ? .past(min(current - id, 5)) : .ahead(min(id - current, 5))
    }
    private func center(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let current else { return }
        withAnimation(animated && !reduceMotion ? model.power == .saver ? .smooth(duration: 0.3) : .spring(duration: 0.6, bounce: 0.08) : nil) { proxy.scrollTo(current, anchor: .init(x: 0, y: model.prefs.lyricPosition)) }
    }
    private func follow(_ lyrics: Lyrics) async {
        await model.follow(lyrics) { line, sings in if line != current { current = line }; if sings != singing { singing = sings } }
    }
}
/// Nudges this song's lyrics. Sits above them in the side panel, and appears under the pointer in the full window.
struct SongTiming: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let t = model.songTiming
        HStack(spacing: 0) {
            IconButton(symbol: "minus", label: "Show this song's lyrics later", size: 11) { model.songTiming -= 0.1 }
            Button { model.songTiming = 0 } label: { Text(t == 0 ? "Lyrics timing" : String(format: "%.1f s %@", abs(t), t > 0 ? "sooner" : "later")).font(.ui(size: 11, weight: .medium)).monospacedDigit().frame(width: 84) }
                .buttonStyle(.plain).disabled(t == 0).help(t == 0 ? "" : "Back to normal")
            IconButton(symbol: "plus", label: "Show this song's lyrics sooner", size: 11) { model.songTiming += 0.1 }
        }.padding(.horizontal, 3).surface(.capsule, heavy: true)
    }
}
extension AppModel {
    /// Reports the line being sung. Sleeps until the next one is due instead of checking many times a second.
    func follow(_ lyrics: Lyrics, _ show: (Int?, Bool) -> Void) async {
        let lead = 0.2 + lyricShift // The line moves into place just before it's sung.
        while !Task.isCancelled {
            let now = player.heard(at: .now) + lead, index = lyrics.index(at: now)
            let last = index.flatMap { lyrics.lines[$0].words.last?.end }.map { $0 + 0.3 } // `now` runs ahead.
            let sings = prefs.lyricWords && last.map { now < $0 } ?? false
            show(index, sings)
            let next = (index ?? -1) + 1, line = lyrics.lines.indices.contains(next) ? lyrics.lines[next].time : nil
            guard player.isPlaying, lyrics.isSynced, let due = [line, sings ? last : nil].compactMap(\.self).min() else { return }
            try? await Task.sleep(for: .seconds(max(0.01, due - now)), tolerance: .milliseconds(5))
        }
    }
}
/// Hands over the line being sung and the one after it, for the places that show only those.
struct LiveLyric<C: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder var content: (LyricLine?, LyricLine?, Bool) -> C
    @State private var current: Int?
    @State private var singing = false
    @State private var isSeen = true
    private struct Moment: Equatable { var clock: Player.Clock, lyrics: Lyrics?, offset: Double, words: Bool, seen: Bool }
    var body: some View {
        let lines = model.lyrics?.isSynced == true ? model.lyrics!.lines : []
        func at(_ i: Int) -> LyricLine? { lines.indices.contains(i) ? lines[i].shown(words: model.prefs.lyricWords) : nil }
        return content(current.flatMap(at), at((current ?? -1) + 1), singing)
            .background { SeenReader(isSeen: $isSeen) }
            .task(id: Moment(clock: model.player.clock, lyrics: model.lyrics, offset: model.lyricShift, words: model.prefs.lyricWords, seen: isSeen)) {
                guard isSeen else { return }
                guard let l = model.lyrics else { current = nil; singing = false; return }
                await model.follow(l) { line, sings in if line != current { current = line }; if sings != singing { singing = sings } }
            }
    }
}
/// The words of a line, filling in as they're sung. Everything around it stays still.
private struct SungWords: ViewModifier {
    @Environment(AppModel.self) private var model
    var line: LyricLine, sings: Bool, glow: Double, isAhead: Bool, size: CGFloat, lift: CGFloat
    func body(content: Content) -> some View {
        let p = model.prefs, font = p.lyricNSFont(size), drawn = sings && line.fits(font)
        Group {
            if sings, !drawn {
                // Scripts that need several fonts at once are left to SwiftUI, a frame at a time.
                TimelineView(.periodic(from: .now, by: model.player.isPlaying ? 1 / 30 : 3600)) { t in styled(content, model.player.heard(at: t.date) + model.lyricShift) }
            } else { styled(content, isAhead ? -.infinity : .infinity).opacity(drawn ? 0 : 1) }
        }
        .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            if drawn, let text = layouts.first {
                GeometryReader { geo in
                    SungLayers(content: .init(words: Self.words(line, text.layout, geo[text.origin]), font: font, tracking: -size * 0.015, dim: p.lyricDim, lift: lift, rate: model.pace.words, look: Look.current.version, accent: p.lyricAccent), clock: model.player.clock, offset: model.lyricShift)
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
    private func styled(_ c: Content, _ time: Double) -> some View { c.textRenderer(SungText(glow: glow, time: time, lift: lift, dim: model.prefs.lyricDim)) }
    private static func words(_ line: LyricLine, _ layout: Text.Layout, _ origin: CGPoint) -> [SungLayers.Word] {
        var all: [SungLayers.Word] = [], next = 0
        for row in layout { for run in row {
            guard let s = run[Sung.self] else { continue }
            let b = run.typographicBounds, box = b.rect.offsetBy(dx: origin.x, dy: origin.y)
            if let i = all.lastIndex(where: { $0.start == s.start && $0.end == s.end }), i == all.count - 1, next > 0, line.words.indices.contains(next) ? line.words[next].start != s.start || line.words[next].end != s.end : true { all[i].rect = all[i].rect.union(box); continue }
            guard line.words.indices.contains(next) else { continue }
            all.append(.init(text: line.words[next].text, start: s.start, end: s.end, rect: box, base: .init(x: b.origin.x + origin.x, y: b.origin.y + origin.y))); next += 1
        } }
        return all
    }
}
/// One line that fills in as it's sung.
struct SungLine: View {
    @Environment(AppModel.self) private var model
    var line: LyricLine, sings: Bool, size: CGFloat
    var body: some View {
        line.styled.font(model.prefs.lyricFont(size)).tracking(-size * 0.015).foregroundStyle(model.prefs.lyricAccent ? Color.accent : Color.ink)
            .modifier(SungWords(line: line, sings: sings, glow: 1, isAhead: false, size: size, lift: 0))
    }
}

struct LyricLineView: View {
    enum Place: Equatable { case plain, now, past(Int), ahead(Int) }
    @Environment(AppModel.self) private var model
    var line: LyricLine, place: Place, blurs: Bool, sings: Bool, size: CGFloat, still: Bool

    var body: some View {
        let isNow = place == .now, p = model.prefs, lit = isNow || place == .plain
        Button { if let t = line.time { seek(t) } } label: {
            line.styled.font(p.lyricFont(size)).tracking(-size * 0.015).multilineTextAlignment(p.lyricAlign.text)
                .modifier(SungWords(line: line, sings: sings, glow: lit ? 1 : 0, isAhead: isAhead, size: size, lift: still || !p.lyricLift ? 0 : size * 0.045))
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(p.lyricAccent && isNow ? Color.accent : Color.ink)
                .blur(radius: blur).scaleEffect(isNow || still || place == .plain ? 1 : 0.97, anchor: p.lyricAlign.unit)
                .frame(maxWidth: .infinity, alignment: p.lyricAlign.frame).contentShape(.rect)
                .animation(still ? nil : .smooth(duration: 0.4), value: place).animation(.smooth(duration: 0.3), value: blurs)
        }
        .buttonStyle(.plain)
        // Clicking a word jumps to it. The rest of the line, and VoiceOver, use the button underneath.
        .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            if !line.words.isEmpty, let text = layouts.first {
                GeometryReader { geo in
                    let origin = geo[text.origin], scale = isNow || still ? 1 : 0.97
                    Color.clear.contentShape(.rect).pointerStyle(.link)
                        .gesture(SpatialTapGesture().onEnded { tap in
                            let at = CGPoint(x: (tap.location.x - origin.x) / scale, y: (tap.location.y - origin.y) / scale)
                            if let t = Self.word(at: at, in: text.layout) ?? line.time { seek(t) }
                        })
                }.accessibilityHidden(true)
            }
        }
        .allowsHitTesting(line.time != nil).accessibilityRemoveTraits(line.time == nil ? .isButton : [])
    }
    private func seek(_ t: TimeInterval) { model.engine.seek(to: max(0, t - model.lyricShift)) }
    /// When the word at a point in the text is sung.
    private static func word(at p: CGPoint, in layout: Text.Layout) -> TimeInterval? {
        for row in layout { for run in row { if let w = run[Sung.self], run.typographicBounds.rect.contains(p) { return w.start } } }
        return nil
    }
    private var isAhead: Bool { if case .ahead = place { !line.words.isEmpty } else { false } }
    private var blur: Double {
        guard blurs else { return 0 }
        return switch place { case .plain, .now: 0; case .past(let n), .ahead(let n): Double(n - 1) * 0.5 * model.prefs.lyricBlur }
    }
}

extension LyricLine {
    /// Whether every word can be drawn in one go: a single font, left to right.
    @MainActor fileprivate func fits(_ font: NSFont) -> Bool {
        !words.isEmpty && words.allSatisfy { w in
            if w.text.utf8.allSatisfy({ $0 < 0x80 }) { return true }
            let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(NSAttributedString(string: w.text, attributes: [.font: font]))) as! [CTRun]
            return runs.count == 1 && !CTRunGetStatus(runs[0]).contains(.rightToLeft)
        }
    }
    fileprivate func shown(words: Bool) -> LyricLine { if words { return self }; var l = self; l.words = []; return l }
    fileprivate var styled: Text {
        guard !words.isEmpty else { return Text(text.isEmpty ? "•  •  •" : text) }
        return words.reduce(Text("")) { all, w in Text("\(all)\(Text(w.text).customAttribute(Sung(start: w.start, end: w.end)))") }
    }
}

private struct Sung: TextAttribute { var start: TimeInterval, end: TimeInterval }

/// Fills words in from left to right as they're sung.
private struct SungText: TextRenderer, Animatable {
    var glow: Double, time: TimeInterval, lift: Double, dim: Double
    var animatableData: Double { get { glow } set { glow = newValue } }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { for run in line {
            let word = run[Sung.self], rect = run.typographicBounds.rect
            let sung = word.map { time >= $0.end ? 1 : time <= $0.start ? 0 : (time - $0.start) / ($0.end - $0.start) } ?? 1
            var base = context
            if sung > 0, lift > 0, word != nil { base.translateBy(x: 0, y: -lift * glow * (1 - pow(1 - sung, 3))) }
            guard sung > 0, sung < 1 else {
                base.opacity = sung == 1 ? dim + (1 - dim) * glow : dim
                base.draw(run); continue
            }
            var under = base; under.opacity = dim; under.draw(run)
            // A soft edge a few letters wide moves across the word.
            let edge = min(rect.height * 0.45, max(rect.width, 1)), x = rect.minX - edge + (rect.width + edge) * sung
            let box = rect.insetBy(dx: -2, dy: -rect.height * 0.3)
            var over = base; over.opacity = (1 - dim) * glow
            over.clipToLayer { mask in
                mask.fill(Path(box), with: .linearGradient(Gradient(colors: [.black, .clear]), startPoint: .init(x: x, y: 0), endPoint: .init(x: x + edge, y: 0)))
            }
            over.draw(run)
        } }
    }
}
