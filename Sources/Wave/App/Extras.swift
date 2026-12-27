import AppKit
import SwiftUI
import WaveCore

/// Files Wave keeps for good, unlike its caches.
enum Files {
    static let folder = URL.applicationSupportDirectory.appending(path: "local.wave.player")
    static let local = folder.appending(path: "local.json"), mine = folder.appending(path: "playlists.json"), server = folder.appending(path: "server.json"), plays = folder.appending(path: "plays.jsonl"), scrobbles = folder.appending(path: "scrobbles.json"), waveforms = folder.appending(path: "waveforms.json")
    static func write(_ d: Data, to u: URL) throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try d.write(to: u, options: .atomic) }
}

// MARK: Listening history
extension AppModel {
    static func savedPlays() -> [Play] {
        guard let d = try? Data(contentsOf: Files.plays) else { return [] }
        let decoder = JSONDecoder()
        return d.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(Play.self, from: $0) } // One damaged line can't lose the rest.
    }
    func listen(to s: PlayerSnapshot) {
        guard !isSample else { return }
        let r = meter.update(s.current, isPlaying: s.isPlaying, position: s.position(at: .now), at: .now)
        if let p = r.ended { record(p); countOnServer(p); if prefs.lastFM, p.isScrobble { scrobble(p) } }
        if r.started, prefs.lastFM, let t = s.current, !t.title.isEmpty { Task { await lastFM.nowPlaying(t) } }
    }
    private func record(_ p: Play) {
        guard prefs.keepsStats else { return }
        plays.append(p)
        guard var line = try? JSONEncoder().encode(p) else { return }
        line.append(UInt8(ascii: "\n"))
        if let h = try? FileHandle(forWritingTo: Files.plays) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: line) } else { try? Files.write(line, to: Files.plays) }
    }
    /// The song that's on when Wave quits still counts.
    func finishListening() {
        guard !isSample, let p = meter.finish(at: .now) else { return }
        record(p)
        if prefs.lastFM, p.isScrobble { UserDefaults.standard.set(try? JSONEncoder().encode(p), forKey: "lastPlay") } // Sent at the next launch.
    }
    func clearPlays() { plays = []; if !isSample { try? FileManager.default.removeItem(at: Files.plays) } }
    /// Songs heard in the last two days, which smart shuffle leaves for later.
    private var heardLately: Set<String> { Set(plays.reversed().prefix { $0.date > .now - 172_800 }.map(\.track.id)) }
    func mixed(_ t: [Track]) -> [Track] { prefs.smartShuffle ? SmartShuffle.order(t, heard: heardLately) : t.shuffled() }

    // MARK: Last.fm
    func startLastFM() {
        guard !isSample, prefs.lastFM else { return }
        Task {
            lastFMUser = await lastFM.user
            if let d = UserDefaults.standard.data(forKey: "lastPlay"), let p = try? JSONDecoder().decode(Play.self, from: d) { UserDefaults.standard.removeObject(forKey: "lastPlay"); scrobble(p) }
            else { do { try await lastFM.sendWaiting() } catch { lastFMFailed(error) } }
        }
    }
    private func scrobble(_ p: Play) { Task { do { try await lastFM.scrobble(p); lastFMProblem = nil } catch { lastFMFailed(error) } } }
    private func lastFMFailed(_ e: Error) {
        lastFMProblem = e as? LastFMError == .offline ? "Last.fm can't be reached. Wave will send your songs later." : e.localizedDescription
        if e as? LastFMError == .signedOut { lastFMUser = nil }
    }
    func connectLastFM(key: String, secret: String) async throws { let page = try await lastFM.begin(key: key, secret: secret); NSWorkspace.shared.open(page) }
    func finishLastFM() async throws { lastFMUser = try await lastFM.finish(); lastFMProblem = nil; prefs.lastFM = true }
    func disconnectLastFM() { prefs.lastFM = false; lastFMUser = nil; lastFMProblem = nil; Task { await lastFM.disconnect() } }
}

// MARK: Sleep timer
enum Sleep: Equatable { case at(Date), songEnd }
extension AppModel {
    func setSleep(_ s: Sleep?) {
        sleepTask?.cancel(); sleepTask = nil; sleep = s
        if let v = volumeBeforeSleep { engine.setVolume(v); volumeBeforeSleep = nil }
        guard let s else { return }
        sleepTask = Task {
            while !Task.isCancelled {
                let left: TimeInterval = switch s {
                case .at(let d): d.timeIntervalSinceNow
                case .songEnd: player.duration > 0 ? player.duration - player.position(at: .now) - 0.4 : 1 // Just before the next song starts.
                }
                if left <= 0, player.isPlaying || s != .songEnd { break }
                if case .at = s, prefs.sleepFades, player.isPlaying, left < 8 {
                    if volumeBeforeSleep == nil { volumeBeforeSleep = player.volume }
                    engine.setVolume(volumeBeforeSleep! * left / 8)
                    try? await Task.sleep(for: .milliseconds(250))
                } else { try? await Task.sleep(for: .seconds(min(1, max(0.05, prefs.sleepFades && left > 8 ? left - 8 : left)))) }
            }
            guard !Task.isCancelled else { return }
            if player.isPlaying { engine.pause() }
            sleep = nil
            guard let v = volumeBeforeSleep else { return }
            try? await Task.sleep(for: .milliseconds(700)); guard !Task.isCancelled else { return } // Setting another timer already put it back.
            engine.setVolume(v); volumeBeforeSleep = nil; sleepTask = nil
        }
    }
}
struct SleepMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.sleep != nil { Button("Turn Off Sleep Timer") { model.setSleep(nil) }; Divider() }
        ForEach([15, 30, 45, 60, 90], id: \.self) { m in Button("\(m) Minutes") { model.setSleep(.at(.now + TimeInterval(m * 60))) } }
        Button("End of This Song") { model.setSleep(.songEnd) }.disabled(model.player.current == nil)
    }
}
/// A moon that shows the time left once the timer is on.
struct SleepControl: View {
    @Environment(AppModel.self) private var model
    var always = true
    var body: some View {
        if always || model.sleep != nil {
            Menu { SleepMenu() } label: {
                HStack(spacing: 5) {
                    Image(systemName: model.sleep == nil ? "moon" : "moon.fill").font(.ui(size: 14, weight: .medium))
                    switch model.sleep {
                    case .at(let d): Text(timerInterval: .now...max(d, .now), countsDown: true).font(.ui(size: 11, weight: .medium)).monospacedDigit()
                    case .songEnd: Text("This song").font(.ui(size: 11, weight: .medium))
                    case nil: EmptyView()
                    }
                }.foregroundStyle(model.sleep == nil ? Color.inkSoft : Color.ink)
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().frame(minWidth: 30, minHeight: 30).help("Sleep timer").accessibilityLabel("Sleep timer")
        }
    }
}

// MARK: Pins, folders and queues
extension AppModel {
    static func savedLocal() -> LocalLibrary { (try? JSONDecoder().decode(LocalLibrary.self, from: Data(contentsOf: Files.local))) ?? .init() }
    func saveLocal() { guard !isSample, let d = try? JSONEncoder().encode(local) else { return }; do { try Files.write(d, to: Files.local) } catch { notice = Notice(text: "Couldn't save that on this Mac.") } }

    func saveQueue(named name: String) {
        let q = player.queue; guard !q.isEmpty else { return }
        local.queues.insert(.init(name: name, tracks: q.map(\.track), index: player.currentIndex, position: player.position(at: .now)), at: 0)
        notice = Notice(text: "Queue saved.")
    }
    /// Picks up a saved queue at the second it was left.
    func resume(_ q: LocalLibrary.SavedQueue) {
        guard q.tracks.indices.contains(q.index) else { return }
        play(q.tracks, from: q.index, keepingOrder: true)
        let turn = playTurn, id = q.tracks[q.index].id
        guard q.position > 2 else { return }
        Task {
            // The seek has to wait until this song is really the one playing.
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                guard playTurn == turn else { return }
                if isSettled, player.isPlaying, player.current?.id == id { engine.seek(to: q.position); return }
            }
        }
    }
    func removeDuplicates(_ t: [Track], from p: WaveCore.Collection) async -> Bool {
        let gone = Set(t.compactMap(\.entryID)), key = Self.key(p)
        if p.home == .mine { mine[p.id]?.tracks.removeAll { gone.contains($0.entryID ?? "") }; return true }
        guard let api else { contents[key] = contents(of: p); contents[key]?.tracks.removeAll { gone.contains($0.entryID ?? "") }; return true }
        do { for t in t { try await api.remove(t, fromPlaylist: p.id); contents[key]?.tracks.removeAll { $0.entryID == t.entryID } }; return true }
        catch { report(error); await load(p, again: true); return false }
    }
}

/// Lists songs that are in a playlist more than once and removes the ones that are ticked.
struct DuplicatesSheet: View {
    @Environment(AppModel.self) private var model
    var playlist: WaveCore.Collection
    @State private var groups: [Duplicates.Group]?
    @State private var picked: Set<String> = []
    @State private var isWorking = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("Repeated songs in \(playlist.title)").font(.ui(size: 17, weight: .bold)).lineLimit(1); Spacer(); IconButton(symbol: "xmark", label: "Close", size: 12) { model.cleaning = nil }.keyboardShortcut(.cancelAction) }
            if let groups {
                if groups.isEmpty { ContentUnavailableView("No repeats", systemImage: "checkmark.circle", description: Text("Every song is in here once.")).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else {
                    Text("Ticked songs will be removed. Songs from another release are left unticked.").font(.ui(size: 12)).foregroundStyle(Color.inkSoft)
                    ScrollView { LazyVStack(alignment: .leading, spacing: 18) { ForEach(groups) { g in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(g.isExact ? "Same recording" : "Other releases").font(.ui(size: 11, weight: .semibold)).foregroundStyle(Color.inkSoft)
                            ForEach(g.tracks, id: \.entryID) { t in
                                Toggle(isOn: Binding { picked.contains(t.entryID ?? "") } set: { if $0 { picked.insert(t.entryID ?? "") } else { picked.remove(t.entryID ?? "") } }) {
                                    HStack(spacing: 10) {
                                        ArtworkView(artwork: t.artwork, radius: 4, size: .small).frame(width: 34)
                                        VStack(alignment: .leading, spacing: 1) { Text(t.title).font(.ui(size: 13, weight: .medium)); Text("\(t.artist) — \(t.album)").font(.ui(size: 12)).foregroundStyle(Color.inkSoft) }.lineLimit(1)
                                        Spacer(minLength: 0); Text(t.duration.clock).font(.ui(size: 11)).monospacedDigit().foregroundStyle(Color.inkSoft)
                                    }
                                }.toggleStyle(.checkbox)
                            }
                        }
                    } } }
                }
                if !groups.isEmpty { HStack { Spacer()
                    if isWorking { ProgressView().controlSize(.small) }
                    Button(picked.count == 1 ? "Remove 1 Song" : "Remove \(picked.count) Songs") {
                        isWorking = true
                        Task { let gone = groups.flatMap(\.tracks).filter { picked.contains($0.entryID ?? "") }; let ok = await model.removeDuplicates(gone, from: playlist); isWorking = false
                            model.cleaning = nil; if ok { model.notice = Notice(text: gone.count == 1 ? "Removed 1 song." : "Removed \(gone.count) songs.") } }
                    }.buttonStyle(GlassButtonStyle(isMain: true)).disabled(picked.isEmpty || isWorking)
                } }
            } else { Loading().frame(maxHeight: .infinity) }
        }
        .padding(22).frame(width: 520, height: 520).foregroundStyle(Color.ink).background(Color.canvas)
        .task {
            await model.load(playlist, again: true) // Judge what's in Tidal now, not an older copy.
            let g = Duplicates.find(model.contents(of: playlist).tracks); groups = g
            // The first one stays. Only repeats of the very same recording start ticked.
            picked = Set(g.flatMap { g in g.isExact ? g.tracks.dropFirst().compactMap(\.entryID) : g.tracks.enumerated().filter { n, t in g.tracks[..<n].contains { $0.id == t.id } }.compactMap(\.element.entryID) })
        }
    }
}
extension LocalLibrary {
    /// For design work with the sample library.
    static var sample: LocalLibrary {
        var l = LocalLibrary(); l.pins = [.collection(SampleLibrary.albums[3]), .artist(SampleLibrary.artists[1])]
        l.folders = [.init(name: "Evenings", playlists: ["p1", "p3"])]; l.queues = [.init(name: "Sunday 21:40", tracks: SampleLibrary.tracks, index: 4, position: 61)]
        return l
    }
}
