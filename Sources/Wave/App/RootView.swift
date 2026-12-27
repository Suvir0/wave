import SwiftUI
import WaveCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        @Bindable var model = model
        ZStack {
            NavigationSplitView {
                Sidebar().navigationSplitViewColumnWidth(min: 190, ideal: 216, max: 280)
            } detail: {
                HStack(spacing: 0) {
                    // A plain stack: NavigationStack would cover the player and side panel. Pages under the top keep their scroll position.
                    ZStack {
                        ForEach(Array(([model.root] + model.path).enumerated()), id: \.offset) { depth, route in
                            let isTop = depth == model.path.count
                            Page(route: route).id(route).opacity(isTop ? 1 : 0).allowsHitTesting(isTop).accessibilityHidden(!isTop)
                        }
                    }
                    .frame(minWidth: 420)
                    .overlay(alignment: .bottom) {
                        // Keeps the player readable over bright artwork.
                        let fade = LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .init(x: 0.5, y: 0.75))
                        ZStack {
                            Color.canvasEnd.opacity(model.prefs.picture ? 0.6 : 0.9)
                            // Something for the glass to pick up: the colors of the song that's playing.
                            if model.prefs.glowAmount > 0.01, let art = model.player.current?.artwork { Glow(artwork: art).opacity(min(1, model.prefs.glowAmount * 0.8)) }
                        }.mask(fade).frame(height: model.prefs.playerHeight + 68).allowsHitTesting(false)
                    }
                    .overlay(alignment: .bottom) { PlayerBar() }
                    if let panel = model.panel {
                        SidePanelView(panel: panel).frame(width: 300).transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .background { Backdrop() }
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        if !model.path.isEmpty { Button("Back", systemImage: "chevron.left") { model.path.removeLast() }.keyboardShortcut("[") }
                    }
                }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .overlay(alignment: .top) { StatusBanner().padding(.top, 60) }
                .animation(.smooth(duration: 0.3), value: model.panel)
            }
            .toolbarVisibility(model.isStageOpen ? .hidden : .automatic, for: .windowToolbar)
            .accessibilityHidden(model.isStageOpen).disabled(model.isStageOpen)
            if model.isStageOpen { StageView().transition(.move(edge: .bottom)).zIndex(1) }
            NoticeView().zIndex(3)
            if let item = model.share { ShareStudio(item: item).id(item.id).zIndex(2).transition(.opacity) }
            if model.isCommandBarOpen { CommandBar().zIndex(2).transition(.opacity) }
        }
        .modifier(PlaylistPrompts()).modifier(FolderPrompts())
        .sheet(item: $model.cleaning) { DuplicatesSheet(playlist: $0) }
        .onAppear { model.openMain = { openWindow(id: "main") } }
        .foregroundStyle(Color.ink).tint(Color.accent).environment(\.cornerScale, model.prefs.cornerScale).modifier(Motion())
        .onOpenURL { if $0.isFileURL { model.open(themeFile: $0) } }
        .animation(.smooth(duration: 0.2), value: model.share?.id)
        .animation(.smooth(duration: 0.15), value: model.isCommandBarOpen)
    }
}

/// A short message that goes away by itself.
struct NoticeView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack {
            Spacer()
            if let n = model.notice {
                HStack(spacing: 14) {
                    Text(n.text).font(.ui(size: 13, weight: .medium))
                    if let title = n.action { Button(title) { model.notice = nil; n.run() }.buttonStyle(SolidButtonStyle()) }
                }
                .padding(.horizontal, 18).padding(.vertical, 10).surface(.capsule, heavy: true)
                .padding(.bottom, 100).transition(.opacity.combined(with: .offset(y: 8))).id(n.id)
                .task(id: n.id) { // One notice can take another's place, and each needs its own time.
                    AccessibilityNotification.Announcement(n.text).post()
                    try? await Task.sleep(for: .seconds(n.action == nil ? 3 : 7))
                    if !Task.isCancelled, model.notice?.id == n.id { model.notice = nil }
                }
            }
        }.animation(.smooth(duration: 0.25), value: model.notice?.id)
    }
}

struct PlaylistPrompts: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    func body(content: Content) -> some View {
        let p = model.prompt
        func shows(_ on: Bool) -> Binding<Bool> { Binding(get: { on }, set: { if !$0 { model.prompt = nil } }) }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var creating = false, renaming: WaveCore.Collection?, deleting: WaveCore.Collection?, songs: [Track] = []
        switch p { case .create(let t): creating = true; songs = t; case .rename(let c): renaming = c; case .delete(let c): deleting = c; case nil: break }
        return content
            .onChange(of: p) { if case .rename(let c) = p { name = c.title } else { name = "" } }
            .alert("New Playlist", isPresented: shows(creating)) {
                TextField("Name", text: $name); Button("Cancel", role: .cancel) {}
                if model.canUseTidal { Button("Create on Tidal") { [songs] in model.createPlaylist(named: trimmed, adding: songs) }.disabled(trimmed.isEmpty) }
                Button(model.canUseTidal ? "Create on This Mac" : "Create") { [songs] in model.createOwnPlaylist(named: trimmed, adding: songs) }.disabled(trimmed.isEmpty)
            } message: { Text(model.canUseTidal ? "A playlist on this Mac can mix your files with Tidal's songs. One on Tidal is on all your devices." : "This playlist is kept on this Mac.") }
            .alert("Rename Playlist", isPresented: shows(renaming != nil), presenting: renaming) { c in
                TextField("Name", text: $name); Button("Cancel", role: .cancel) {}
                Button("Rename") { model.rename(c, to: trimmed) }.disabled(trimmed.isEmpty)
            }
            .alert("Delete “\(deleting?.title ?? "")”?", isPresented: shows(deleting != nil), presenting: deleting) { c in
                Button("Cancel", role: .cancel) {}; Button("Delete Playlist", role: .destructive) { model.delete(c) }
            } message: { c in Text(c.home == .mine ? "The songs stay where they are. You can't undo this." : "This deletes it from your Tidal account. You can't undo this.") }
    }
}

enum FolderPrompt: Equatable { case create(WaveCore.Collection?), rename(LocalLibrary.Folder), queue }
/// Names a folder or a saved queue.
struct FolderPrompts: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    func body(content: Content) -> some View {
        let p = model.folderPrompt, trimmed = name.trimmingCharacters(in: .whitespaces)
        let title = switch p { case .create: "New Folder"; case .rename: "Rename Folder"; case .queue, nil: "Save Queue" }
        content.onChange(of: p) { name = switch p { case .rename(let f): f.name; case .queue: Date.now.formatted(.dateTime.weekday(.wide).hour().minute()); default: "" } }
            .alert(title, isPresented: Binding { p != nil } set: { if !$0 { model.folderPrompt = nil } }) {
                TextField("Name", text: $name); Button("Cancel", role: .cancel) {}
                Button("Save") { switch p {
                    case .create(let c): let f = LocalLibrary.Folder(name: trimmed); model.local.folders.append(f); if let c { model.local.move(playlist: c.id, to: f.id) }
                    case .rename(let f): if let i = model.local.folders.firstIndex(where: { $0.id == f.id }) { model.local.folders[i].name = trimmed }
                    case .queue: model.saveQueue(named: trimmed)
                    case nil: break
                } }.disabled(trimmed.isEmpty)
            } message: { switch p { case .queue: Text("Wave remembers the songs and where you are in them."); case .create, .rename: Text("Folders stay on this Mac. Your playlists in Tidal don't change."); case nil: EmptyView() } }
    }
}
extension LocalLibrary.Pin { var isArtist: Bool { if case .artist = self { true } else { false } } }

/// Explains, in one line, why music can't play and what to do about it.
struct StatusBanner: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let m = message {
            HStack(spacing: 14) {
                Text(m.0).font(.ui(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if let title = m.1 { Button(title) { model.fixConnection() }.buttonStyle(SolidButtonStyle()) }
            }.padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 9).frame(maxWidth: 560).fixedSize(horizontal: false, vertical: true)
                .surface(.rect(cornerRadius: 20), heavy: true)
        }
    }
    var message: (String, String?)? {
        switch model.status {
        case .ready: nil
        // Without a Tidal account, files are all there is to play.
        case .notInstalled where model.hasOwnSongs, .connecting where model.hasOwnSongs && model.account != .signedIn: nil
        case .connecting: ("Connecting to Tidal…", nil)
        case .notInstalled: ("Wave plays through the Tidal app. Install it, then try again.", "Try Again")
        case .needsRestart: ("Tidal is already open. Wave needs to restart it to take control, which stops what's playing.", "Restart Tidal")
        case .signedOut: ("Sign in to Tidal to start listening.", "Open Tidal")
        case .failed(let why): (why, "Reconnect")
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 0) {
        ScrollView {
            // Lazy, because people have a lot of playlists and every row on screen is laid out again as the window resizes.
            LazyVStack(alignment: .leading, spacing: 2) {
                let shown = model.prefs.sidebarOrder.filter { !model.prefs.sidebarHidden.contains($0) }.compactMap(Preferences.SidebarItem.init).filter { $0 != .server || model.hasServer }
                ForEach(Array(shown.enumerated()), id: \.element) { n, item in
                    // Home and Search stand apart from the library for as long as they come first.
                    if n > 0, item.isLibrary, shown[..<n].allSatisfy({ !$0.isLibrary }) { header("Library") }
                    row(item.rawValue, item.symbol, item.route)
                }
                if model.prefs.sidebarPins, !model.local.pins.isEmpty {
                    header("Pinned")
                    ForEach(model.local.pins) { p in
                        SidebarRow(selected: isOn(p)) { go(p) } label: { if model.prefs.sidebarCovers { ArtworkView(artwork: p.artwork, radius: p.isArtist ? 100 : 4, size: .small).frame(width: 22) }; Text(p.title).lineLimit(1) }
                            .contextMenu { Button("Unpin") { model.local.togglePin(p) } }
                    }
                }
                if model.prefs.sidebarPlaylists {
                HStack(spacing: 0) {
                    header("Playlists"); Spacer()
                    Menu { Button("New Playlist…") { model.prompt = .create([]) }; Button("New Folder…") { model.folderPrompt = .create(nil) } } label: { Image(systemName: "plus").font(.ui(size: 11, weight: .medium)).foregroundStyle(Color.inkSoft).frame(width: 26, height: 26).contentShape(.rect) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("New playlist or folder").padding(.top, 14)
                }
                ForEach(model.local.folders) { f in
                    let inside = f.playlists.compactMap { id in model.all.playlists.first { $0.id == id } }
                    SidebarRow(selected: false) { withAnimation(.smooth(duration: 0.2)) { change(f) { $0.isOpen.toggle() } } } label: {
                        Image(systemName: "folder").font(.ui(size: 13, weight: .medium)).frame(width: 22); Text(f.name).lineLimit(1); Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.ui(size: 9, weight: .bold)).foregroundStyle(Color.inkSoft).rotationEffect(.degrees(f.isOpen ? 90 : 0))
                    }
                    .accessibilityValue(f.isOpen ? "Open" : "Closed")
                    .contextMenu { Button("Rename Folder…") { model.folderPrompt = .rename(f) }; Button("Remove Folder") { model.local.folders.removeAll { $0.id == f.id } } }
                    .dropDestination(for: String.self) { ids, _ in for id in ids where model.all.playlists.contains(where: { $0.id == id }) { model.local.move(playlist: id, to: f.id) }; return true }
                    if f.isOpen { ForEach(inside) { playlist($0).padding(.leading, 16) } }
                }
                ForEach(model.local.loose(model.all.playlists)) { playlist($0) }
                }
            }.padding(10)
        }.scrollEdgeEffectStyle(.soft, for: .top)
        SettingsLink { SidebarLabel(selected: false) { Image(systemName: "gearshape").font(.ui(size: 13, weight: .medium)).frame(width: 22); Text("Settings") } }.buttonStyle(.plain).padding(10)
        }.background { Look.current.colors.sidebar.color.ignoresSafeArea() }
    }
    private func playlist(_ p: WaveCore.Collection) -> some View {
        SidebarRow(selected: model.root.collectionID == p.id && model.path.isEmpty) { model.root = .collection(p); model.path = [] } label: {
            if model.prefs.sidebarCovers { ArtworkView(artwork: p.artwork, radius: 4, size: .small).frame(width: 22) }; Text(p.title).lineLimit(1)
        }.contextMenu { CollectionMenu(item: p) }.onHover { if $0 { model.warm(p) } }.draggable(p.id)
    }
    private func change(_ f: LocalLibrary.Folder, _ edit: (inout LocalLibrary.Folder) -> Void) { if let i = model.local.folders.firstIndex(where: { $0.id == f.id }) { edit(&model.local.folders[i]) } }
    private func go(_ p: LocalLibrary.Pin) { switch p { case .collection(let c): model.root = .collection(c); case .artist(let a): model.root = .artist(a) }; model.path = [] }
    private func isOn(_ p: LocalLibrary.Pin) -> Bool {
        guard model.path.isEmpty else { return false }
        return switch p { case .collection(let c): model.root == .collection(c); case .artist(let a): model.root == .artist(a) }
    }
    func header(_ t: String) -> some View {
        Text(t).font(.ui(size: 11, weight: .semibold)).foregroundStyle(Color.inkSoft).padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }
    func row(_ t: String, _ icon: String, _ r: Route) -> some View {
        SidebarRow(selected: model.root == r) { model.root = r; model.path = [] } label: {
            if model.prefs.sidebarIcons { Image(systemName: icon).font(.ui(size: 13, weight: .medium)).frame(width: 22) }; Text(t)
        }
    }
}
extension Preferences.SidebarItem {
    var isLibrary: Bool { self != .home && self != .search }
    var symbol: String { switch self { case .home: "house"; case .search: "magnifyingglass"; case .songs: "music.note"; case .albums: "square.stack"; case .artists: "music.microphone"; case .playlists: "music.note.list"; case .stats: "chart.bar"; case .files: "internaldrive"; case .server: "server.rack" } }
    var route: Route { switch self { case .home: .home; case .search: .search; case .songs: .songs; case .albums: .albums; case .artists: .artists; case .playlists: .playlists; case .stats: .stats; case .files: .files; case .server: .server } }
}
/// Speeds up, slows down or switches off every animation below it.
struct Motion: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        let on = model.prefs.animates, speed = model.prefs.animationSpeed
        content.transaction { t in if !on { t.animation = nil; t.disablesAnimations = true } else if speed != 1 { t.animation = t.animation?.speed(speed) } }
    }
}
struct SidebarRow<L: View>: View {
    var selected: Bool
    var action: () -> Void
    @ViewBuilder var label: L
    var body: some View {
        Button(action: action) { SidebarLabel(selected: selected) { label } }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
struct SidebarLabel<L: View>: View {
    @Environment(AppModel.self) private var model
    var selected: Bool
    @ViewBuilder var label: L
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 9) { label; Spacer(minLength: 0) }
            .font(.ui(size: 13, weight: selected ? .semibold : .regular)).padding(.horizontal, 8).frame(height: model.prefs.sidebarRow)
            .background(selected || hovering ? Color.hover : .clear, in: .rect(cornerRadius: 8 * min(2, model.prefs.cornerScale))).contentShape(.rect).onHover { hovering = $0 }
    }
}
