import SwiftUI
import WaveCore

struct QueueView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let start = min(model.player.currentIndex + 1, model.player.queue.count)
        let upcoming = Array(model.player.queue[start...])
        List {
            if let now = model.player.current { Section("Now playing") { row(now, index: model.player.currentIndex) } }
            Section("Next up") {
                ForEach(Array(upcoming.enumerated()), id: \.element.id) { n, item in
                    row(item.track, index: start + n).contextMenu { Button("Remove from Queue") { model.engine.remove(item) } }
                }
                .onMove { from, to in if let f = from.first { model.engine.move(from: start + f, to: start + (to > f ? to - 1 : to)) } }
                .onDelete { $0.forEach { model.engine.remove(upcoming[$0]) } }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .overlay { if model.player.queue.isEmpty { ContentUnavailableView("Your queue is empty", systemImage: "list.bullet", description: Text("Play something to fill it.")) } }
    }
    func row(_ t: Track, index: Int) -> some View {
        HStack(spacing: 10) {
            ArtworkView(artwork: t.artwork, radius: 5, size: .small).frame(width: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(.ui(size: 13, weight: .medium)).lineLimit(1)
                Text(t.artist).font(.ui(size: 12)).foregroundStyle(Color.inkSoft).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(t.duration.clock).font(.ui(size: 11)).monospacedDigit().foregroundStyle(Color.inkSoft)
        }.contentShape(.rect).onTapGesture(count: 2) { model.engine.jump(to: index) }
        .listRowSeparator(.hidden).listRowBackground(Color.clear)
        .accessibilityElement(children: .combine).accessibilityAction { model.engine.jump(to: index) }
    }
}

/// Saves the queue and brings back earlier ones.
struct SavedQueuesMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Menu {
            Button("Save This Queue…") { model.folderPrompt = .queue }.disabled(model.player.queue.isEmpty)
            if !model.local.queues.isEmpty {
                Section("Saved queues") { ForEach(model.local.queues) { q in
                    Menu(q.name) {
                        Button("Resume") { model.resume(q) }
                        Text("\(q.tracks.count) songs, at \(q.tracks.indices.contains(q.index) ? q.tracks[q.index].title : "the start")")
                        Divider(); Button("Delete") { model.local.queues.removeAll { $0.id == q.id } }
                    }
                } }
            }
        } label: { Image(systemName: "bookmark").font(.ui(size: 13, weight: .medium)).foregroundStyle(Color.inkSoft).frame(width: 30, height: 30).contentShape(.rect) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Saved queues").accessibilityLabel("Saved queues")
    }
}

struct SidePanelView: View {
    @Environment(AppModel.self) private var model
    var panel: SidePanel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(panel == .lyrics ? "Lyrics" : "Queue").font(.ui(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(); if panel == .queue { SavedQueuesMenu() } else if model.lyrics?.isSynced == true { SongTiming() }; IconButton(symbol: "xmark", label: "Close", size: 12) { model.panel = nil }
            }.padding(.leading, 18).padding(.trailing, 10).padding(.top, 12)
            if panel == .lyrics { LyricsView(size: 21, inset: 50).padding(.horizontal, 18) } else { QueueView().padding(.horizontal, 4) }
        }
        .frame(maxHeight: .infinity).surface(.rect(cornerRadius: 22))
        .padding(8).padding(.leading, -8)
        .background { Glow(artwork: model.player.current?.artwork ?? .none).opacity(model.prefs.glowAmount * 0.6).mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .init(x: 0.3, y: 0.5))).ignoresSafeArea() }
    }
}
