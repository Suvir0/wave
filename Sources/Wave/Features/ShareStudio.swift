import SwiftUI
import UniformTypeIdentifiers
import WaveCore

struct ShareItem: Identifiable {
    enum Kind { case song(Track), lyrics(Track, Lyrics, Int), collection(WaveCore.Collection, [Track]), recap(ListeningStats, String) }
    let id = UUID(); var kind: Kind
    static func song(_ t: Track) -> Self { .init(kind: .song(t)) }
    static func lyrics(_ t: Track, _ l: Lyrics, _ line: Int) -> Self { .init(kind: .lyrics(t, l, line)) }
    static func recap(_ s: ListeningStats, _ title: String) -> Self { .init(kind: .recap(s, title)) }
    static func collection(_ c: WaveCore.Collection, _ t: [Track]) -> Self { .init(kind: .collection(c, t)) }
}
@MainActor enum Share {
    static func copy(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
}
/// The posters in a recap.
enum RecapPage: String, CaseIterable { case overview = "Overview", songs = "Songs", artists = "Artists", albums = "Albums" }
extension AppModel {
    static func recapTitle(_ p: Period) -> String {
        switch p { case .week: "My week"; case .month: "My \(Date.now.formatted(.dateTime.month(.wide)))"; case .year: "My \(Date.now.formatted(.dateTime.year()))"; case .all: "My all-time" }
    }
    func copyLink(_ u: URL) { Share.copy(u.absoluteString); notice = Notice(text: "Link copied.") }
    func shareLyrics(from line: Int) { if let t = player.current, let lyrics { share = .lyrics(t, lyrics, line) } }
    func sharePoster(of c: WaveCore.Collection) async {
        await load(c)
        let songs = contents(of: c).tracks
        if songs.isEmpty { notice = Notice(text: "There are no songs to share yet.") } else { share = .collection(c, songs) }
    }
}

/// Makes a poster: a live preview on the left, choices on the right.
struct ShareStudio: View {
    @Environment(AppModel.self) private var model
    var item: ShareItem
    @State private var style = PosterStyle()
    @State private var content: PosterContent?
    @State private var picked: Set<Int> = []
    @AppStorage("posterLook") private var savedLook = PosterStyle.Look.glow.rawValue
    @AppStorage("posterShape") private var savedShape = PosterStyle.Shape.story.rawValue
    static let mostLines = 5
    @State private var page = RecapPage.overview
    @State private var pages: [RecapPage: PosterContent] = [:]
    @State private var moves = false
    @State private var began = Date.now
    /// How much of the video is done. Nil when none is being made.
    @State private var progress: Double?
    @State private var making: Task<Void, Never>?

    private var lyrics: Lyrics? {
        switch item.kind { case .lyrics(_, let l, _): l; case .song(let t): t.id == model.player.current?.id ? model.lyrics : nil; case .collection, .recap: nil }
    }
    private var track: Track? { switch item.kind { case .song(let t), .lyrics(let t, _, _): t; case .collection, .recap: nil } }

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { close() }.accessibilityHidden(true)
            GeometryReader { geo in
                let room = CGSize(width: min(420, geo.size.width - 460), height: min(620, geo.size.height - 150)), full = style.shape.size
                let scale = min(room.width / full.width, room.height / full.height)
                HStack(spacing: 0) {
                    ZStack {
                        if let content {
                            let shown = with(content)
                            TimelineView(.periodic(from: .now, by: moves && progress == nil ? 1 / 30 : 3600)) { t in PosterView(content: shown, style: style, time: moves ? max(0, t.date.timeIntervalSince(began)).truncatingRemainder(dividingBy: length(shown)) : nil) }.clipShape(.rect(cornerRadius: 10 / scale)).shadow(color: .black.opacity(0.3), radius: 18, y: 8)
                                .scaleEffect(scale).frame(width: full.width * scale, height: full.height * scale)
                                .onDrag { picture().flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
                                .accessibilityElement().accessibilityLabel("Poster preview for \(content.title)")
                        } else { ProgressView().controlSize(.small) }
                    }.frame(width: room.width, height: room.height).padding(24)
                    options.frame(width: 340, height: room.height + 48)
                }
                .background(Color.canvas.opacity(0.62), in: .rect(cornerRadius: 28, style: .continuous)).surface(.rect(cornerRadius: 28, style: .continuous), heavy: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await prepare() }.onChange(of: page) { content = pages[page] }.onChange(of: moves) { began = .now }.onDisappear { making?.cancel() }
        .onChange(of: style.look) { savedLook = style.look.rawValue }.onChange(of: style.shape) { savedShape = style.shape.rawValue }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("Share").font(.ui(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader); Spacer(); IconButton(symbol: "xmark", label: "Close", size: 12) { close() }.keyboardShortcut(.cancelAction) }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    if isRecap { group("Poster") { chips(RecapPage.allCases.filter { pages[$0] != nil }, $page) } }
                    group("Style") { chips(isRecap ? [.glow, .mono] : PosterStyle.Look.allCases, $style.look) }
                    group("Kind") { chips([false, true], $moves) { $0 ? "Video" : "Picture" } }
                    group("Shape") { chips(PosterStyle.Shape.allCases, $style.shape) }
                    group("Background") { chips([true, false], $style.isDark) { $0 ? "Dark" : "Light" } }
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Code that opens it in Tidal", isOn: $style.showsCode)
                        if case .collection = item.kind { Toggle("Song list", isOn: $style.showsText) }
                        else if let lyrics, lyrics.lines.contains(where: { !$0.text.isEmpty }) { Toggle("Lyrics", isOn: $style.showsText) }
                    }.toggleStyle(.switch).controlSize(.small).tint(Color(white: 0.5))
                    TextField("Add a note", text: $style.note).textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 32).background(Color.hover, in: .capsule)
                        .onChange(of: style.note) { if style.note.count > 80 { style.note = String(style.note.prefix(80)) } }
                    if style.showsText, let lyrics { group("Pick up to \(Self.mostLines) lines") { lines(lyrics) } }
                }.font(.ui(size: 13))
            }
            HStack(spacing: 8) {
                SharePicker { await file() }
                if !moves, !isRecap { Button("Copy") { if let d = png() { NSPasteboard.general.clearContents(); NSPasteboard.general.setData(d, forType: .png); model.notice = Notice(text: "Poster copied.") } }.buttonStyle(GlassButtonStyle(height: 34)) }
                Button("Save") { save() }.buttonStyle(GlassButtonStyle(height: 34))
                if isRecap, !moves { Button("Save All") { saveAll() }.buttonStyle(GlassButtonStyle(height: 34)) }
                Menu {
                    if let link = content?.link { Button("Copy Tidal Link") { model.copyLink(link) } }
                    if let any { Button("Copy Link for Any Music App") { model.copyLink(any) } }
                    if let track { Button("Copy Song and Artist") { Share.copy("\(track.title) by \(track.artist)") } }
                } label: { Image(systemName: "link").font(.ui(size: 13, weight: .semibold)) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Copy a link").help("Copy a link")
            }.disabled(content == nil || progress != nil)
            if let progress { HStack(spacing: 10) { ProgressView(value: progress).tint(Color.ink).accessibilityLabel("Making the video"); Button("Cancel") { making?.cancel() }.buttonStyle(.plain).font(.ui(size: 12, weight: .medium)) } }
            else if moves { Text("The video has no sound.").font(.ui(size: 11)).foregroundStyle(Color.inkSoft) }
        }.padding(.vertical, 22).padding(.trailing, 24)
    }
    private var any: URL? { switch item.kind { case .song(let t), .lyrics(let t, _, _): ShareLinks.anywhere(t); case .collection(let c, _): ShareLinks.anywhere(c); case .recap: nil } }

    private func group<V: View>(_ title: String, @ViewBuilder _ v: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(title).font(.ui(size: 11, weight: .semibold)).foregroundStyle(Color.inkSoft); v() }
    }
    private func chips<T: RawRepresentable & Hashable>(_ all: [T], _ value: Binding<T>) -> some View where T.RawValue == String { chips(all, value) { $0.rawValue } }
    private func chips<T: Hashable>(_ all: [T], _ value: Binding<T>, _ name: @escaping (T) -> String) -> some View {
        HStack(spacing: 4) { ForEach(all, id: \.self) { v in
            let on = value.wrappedValue == v
            Button { withAnimation(.smooth(duration: 0.25)) { value.wrappedValue = v } } label: {
                Text(name(v)).font(.ui(size: 12, weight: .medium)).lineLimit(1).fixedSize().foregroundStyle(on ? Color.canvas : Color.ink).padding(.horizontal, 11).frame(height: 28).background(on ? Color.ink : Color.hover, in: .capsule).contentShape(.capsule)
            }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
        } }
    }
    private func lines(_ l: Lyrics) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) { ForEach(l.lines.filter { !$0.text.isEmpty }) { line in
                    let on = picked.contains(line.id)
                    Button { if on { picked.remove(line.id) } else if picked.count < Self.mostLines { picked.insert(line.id) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.ink : Color.inkSoft); Text(line.text).frame(maxWidth: .infinity, alignment: .leading) }
                            .font(.ui(size: 12, weight: on ? .semibold : .regular)).padding(.vertical, 5).padding(.horizontal, 8).contentShape(.rect)
                    }.buttonStyle(.plain).disabled(!on && picked.count >= Self.mostLines).id(line.id).accessibilityAddTraits(on ? .isSelected : [])
                } }.padding(4)
            }.frame(height: 170).background(Color.hover, in: .rect(cornerRadius: 12)).onAppear { if let first = picked.min() { proxy.scrollTo(first, anchor: .center) } }
        }
    }

    // MARK: Making it
    private func prepare() async {
        style.look = .init(rawValue: savedLook) ?? .glow; style.shape = .init(rawValue: savedShape) ?? .story
        style.isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if case .recap(let s, let title) = item.kind { await prepare(s, title); return }
        var c: PosterContent; let art: Artwork
        switch item.kind {
        case .song(let t), .lyrics(let t, _, _):
            c = PosterContent(title: t.title, subtitle: t.artist, detail: t.album, link: ShareLinks.tidal(t)); art = t.artwork
        case .collection(let l, let songs):
            c = PosterContent(title: l.title, subtitle: l.kind == .album ? l.subtitle : songs.count == 1 ? "1 song" : "\(songs.count) songs", detail: l.year ?? "", link: ShareLinks.tidal(l)); art = l.artwork
            c.songs = songs.prefix(12).map { ($0.title, $0.artist) }; c.songCount = songs.count
        case .recap: return
        }
        if case .lyrics(_, let l, let from) = item.kind { style.showsText = true; picked = Set(l.lines.filter { $0.id >= from && !$0.text.isEmpty }.prefix(2).map(\.id)) }
        else if let lyrics { picked = Set(lyrics.lines.filter { !$0.text.isEmpty }.prefix(2).map(\.id)) }
        content = await colored(c, art)
    }
    private func colored(_ c: PosterContent, _ art: Artwork) async -> PosterContent {
        var c = c; c.cover = await CoverImage.load(art, .large)
        if let s = await SoftImage.load(art) { c.soft = s.image; c.brightness = s.brightness }
        return c
    }
    private var isRecap: Bool { if case .recap = item.kind { true } else { false } }
    private func prepare(_ s: ListeningStats, _ title: String) async {
        if style.look != .mono { style.look = .glow }
        style.showsText = true
        guard let song = s.songs.first?.item, let artist = s.artists.first?.item else { return }
        var c = PosterContent(title: title, subtitle: "", link: ShareLinks.tidal(song)), made: [RecapPage: PosterContent] = [:]
        c.recap = .init(minutes: s.minutes, plays: s.plays, artist: artist.name, song: song.title, album: s.albums.first?.item.title ?? song.album)
        made[.overview] = await colored(c, song.artwork); c.recap = nil
        func plays(_ n: Int) -> String { n == 1 ? "1 play" : "\(n) plays" }
        c.title = "Top songs"; c.subtitle = title; c.songs = s.songs.prefix(10).map { ($0.item.title, $0.item.artist) }; made[.songs] = await colored(c, song.artwork)
        c.title = "Top artists"; c.songs = s.artists.prefix(10).map { ($0.item.name, plays($0.plays)) }; c.link = ShareLinks.tidal(artist); made[.artists] = await colored(c, model.library.artists.first { $0.id == artist.id }?.artwork ?? artist.artwork)
        if let album = s.albums.first?.item { c.title = "Top albums"; c.songs = s.albums.prefix(10).map { ($0.item.title, $0.item.subtitle) }; c.link = ShareLinks.tidal(album); made[.albums] = await colored(c, album.artwork) }
        pages = made; content = made[page]
    }
    private func with(_ c: PosterContent) -> PosterContent {
        var c = c
        if let lyrics {
            let lines = lyrics.lines.filter { picked.contains($0.id) }; c.lines = lines.map(\.text)
            // Lines light up as they do in the song, but a long gap between them is cut short.
            var at = 0.7, last: Double?
            c.lineTimes = lines.enumerated().map { n, l in if n > 0 { at += last.flatMap { a in l.time.map { min(max($0 - a, 0.6), 5) } } ?? 1.8 }; last = l.time; return at }
        }
        return c
    }
    private func length(_ c: PosterContent) -> Double { style.showsText && !c.lines.isEmpty ? min(max((c.lineTimes.last ?? 0) + 3.5, 6), 24) : 8 }
    private func png(_ other: PosterContent? = nil) -> Data? {
        guard let content = other ?? content else { return nil }
        let r = ImageRenderer(content: PosterView(content: with(content), style: style)); r.scale = 3; r.isOpaque = true
        return r.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
    private func name(_ kind: String, _ c: PosterContent? = nil) -> String { "\((c ?? content)?.title ?? "Poster") poster.\(kind)".replacing(/[\/:]/, with: "-") }
    /// A temporary copy, for sharing and dragging out.
    private func temporary(_ kind: String) -> URL? {
        let folder = URL.temporaryDirectory.appending(path: "WavePosters")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); return folder.appending(path: name(kind)) } catch { return nil }
    }
    private func picture() -> URL? { guard let d = png(), let u = temporary("png") else { return nil }; do { try d.write(to: u); return u } catch { return nil } }
    private func file() async -> URL? {
        guard moves else { return picture() }
        guard let u = temporary("mp4") else { return nil }
        return await video(to: u) ? u : nil
    }
    private func video(to url: URL) async -> Bool {
        guard let content, progress == nil else { return false }
        let c = with(content), style = style, seconds = length(c)
        progress = 0
        let work = Task { () -> Bool in
            do { try await PosterVideo.write(c, style, seconds: seconds, to: url) { progress = $0 }; return true }
            catch { if !(error is CancellationError) { model.notice = Notice(text: "Couldn't make the video.") }; return false }
        }
        making = Task { await withTaskCancellationHandler { _ = await work.value } onCancel: { work.cancel() } }
        defer { progress = nil; making = nil }
        return await work.value
    }
    private func save() {
        let moves = moves, p = NSSavePanel(); p.allowedContentTypes = [moves ? .mpeg4Movie : .png]; p.nameFieldStringValue = name(moves ? "mp4" : "png")
        p.begin { r in
            guard r == .OK, let u = p.url else { return }
            if moves { Task { if await video(to: u) { model.notice = Notice(text: "Video saved.") } } }
            else { do { try png()?.write(to: u); model.notice = Notice(text: "Poster saved.") } catch { model.notice = Notice(text: "Couldn't save the poster there.") } }
        }
    }
    private func saveAll() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Save Here"
        p.begin { r in
            guard r == .OK, let folder = p.url else { return }
            do {
                for page in RecapPage.allCases { if let c = pages[page], let d = png(c) { try d.write(to: folder.appending(path: page == .overview ? name("png", c) : name("png", c).replacing("Top", with: "\(pages[.overview]?.title ?? "My") top")), options: .withoutOverwriting) } }
                model.notice = Notice(text: "Posters saved.")
            } catch { model.notice = Notice(text: (error as? CocoaError)?.code == .fileWriteFileExists ? "Those posters are already in that folder." : "Couldn't save the posters there.") }
        }
    }
    private func close() { model.share = nil }
}

/// Opens the Mac's own share menu: Messages, AirDrop, Mail and so on.
private struct SharePicker: View {
    var file: () async -> URL?
    @State private var anchor = NSView()
    var body: some View {
        Button { Task { if let u = await file() { NSSharingServicePicker(items: [u]).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY) } } } label: { Label("Share", systemImage: "square.and.arrow.up") }
            .buttonStyle(GlassButtonStyle(isMain: true, height: 34)).background(Anchor(view: anchor))
    }
    private struct Anchor: NSViewRepresentable { var view: NSView; func makeNSView(context: Context) -> NSView { view }; func updateNSView(_ v: NSView, context: Context) {} }
}
