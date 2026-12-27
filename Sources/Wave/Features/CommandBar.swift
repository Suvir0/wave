import SwiftUI
import WaveCore

struct CommandBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var text = ""
    @State private var selection = 0
    @FocusState private var focused: Bool
    struct Item: Identifiable { var id: String; var icon: String; var title: String; var detail: String; var run: () -> Void }
    var items: [Item] {
        var all: [Item] = [
            .init(id: "play", icon: "playpause", title: model.player.isPlaying ? "Pause" : "Play", detail: "⌘P") { model.playPause() },
            .init(id: "next", icon: "forward", title: "Next song", detail: "⌘→") { model.engine.next() },
            .init(id: "like", icon: model.player.isLiked ? "heart.fill" : "heart", title: model.player.isLiked ? "Unlike this song" : "Like this song", detail: "⌘D") { model.engine.toggleLike() },
            .init(id: "stage", icon: "rectangle.inset.filled", title: "Now playing", detail: "⇧⌘F") { withAnimation(.smooth(duration: 0.4)) { model.isStageOpen = true } },
            .init(id: "mini", icon: "pip", title: "Mini player", detail: "") { openWindow(id: "mini") },
            .init(id: "share", icon: "square.and.arrow.up", title: "Share this song", detail: "⇧⌘S") { if let t = model.player.current { model.share = .song(t) } },
            .init(id: "ambient", icon: "sparkles.tv", title: "Ambient mode", detail: "⇧⌘A") { model.overlays.toggleAmbient() },
            .init(id: "floating", icon: "captions.bubble", title: model.prefs.floatingLyrics ? "Hide floating lyrics" : "Show floating lyrics", detail: "⇧⌘L") { model.prefs.floatingLyrics.toggle() },
            .init(id: "settings", icon: "gearshape", title: "Settings", detail: "⌘,") { openSettings() },
            .init(id: "theme", icon: "circle.lefthalf.filled", title: "Switch light and dark", detail: "") { model.theme = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .light : .dark },
        ]
        guard !text.isEmpty else { return Array(all.prefix(10)) }
        all.append(.init(id: "stats", icon: "chart.bar", title: "Stats", detail: "") { model.root = .stats; model.path = []; model.isStageOpen = false })
        all.append(.init(id: "saveq", icon: "bookmark", title: "Save this queue", detail: "") { model.folderPrompt = .queue })
        for m in [15, 30, 60] { all.append(.init(id: "sleep\(m)", icon: "moon", title: "Sleep in \(m) minutes", detail: "") { model.setSleep(.at(.now + TimeInterval(m * 60))) }) }
        all.append(.init(id: "sleepend", icon: "moon", title: "Sleep after this song", detail: "") { model.setSleep(.songEnd) })
        all += model.local.queues.map { q in .init(id: "q\(q.id)", icon: "bookmark", title: "Resume \(q.name)", detail: "\(q.tracks.count) songs") { model.resume(q) } }
        func hit(_ s: String) -> Bool { s.localizedCaseInsensitiveContains(text) }
        if let now = model.player.current {
            if model.canUseTidal, now.isTidals { all.append(.init(id: "radio", icon: "dot.radiowaves.left.and.right", title: "Go to song radio", detail: now.title) { model.openRadio(track: now) }) }
            all += model.editablePlaylists.map { p in .init(id: "add" + p.id, icon: "text.badge.plus", title: "Add to \(p.title)", detail: now.title) { model.add([now], to: p) } }
        }
        all = all.filter { hit($0.title) }
        all += (model.all.playlists + model.all.albums + model.all.mixes).lazy.filter { hit($0.title) }.prefix(4).map { c in .init(id: "c" + c.id, icon: "square.stack", title: c.title, detail: c.subtitle) { model.open(.collection(c)) } }
        all += model.all.artists.lazy.filter { hit($0.name) }.prefix(3).map { a in .init(id: "ar" + a.id, icon: "music.microphone", title: a.name, detail: "Artist") { model.open(.artist(a)) } }
        all += model.all.tracks.lazy.filter { hit($0.title) || hit($0.artist) }.prefix(5).map { t in .init(id: "t" + t.id, icon: "music.note", title: t.title, detail: t.artist) { model.play([t]) } }
        return Array(all.prefix(8)) + [.init(id: "search", icon: "magnifyingglass", title: model.account == .signedIn ? "Search Tidal for “\(text)”" : "Search for “\(text)”", detail: "") { model.searchText = text; model.root = .search; model.path = []; model.isStageOpen = false }]
    }
    var body: some View {
        let list = items
        ZStack(alignment: .top) {
            Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { close() }.accessibilityHidden(true)
            VStack(spacing: 0) {
                TextField("Search or run a command", text: $text).textFieldStyle(.plain).font(.ui(size: 20, weight: .medium)).padding(18).focused($focused)
                    .onKeyPress(.downArrow) { selection = min(selection + 1, max(0, list.count - 1)); return .handled }
                    .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
                    .onSubmit { if list.indices.contains(selection) { run(list[selection]) } }
                Divider()
                VStack(spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { n, item in
                        Button { run(item) } label: {
                            HStack(spacing: 12) { Image(systemName: item.icon).frame(width: 22); Text(item.title); Spacer(); Text(item.detail).foregroundStyle(Color.inkSoft) }
                                .font(.ui(size: 14)).lineLimit(1).padding(.horizontal, 12).frame(height: 38).background(n == selection ? Color.hover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
                        }.buttonStyle(.plain).onHover { if $0 { selection = n } }
                    }
                }.padding(8)
            }.frame(width: 560).surface(.rect(cornerRadius: 24), heavy: true).padding(.top, 110)
        }.onAppear { focused = true }.onChange(of: text) { selection = 0 }
    }
    func close() { model.isCommandBarOpen = false }
    func run(_ i: Item) { close(); i.run() }
}
