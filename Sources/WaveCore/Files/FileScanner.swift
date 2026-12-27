import CoreServices
import Foundation

/// Goes through the music folders. Files that haven't changed since last time aren't read again.
public actor FileScanner {
    public struct Found: Codable, Sendable {
        public var files: [MusicFile] = [], lists: [FileLibrary.List] = []
        /// Files with a music file's name that couldn't be read.
        public var unreadable = 0
        public init() {}
    }
    private let store: URL?
    private var last: Found?
    /// `store` is a folder for the index and the covers found inside songs. Without one, nothing is kept.
    public init(store: URL?) { self.store = store }
    private var index: URL? { store?.appending(path: "files.json") }

    /// What the last scan found, for showing at once.
    public func saved() -> Found {
        if let last { return last }
        let s = index.flatMap { try? JSONDecoder().decode(Found.self, from: Data(contentsOf: $0)) } ?? Found()
        last = s; return s
    }
    public nonisolated static func isAway(_ folder: String) -> Bool { var isFolder: ObjCBool = false; return !(FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder) && isFolder.boolValue) }
    nonisolated static func holds(_ folder: String, _ path: String) -> Bool { path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") }

    private struct Entry: Sendable { var url: URL, size: Int, modified: Date, added: Date }
    public func scan(_ folders: [String], progress: @Sendable (_ done: Int, _ of: Int) async -> Void = { _, _ in }) async -> Found {
        let old = Dictionary(saved().files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let away = folders.filter(Self.isAway), (songs, lists) = Self.walk(folders.filter { !away.contains($0) })
        // A drive that's unplugged keeps its songs in the library until it's back.
        var out = Found(); out.files = old.values.filter { f in away.contains { Self.holds($0, f.path) } }; out.lists = saved().lists.filter { l in away.contains { Self.holds($0, l.path) } }
        var fresh: [Entry] = []
        for s in songs { if let o = old[s.url.path(percentEncoded: false)], o.size == s.size, abs(o.modified.timeIntervalSince(s.modified)) < 1 { out.files.append(o) } else { fresh.append(s) } }
        let covers = store?.appending(path: "covers") ?? URL.temporaryDirectory.appending(path: "WaveCovers")
        try? FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        let save: @Sendable (Data) -> String? = { d in
            let u = covers.appending(path: MusicFile.mark(d)), path = u.path(percentEncoded: false)
            if FileManager.default.fileExists(atPath: path) { return path }
            return (try? d.write(to: u, options: .atomic)) == nil ? nil : path
        }
        var done = 0, told = Date.distantPast
        if !fresh.isEmpty { await progress(0, fresh.count) }
        await withTaskGroup(of: MusicFile?.self) { group in
            var next = fresh.makeIterator()
            func add() -> Bool {
                guard !Task.isCancelled, let e = next.next() else { return false }
                group.addTask { await MusicFile.read(e.url, size: e.size, modified: e.modified, added: e.added, saveCover: save) }; return true
            }
            for _ in 0..<6 { _ = add() } // A few at a time, so a big library doesn't take over the Mac.
            for await f in group {
                if let f { out.files.append(f) } else { out.unreadable += 1 }
                done += 1; _ = add()
                if Date.now.timeIntervalSince(told) > 0.2 { told = .now; await progress(done, fresh.count) }
            }
        }
        guard !Task.isCancelled else { return saved() }
        // Songs without a cover of their own use the picture in their folder.
        var beside: [String: String?] = [:]
        for i in out.files.indices where out.files[i].cover.map({ !FileManager.default.fileExists(atPath: $0) }) ?? true {
            let folder = out.files[i].url.deletingLastPathComponent(), key = folder.path
            if beside[key] == nil { beside[key] = .some(Self.picture(in: folder)) }
            out.files[i].cover = beside[key] ?? nil
        }
        out.lists += lists.compactMap(Self.list)
        last = out
        if let index, let store, let d = try? JSONEncoder().encode(out) {
            try? FileManager.default.createDirectory(at: store, withIntermediateDirectories: true); try? d.write(to: index, options: .atomic)
            let used = Set(out.files.compactMap(\.cover))
            for u in (try? FileManager.default.contentsOfDirectory(at: covers, includingPropertiesForKeys: nil)) ?? [] where !used.contains(u.path(percentEncoded: false)) { try? FileManager.default.removeItem(at: u) }
        }
        return out
    }
    private nonisolated static func walk(_ folders: [String]) -> (songs: [Entry], lists: [URL]) {
        var songs: [Entry] = [], lists: [URL] = [], seen = Set<String>()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .addedToDirectoryDateKey, .creationDateKey]
        for folder in folders {
            guard let all = FileManager.default.enumerator(at: URL(filePath: folder, directoryHint: .isDirectory), includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            // The Mac can answer with a longer way to the same folder. Every path is kept the way the folder was given, so an unplugged drive's songs are still known as its own.
            let given = folder.count > 1 && folder.hasSuffix("/") ? String(folder.dropLast()) : folder, real = realpath(given, nil).map { p in defer { free(p) }; return String(cString: p) } ?? given
            for case let found as URL in all {
                let way = found.path(percentEncoded: false), u = real != given && holds(real, way) ? URL(filePath: given + way.dropFirst(real.count), directoryHint: .notDirectory) : found
                let kind = u.pathExtension.lowercased(), isList = kind == "m3u" || kind == "m3u8"
                guard isList || MusicFile.kinds.contains(kind), seen.insert(u.path).inserted, let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
                if isList { lists.append(u) } else { songs.append(Entry(url: u, size: v.fileSize ?? 0, modified: v.contentModificationDate ?? .distantPast, added: v.addedToDirectoryDate ?? v.creationDate ?? .now)) }
            }
        }
        return (songs, lists)
    }
    private nonisolated static func picture(in folder: URL) -> String? {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let pictures = all.filter { ["jpg", "jpeg", "png", "webp", "heic"].contains($0.pathExtension.lowercased()) }
        for name in ["cover", "folder", "front", "album", "albumart"] { if let u = pictures.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == name }) { return u.path(percentEncoded: false) } }
        return pictures.count == 1 ? pictures[0].path(percentEncoded: false) : nil
    }
    /// A playlist file: one song's path on each line, usually relative to the playlist.
    nonisolated static func list(_ u: URL) -> FileLibrary.List? {
        guard let d = try? Data(contentsOf: u), d.count < 8 << 20 else { return nil }
        let text = String(data: d, encoding: .utf8) ?? String(decoding: d, as: Unicode.ASCII.self), folder = u.deletingLastPathComponent()
        var name = u.deletingPathExtension().lastPathComponent, songs: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\u{FEFF}")))
            if line.hasPrefix("#PLAYLIST:") { let n = line.dropFirst(10).trimmingCharacters(in: .whitespaces); if !n.isEmpty { name = n } }
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let song: URL
            if line.hasPrefix("file://"), let f = URL(string: line) { song = f } else if line.contains("://") { continue }
            else { let path = line.contains("/") ? line : line.replacing("\\", with: "/"); song = path.hasPrefix("/") ? URL(filePath: path) : folder.appending(path: path) }
            songs.append(song.standardized.path(percentEncoded: false))
        }
        return songs.isEmpty ? nil : .init(path: u.path(percentEncoded: false), name: name, songs: songs)
    }
}

/// Tells when something in the music folders changes.
@MainActor public final class FolderWatcher {
    private var stream: FSEventStreamRef?, folders: [String] = []
    private final class Holder: Sendable { let run: @Sendable () -> Void; init(_ r: @escaping @Sendable () -> Void) { run = r } }
    public init() {}
    public func watch(_ new: [String], changed: @escaping @Sendable () -> Void) {
        guard new != folders else { return }
        stop(); folders = new
        guard !new.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passRetained(Holder(changed)).toOpaque(), retain: nil, release: { $0.map { Unmanaged<Holder>.fromOpaque($0).release() } }, copyDescription: nil)
        // Waits a few seconds, so copying an album in counts as one change.
        guard let s = FSEventStreamCreate(nil, { _, info, _, _, _, _ in info.map { Unmanaged<Holder>.fromOpaque($0).takeUnretainedValue().run() } }, &context, new as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 3, FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot)) else { return }
        FSEventStreamSetDispatchQueue(s, .global(qos: .utility)); FSEventStreamStart(s); stream = s
    }
    public func stop() { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }; stream = nil; folders = [] }
}
