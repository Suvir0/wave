#if DEBUG
import Foundation
import WaveCore

/// `Wave --self-check` tries playlist editing and radio against the real account, then deletes its playlist.
/// It only ever touches a playlist named "Wave Test". Debug builds only.
extension AppModel {
    func selfCheck() async {
        func say(_ s: String) { FileHandle.standardError.write(Data("CHECK \(s)\n".utf8)) }
        func wait(_ ok: () -> Bool) async { for _ in 0..<400 where !ok() { try? await Task.sleep(for: .milliseconds(100)) } }
        func settle() async { try? await Task.sleep(for: .seconds(2)) }
        await wait { !isLoadingLibrary && !library.playlists.isEmpty }
        // `--self-check probe` only reads: raw answers for the requests listed in the WAVE_PROBE file, saved beside it.
        if ProcessInfo.processInfo.arguments.contains("probe"), let file = ProcessInfo.processInfo.environment["WAVE_PROBE"], let api {
            struct Ask: Decodable { var name: String, path: String, query: [String: String], country: Bool, all: Bool }
            let asks = (try? JSONDecoder().decode([Ask].self, from: Data(contentsOf: URL(filePath: file)))) ?? []
            for a in asks {
                var q = a.query, pages: [Any] = []
                do {
                    for _ in 0..<60 {
                        let page = try JSONSerialization.jsonObject(with: Data(try await api.raw(a.path, q, country: a.country).utf8)) as? [String: Any] ?? [:]
                        pages.append(page)
                        guard a.all, let next = ((page["links"] as? [String: Any])?["meta"] as? [String: Any])?["nextCursor"] as? String else { break }
                        q["page[cursor]"] = next
                    }
                    say("probe \(a.name) pages \(pages.count)")
                } catch { say("probe \(a.name) stopped after \(pages.count): \(error.localizedDescription)") }
                try? JSONSerialization.data(withJSONObject: pages).write(to: URL(filePath: file + "." + a.name + ".json"))
            }
            say("no more"); return
        }
        // `--self-check make` leaves a three-song test playlist for trying things by hand.
        if ProcessInfo.processInfo.arguments.contains("make") {
            createPlaylist(named: "Wave Test", adding: Array(library.tracks.prefix(3))); await settle(); await settle()
            if let p = library.playlists.first(where: { $0.title == "Wave Test" }) { root = .collection(p) }
            say("made"); return
        }
        // `--self-check releases` only reads: how many saved songs were swapped for a current release.
        if ProcessInfo.processInfo.arguments.contains("releases") {
            for c in library.playlists where c.title == "2027" { await load(c); let t = contents(of: c).tracks; say("\(c.title) songs \(t.count) swapped \(t.filter { $0.savedID != nil }.map(\.title)) unavailable \(t.filter(\.isUnavailable).map(\.title))") }
            say("merged \(likedReleases.filter { $0.value.count > 1 }.map { k, v in "\(library.tracks.first { $0.id == k }?.title ?? "?") \(v.sorted())" })")
            say("behind \(likedReleases.values.flatMap { $0 }.joined(separator: ","))")
            say("liked \(library.tracks.count) swapped \(library.tracks.count { $0.savedID != nil }) unavailable \(library.tracks.count(where: \.isUnavailable))"); say("unresolved \(await api?.unresolved ?? [])")
            for c in library.playlists where c.title == "2027" { say("ids \(contents(of: c).tracks.map(\.id).joined(separator: ","))"); say("isrcs \(contents(of: c).tracks.map { $0.isrc ?? "-" }.joined(separator: ","))") }
            say("likedids \(library.tracks.map(\.id).joined(separator: ","))"); say("no more"); return
        }
        guard var p = library.playlists.first(where: { $0.title == "Wave Test" && $0.isEditable }) else { say("no Wave Test playlist"); return }
        func saved() async -> [String] { await load(p, again: true); return contents(of: p).tracks.map(\.title) }
        say("start \(await saved())")
        let songs = contents(of: p).tracks
        say("entry IDs \(songs.map { $0.entryID != nil })")
        guard songs.count >= 2, let entry = songs[1].entryID else { say("expected two songs"); return }
        move(entry: entry, onto: songs[0], in: p); await settle(); say("moved up \(await saved())")
        move(entry: entry, onto: contents(of: p).tracks[1], in: p); await settle(); say("moved down \(await saved())")
        remove(contents(of: p).tracks[1], from: p); await settle(); say("removed \(await saved())")
        rename(p, to: "Wave Test 2"); await settle()
        if let r = library.playlists.first(where: { $0.id == p.id }) { say("renamed \(r.title)"); rename(r, to: "Wave Test"); await settle(); p = library.playlists.first { $0.id == p.id } ?? p }
        do {
            let r = try await api?.radio(track: songs[0].id); say("song radio \(r?.title ?? "none")")
            if let r { await load(r); say("radio songs \(contents(of: r).tracks.count) error \(contents(of: r).error ?? "none")") }
        } catch { say("radio failed \(error)") }
        guard p.title == "Wave Test", p.id == library.playlists.first(where: { $0.title == "Wave Test" })?.id else { return }
        delete(p); await settle()
        let left = try? await api?.ownPlaylists()
        say("deleted \(left.map { !$0.contains { $0.id == p.id } } ?? false), playlists left \(left?.count ?? -1), notice \(notice?.text ?? "none")")
    }
}
#endif
