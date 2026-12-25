import SwiftUI
import WaveCore

struct Page: View {
    @Environment(AppModel.self) private var model
    var route: Route
    var body: some View {
        ScrollView {
            content.padding(.horizontal, 28).padding(.top, 8).padding(.bottom, model.prefs.playerHeight + 48).frame(maxWidth: 1500, alignment: .leading).frame(maxWidth: .infinity)
                .background(alignment: .top) { if model.prefs.glowAmount > 0.01, let cover { Glow(artwork: cover).opacity(min(1, model.prefs.glowAmount * 0.8)).frame(height: 460).mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                    .mask(LinearGradient(colors: [.black, model.panel == nil ? .black : .clear], startPoint: .init(x: 0.6, y: 0), endPoint: .trailing)).padding(.top, -80) } }
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
    }
    /// The cover whose colors light the top of the page.
    var cover: Artwork? {
        switch route { case .collection(let c): c.artwork; case .artist(let a): model.contents(of: a).artist?.artwork ?? a.artwork; default: nil }
    }
    @ViewBuilder var content: some View {
        switch route {
        case .home, .songs, .albums, .artists, .playlists: 
            if model.account != .signedIn { ConnectLibrary() } else if !model.library.isEmpty { library }
            else if model.isLoadingLibrary { Loading() }
            else { ContentUnavailableView("Your library is empty", systemImage: "music.note.house", description: Text("Search for music you love and it will show up here.")).frame(maxWidth: .infinity, minHeight: 440) }
        case .search: SearchPage()
        case .stats: StatsPage()
        case .collection(let c): CollectionPage(item: c)
        case .artist(let a): ArtistPage(artist: a)
        }
    }
    @ViewBuilder var library: some View {
        switch route {
        case .home: HomePage()
        case .songs: SongsPage()
        case .albums: CollectionsPage(title: "Albums", items: model.library.albums)
        case .playlists: CollectionsPage(title: "Playlists", items: model.library.playlists)
        case .artists: ArtistsPage()
        default: EmptyView()
        }
    }
}
struct Loading: View { var body: some View { ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 200).accessibilityLabel("Loading") } }
struct Failed: View {
    var text: String, retry: () -> Void
    var body: some View { ContentUnavailableView { Label("Couldn't load this", systemImage: "wifi.exclamationmark") } description: { Text(text) } actions: { Button("Try Again", action: retry).buttonStyle(SolidButtonStyle()) }.frame(maxWidth: .infinity) }
}
struct ConnectLibrary: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ContentUnavailableView {
            Label("Connect your Tidal library", systemImage: "music.note.house")
        } description: {
            Text(detail)
        } actions: {
            switch model.account {
            case .notSetUp, .signedIn: EmptyView()
            case .restoring, .connecting: ProgressView().controlSize(.small)
            case .signedOut, .failed: Button("Connect") { model.connectLibrary() }.buttonStyle(SolidButtonStyle())
            }
        }.frame(maxWidth: .infinity, minHeight: 440)
    }
    var detail: String {
        switch model.account {
        case .notSetUp: "Add your Tidal client ID to Config.local.json, then build Wave again."
        case .restoring: "Opening your saved sign-in. If macOS asks about your keychain, choose Always Allow."
        case .connecting: "Finish signing in on Tidal's page."
        case .failed(let why): why
        default: "Sign in on Tidal's own page to see your songs, albums, playlists and mixes. Wave never sees your password."
        }
    }
}
/// A page title with a filter field and a sort menu.
struct LibraryHeader<S: RawRepresentable & CaseIterable & Hashable>: View where S.RawValue == String, S.AllCases: RandomAccessCollection {
    var title: String
    @Binding var filter: String
    @Binding var sort: S
    var body: some View {
        HStack(spacing: 10) {
            PageTitle(title); Spacer()
            HStack(spacing: 6) { Image(systemName: "line.3.horizontal.decrease").foregroundStyle(Color.inkSoft); TextField("Filter", text: $filter).textFieldStyle(.plain).frame(width: 130) }
                .font(.ui(size: 12)).padding(.horizontal, 12).frame(height: 30).surface(.capsule)
            Menu { Picker("Sort", selection: $sort) { ForEach(S.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline).labelsHidden() } label: { Text(sort.rawValue).font(.ui(size: 12)) }
                .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 12).frame(height: 30).surface(.capsule, interactive: true).accessibilityLabel("Sort by \(sort.rawValue)")
        }
    }
}
struct SongsPage: View {
    enum Sort: String, CaseIterable { case added = "Recently added", title = "Title", artist = "Artist", album = "Album", length = "Length" }
    @Environment(AppModel.self) private var model
    @State private var filter = ""
    @State private var sort = Sort.added
    var tracks: [Track] {
        let all = filter.isEmpty ? model.library.tracks : model.library.tracks.filter { t in [t.title, t.artist, t.album].contains { $0.localizedCaseInsensitiveContains(filter) } }
        func by(_ k: (Track) -> String) -> [Track] { all.sorted { k($0).localizedStandardCompare(k($1)) == .orderedAscending } }
        return switch sort { case .added: all; case .title: by(\.title); case .artist: by(\.artist); case .album: by(\.album); case .length: all.sorted { $0.duration < $1.duration } }
    }
    var body: some View {
        let shown = tracks
        VStack(alignment: .leading, spacing: 20) {
            LibraryHeader(title: "Songs", filter: $filter, sort: $sort)
            if shown.isEmpty { ContentUnavailableView(filter.isEmpty ? "No liked songs yet" : "No matches", systemImage: "music.note").frame(maxWidth: .infinity, minHeight: 300) } else { PlayRow(tracks: shown); TrackList(tracks: shown) }
        }
    }
}
struct CollectionsPage: View {
    enum Sort: String, CaseIterable { case added = "Recently added", title = "Title", by = "Artist" }
    var title: String, items: [WaveCore.Collection]
    @State private var filter = ""
    @State private var sort = Sort.added
    var body: some View {
        let all = filter.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(filter) || $0.subtitle.localizedCaseInsensitiveContains(filter) }
        let shown = switch sort { case .added: all; case .title: all.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }; case .by: all.sorted { $0.subtitle.localizedStandardCompare($1.subtitle) == .orderedAscending } }
        VStack(alignment: .leading, spacing: 20) {
            LibraryHeader(title: title, filter: $filter, sort: $sort)
            if shown.isEmpty { ContentUnavailableView(filter.isEmpty ? "No \(title.lowercased()) yet" : "No matches", systemImage: "square.stack").frame(maxWidth: .infinity, minHeight: 300) } else { CardGrid(items: shown) }
        }
    }
}
struct ArtistsPage: View {
    enum Sort: String, CaseIterable { case added = "Recently added", name = "Name" }
    @Environment(AppModel.self) private var model
    @State private var filter = ""
    @State private var sort = Sort.added
    var body: some View {
        let all = filter.isEmpty ? model.library.artists : model.library.artists.filter { $0.name.localizedCaseInsensitiveContains(filter) }
        VStack(alignment: .leading, spacing: 20) {
            LibraryHeader(title: "Artists", filter: $filter, sort: $sort)
            if all.isEmpty { ContentUnavailableView(filter.isEmpty ? "No followed artists yet" : "No matches", systemImage: "music.microphone").frame(maxWidth: .infinity, minHeight: 300) } else { ArtistGrid(artists: sort == .added ? all : all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) }
        }
    }
}
struct ArtistGrid: View {
    var artists: [Artist]
    var body: some View { LazyVGrid(columns: [.init(.adaptive(minimum: 140, maximum: 200), spacing: 20)], spacing: 24) { ForEach(artists) { ArtistCard(artist: $0) } } }
}
struct SectionTitle: View { var text: String; init(_ t: String) { text = t }; var body: some View { Text(text).font(.ui(size: 19, weight: .bold)).tracking(-0.2).accessibilityAddTraits(.isHeader) } }

/// Right-click actions for an album, playlist or mix.
struct CollectionMenu: View {
    @Environment(AppModel.self) private var model
    var item: WaveCore.Collection
    var body: some View {
        Button("Play") { model.play(item) }; Button("Shuffle") { model.play(item, shuffled: true) }
        Divider()
        Button(model.local.isPinned(.collection(item)) ? "Unpin" : "Pin") { model.local.togglePin(.collection(item)) }
        if item.kind == .playlist, model.library.playlists.contains(where: { $0.id == item.id }) {
            let now = model.local.folder(of: item.id)
            Menu("Folder") {
                ForEach(model.local.folders) { f in Button { model.local.move(playlist: item.id, to: f.id) } label: { if f.id == now?.id { Label(f.name, systemImage: "checkmark") } else { Text(f.name) } } }
                if now != nil { Button("Take Out of Folder") { model.local.move(playlist: item.id, to: nil) } }
                Divider(); Button("New Folder…") { model.folderPrompt = .create(item) }
            }
        }
        if item.isEditable || (model.isSample && item.kind == .playlist) { Button("Find Repeated Songs…") { model.cleaning = item } }
        if !model.isSample {
            Divider()
            if item.isEditable { Button("Rename…") { model.prompt = .rename(item) }; Button("Delete Playlist…") { model.prompt = .delete(item) } }
            else { Button(model.isSaved(item) ? "Remove from Library" : "Add to Library") { model.toggleSaved(item) } }
        }
        Divider()
        Menu("Share") {
            Button("Make a Poster…") { Task { await model.sharePoster(of: item) } }; Divider()
            Button("Copy Tidal Link") { model.copyLink(ShareLinks.tidal(item)) }
            if let any = ShareLinks.anywhere(item) { Button("Copy Link for Any Music App") { model.copyLink(any) } }
        }
    }
}
struct PageTitle: View {
    var text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.ui(size: 32, weight: .bold)).tracking(-0.7).accessibilityAddTraits(.isHeader) }
}

struct HomePage: View {
    @Environment(AppModel.self) private var model
    var greeting: String { if !model.prefs.greeting.isEmpty { return model.prefs.greeting }; return switch Calendar.current.component(.hour, from: .now) { case 5..<12: "Good morning"; case 12..<18: "Good afternoon"; default: "Good evening" } }
    var body: some View {
        let p = model.prefs
        VStack(alignment: .leading, spacing: 34) {
            let shown = p.homeOrder.filter { !p.homeHidden.contains($0) }.compactMap(Preferences.HomeSection.init), n = Int(p.shelfCount)
            PageTitle(p.showsGreeting ? greeting : "Home").padding(.bottom, shown.first == .tiles ? -16 : 0)
            ForEach(shown, id: \.self) { s in
                switch s {
                case .tiles: GlassEffectContainer(spacing: 4) { LazyVGrid(columns: [.init(.adaptive(minimum: 210), spacing: 12)], spacing: 12) { ForEach(model.library.playlists.prefix(Int(p.tileCount))) { QuickTile(item: $0) } } }
                case .pins: if !model.local.pins.isEmpty { pinned }
                case .mixes: shelf("Made for you", Array(model.library.mixes.prefix(n)))
                case .recent: shelf("Recently played", Array(model.recentAlbums.prefix(n)))
                case .added: shelf("Recently added", Array(model.library.albums.prefix(n)))
                }
            }
        }
    }
    var pinned: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Pinned")
            ScrollView(.horizontal, showsIndicators: false) { LazyHStack(alignment: .top, spacing: 18) { ForEach(model.local.pins) { p in
                Group { switch p { case .collection(let c): CollectionCard(item: c); case .artist(let a): ArtistCard(artist: a) } }.frame(width: model.prefs.cardWidth)
            } } }.scrollClipDisabled()
        }
    }
    @ViewBuilder func shelf(_ title: String, _ items: [WaveCore.Collection]) -> some View {
        if !items.isEmpty { VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title)
            ScrollView(.horizontal, showsIndicators: false) { LazyHStack(alignment: .top, spacing: 18) { ForEach(items) { CollectionCard(item: $0).frame(width: model.prefs.cardWidth) } } }.scrollClipDisabled()
        } }
    }
}
struct QuickTile: View {
    @Environment(AppModel.self) private var model
    var item: WaveCore.Collection
    @State private var hovering = false
    var body: some View {
        Button { model.open(.collection(item)) } label: {
            HStack(spacing: 12) {
                ArtworkView(artwork: item.artwork, radius: 0, size: .small).frame(width: 54)
                Text(item.title).font(.ui(size: 13, weight: .semibold)).lineLimit(1); Spacer(minLength: 0)
            }.background(hovering ? Color.hover : .clear).clipShape(.rect(cornerRadius: 12, style: .continuous)).surface(.rect(cornerRadius: 12, style: .continuous), interactive: true)
        }.buttonStyle(.plain).onHover { hovering = $0; if $0 { model.warm(item) } }
    }
}
struct CardGrid: View {
    @Environment(AppModel.self) private var model
    var items: [WaveCore.Collection]
    var body: some View { LazyVGrid(columns: [.init(.adaptive(minimum: model.prefs.cardWidth - 18, maximum: model.prefs.cardWidth + 62), spacing: 20, alignment: .top)], spacing: 26) { ForEach(items) { CollectionCard(item: $0) } } }
}
struct CollectionCard: View {
    @Environment(AppModel.self) private var model
    var item: WaveCore.Collection
    @State private var hovering = false
    var body: some View {
        Button { model.open(.collection(item)) } label: {
            VStack(alignment: .leading, spacing: 3) {
                ArtworkView(artwork: item.artwork, radius: 10, size: model.prefs.cardWidth > 230 ? .big : .card).padding(.bottom, 6)
                Text(item.title).font(.ui(size: 13, weight: .semibold)).lineLimit(1)
                Text(item.subtitle).font(.ui(size: 12)).foregroundStyle(Color.inkSoft).lineLimit(1)
            }.contentShape(.rect)
        }.buttonStyle(.plain)
        .overlay(alignment: .top) {
            Color.clear.aspectRatio(1, contentMode: .fit).overlay(alignment: .bottomTrailing) {
                if hovering { CardPlayButton { model.play(item) }.padding(10).transition(.opacity.combined(with: .offset(y: 4))) }
            }
        }
        .onHover { h in withAnimation(.smooth(duration: 0.18)) { hovering = h }; if h { model.warm(item) } }
        .accessibilityAction(named: "Play") { model.play(item) }.contextMenu { CollectionMenu(item: item) }
    }
}
/// Glass, because it floats over the cover.
struct CardPlayButton: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "play.fill").font(.ui(size: 16, weight: .bold)).frame(width: 40, height: 40).contentShape(.circle) }
            .buttonStyle(.plain).surface(.circle, interactive: true).help("Play").accessibilityLabel("Play")
    }
}
struct ArtistCard: View {
    @Environment(AppModel.self) private var model
    var artist: Artist
    var body: some View {
        Button { model.open(.artist(artist)) } label: { VStack(spacing: 10) { ArtworkView(artwork: artist.artwork, radius: 200); Text(artist.name).font(.ui(size: 13, weight: .semibold)).lineLimit(1) } }.buttonStyle(.plain)
            .contextMenu { Button(model.local.isPinned(.artist(artist)) ? "Unpin" : "Pin") { model.local.togglePin(.artist(artist)) } }
    }
}
struct CollectionPage: View {
    @Environment(AppModel.self) private var model
    var item: WaveCore.Collection
    var body: some View {
        let c = model.contents(of: item), minutes = Int(c.tracks.reduce(0) { $0 + $1.duration } / 60)
        VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .bottom, spacing: 26) {
                ArtworkView(artwork: item.artwork, radius: 14).frame(width: 210)
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(.ui(size: 38, weight: .bold)).tracking(-1).lineLimit(2).minimumScaleFactor(0.6)
                    if item.kind == .album || model.isSample { Text(item.subtitle).font(.ui(size: 15, weight: .medium)) }
                    Text(c.isLoading ? "Loading…" : [item.year, c.tracks.count == 1 ? "1 song" : "\(c.tracks.count) songs", minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"].compactMap(\.self).joined(separator: ", ")).font(.ui(size: 13)).foregroundStyle(Color.inkSoft)
                    HStack(spacing: 10) {
                        PlayRow(play: { model.play(item) }, shuffle: { model.play(item, shuffled: true) }).disabled(c.tracks.isEmpty)
                        if !model.isSample { Menu { CollectionMenu(item: item) } label: { Image(systemName: "ellipsis").font(.ui(size: 13, weight: .semibold)) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More") }
                        Button { Task { await model.sharePoster(of: item) } } label: { Label("Share", systemImage: "square.and.arrow.up") }.buttonStyle(GlassButtonStyle()).disabled(c.tracks.isEmpty)
                    }.padding(.top, 10)
                }
            }
            if let why = c.error { Failed(text: why) { Task { await model.load(item, again: true) } } }
            else if !c.tracks.isEmpty { TrackList(tracks: c.tracks, numbered: item.kind == .album, playlist: item.isEditable || (model.isSample && item.kind == .playlist) ? item : nil) }
            if c.isLoading { Loading() }
            else if c.tracks.isEmpty, c.error == nil { ContentUnavailableView("No songs here yet", systemImage: "music.note.list", description: Text(item.isEditable ? "Right-click any song and choose Add to Playlist." : "")).frame(maxWidth: .infinity) }
        }.task(id: item.id) { await model.load(item) }
    }
}
struct PlayRow: View {
    @Environment(AppModel.self) private var model
    var tracks: [Track] = []
    var play: (() -> Void)?, shuffle: (() -> Void)?
    var body: some View {
        HStack(spacing: 10) {
            Button { if let play { play() } else { model.play(tracks) } } label: { Label("Play", systemImage: "play.fill") }.buttonStyle(GlassButtonStyle(isMain: true))
            Button { if let shuffle { shuffle() } else { model.playMixed(tracks) } } label: { Label("Shuffle", systemImage: "shuffle") }.buttonStyle(GlassButtonStyle())
        }
    }
}
struct ArtistPage: View {
    @Environment(AppModel.self) private var model
    var artist: Artist
    var body: some View {
        let c = model.contents(of: artist), shown = c.artist ?? artist
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 26) {
                ArtworkView(artwork: shown.artwork, radius: 200).frame(width: 170)
                VStack(alignment: .leading, spacing: 16) {
                    Text(shown.name).font(.ui(size: 44, weight: .bold)).tracking(-1.2)
                    HStack(spacing: 10) {
                        PlayRow(tracks: c.tracks).disabled(c.tracks.isEmpty)
                        if !model.isSample { Button { model.openRadio(artist: artist) } label: { Label("Radio", systemImage: "dot.radiowaves.left.and.right") }.buttonStyle(GlassButtonStyle()) }
                        let pin = LocalLibrary.Pin.artist(shown), isPinned = model.local.isPinned(pin)
                        Button { model.local.togglePin(pin) } label: { Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") }.buttonStyle(GlassButtonStyle())
                        Button { model.copyLink(ShareLinks.tidal(shown)) } label: { Label("Copy Link", systemImage: "link") }.buttonStyle(GlassButtonStyle())
                    }
                }
            }
            if c.isLoading { Loading() } else if let why = c.error { Failed(text: why) { Task { await model.load(artist) } } }
            if !c.tracks.isEmpty { SectionTitle("Top songs"); TrackList(tracks: Array(c.tracks.prefix(5)), playAll: c.tracks) }
            let long = c.albums.filter { !$0.isShort }, short = c.albums.filter(\.isShort)
            if !long.isEmpty { SectionTitle("Albums"); CardGrid(items: long) }
            if !short.isEmpty { SectionTitle("Singles and EPs"); CardGrid(items: short) }
        }.task(id: artist.id) { await model.load(artist) }
    }
}
/// Everything you can do with a song, for right-click and the "…" button.
struct TrackMenu: View {
    @Environment(AppModel.self) private var model
    var track: Track, playlist: WaveCore.Collection?
    var body: some View {
        let t = track
        Button("Play Next") { model.engine.enqueue([t], at: .next, startingAt: 0) }; Button("Add to Queue") { model.engine.enqueue([t], at: .last, startingAt: 0) }
        if !model.isSample, model.account == .signedIn {
            Divider()
            Button(model.isLiked(t) ? "Unlike" : "Like") { model.toggleLike(t) }
            Menu("Add to Playlist") {
                Button("New Playlist…") { model.prompt = .create([t]) }; Divider()
                ForEach(model.editablePlaylists) { p in Button(p.title) { model.add([t], to: p) } }
            }
            if let playlist { 
                    let all = model.contents(of: playlist).tracks, at = all.firstIndex { $0.entryID == t.entryID }
                    if let at, let entry = t.entryID {
                        Button("Move Up") { model.move(entry: entry, onto: all[at - 1], in: playlist) }.disabled(at == 0)
                        Button("Move Down") { model.move(entry: entry, onto: all[at + 1], in: playlist) }.disabled(at + 1 >= all.count)
                    }
                    Button("Remove from This Playlist") { model.remove(t, from: playlist) }
                }
            Button("Go to Song Radio") { model.openRadio(track: t) }
        }
        Menu("Share") {
            Button("Make a Poster…") { model.share = .song(t) }; Divider()
            Button("Copy Tidal Link") { model.copyLink(ShareLinks.tidal(t)) }
            Button("Copy Link for Any Music App") { model.copyLink(ShareLinks.anywhere(t)) }
            Button("Copy Song and Artist") { Share.copy("\(t.title) by \(t.artist)") }
        }
        Divider()
        if let a = model.album(of: t) { Button("Go to Album") { model.open(.collection(a)) } }
        if let a = model.artist(of: t) { Button("Go to Artist") { model.open(.artist(a)) } }
    }
}
struct SearchPage: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool
    var body: some View {
        @Bindable var model = model
        let q = model.searchText.trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 26) {
            TextField("Songs, albums, artists", text: $model.searchText).textFieldStyle(.plain).font(.ui(size: 32, weight: .bold)).focused($focused).onAppear { focused = true }
            if model.account != .signedIn { ConnectLibrary() }
            else if q.isEmpty { if !model.library.albums.isEmpty { SectionTitle("Your albums"); CardGrid(items: Array(model.library.albums.prefix(24))) } }
            else {
                if !model.suggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { ForEach(model.suggestions.prefix(8), id: \.self) { s in
                        Button { model.searchText = s } label: { Text(s) }.buttonStyle(GlassButtonStyle(height: 30))
                    } } }
                }
                if let why = model.searchError { Failed(text: why) { Task { await model.search() } } }
                else if let r = model.found {
                    if r.isEmpty { ContentUnavailableView.search(text: q).frame(maxWidth: .infinity) }
                    if !r.tracks.isEmpty { SectionTitle("Songs"); TrackList(tracks: Array(r.tracks.prefix(6)), playAll: r.tracks) }
                    if !r.artists.isEmpty { SectionTitle("Artists"); ArtistGrid(artists: Array(r.artists.prefix(6))) }
                    if !r.albums.isEmpty { SectionTitle("Albums"); CardGrid(items: Array(r.albums.prefix(12))) }
                    if !r.playlists.isEmpty { SectionTitle("Playlists"); CardGrid(items: Array(r.playlists.prefix(12))) }
                } else { Loading() }
            }
        }.task(id: model.searchText) { await model.search() }
    }
}
