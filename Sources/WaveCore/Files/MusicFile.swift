import AVFoundation
import CryptoKit
import Foundation

/// One song in a folder on this Mac or on the person's server, with what its tags say.
public struct MusicFile: Codable, Hashable, Sendable {
    public var path: String, size: Int, modified: Date, added: Date
    public var title: String, artist: String, albumArtist: String?, album: String
    public var number: Int?, disc: Int?, year: String?, isrc: String?
    /// Nil when the tags don't say.
    public var isExplicit: Bool?
    public var isCompilation = false
    public var duration: TimeInterval, quality: AudioQuality
    /// Where its cover is, either beside it or in Wave's own folder. For a song on the server, the cover's ID there.
    public var cover: String?
    public struct Remote: Codable, Hashable, Sendable { public var id: String, album: String?, kind: String }
    /// Set when it's on the server instead of this Mac. The path is then only a name.
    public var remote: Remote?

    public var url: URL { URL(filePath: path) }
    public var id: String { remote.map { "server:" + $0.id } ?? Self.id(path: path) }
    /// False for formats that macOS can't play.
    var isPlayable: Bool { remote.map { Self.kinds.contains($0.kind) } ?? true }
    var artwork: Artwork { cover.map { .remote(remote == nil ? URL(filePath: $0) : ServerCover.url($0)) } ?? .none }
    public static func id(path: String) -> String { "file:" + mark(path.precomposedStringWithCanonicalMapping) }
    static func mark(_ s: String) -> String { mark(Data(s.utf8)) }
    static func mark(_ d: Data) -> String { SHA256.hash(data: d).prefix(10).map { String(format: "%02x", $0) }.joined() }

    /// The formats macOS plays.
    public static let kinds: Set<String> = ["flac", "mp3", "m4a", "m4b", "aac", "alac", "wav", "wave", "aif", "aiff", "aifc", "caf", "opus", "ogg", "oga"]
}

extension MusicFile {
    struct Tags {
        var text: [String: String] = [:], cover: Data?
        var lyrics: String? { text["lyrics"].flatMap { $0.isEmpty ? nil : $0 } }
    }
    /// The same fact has another name in each kind of file.
    private static let names: [String: String] = [
        "TITLE": "title", "TIT2": "title", "©nam": "title", "ARTIST": "artist", "TPE1": "artist", "©ART": "artist",
        "ALBUM": "album", "TALB": "album", "©alb": "album", "ALBUMARTIST": "albumArtist", "ALBUM ARTIST": "albumArtist", "TPE2": "albumArtist", "aART": "albumArtist",
        "TRACKNUMBER": "number", "TRCK": "number", "trkn": "number", "DISCNUMBER": "disc", "TPOS": "disc", "disk": "disc",
        "DATE": "year", "YEAR": "year", "TDRC": "year", "TYER": "year", "©day": "year", "ISRC": "isrc", "TSRC": "isrc", "com.apple.iTunes.ISRC": "isrc",
        "COMPILATION": "compilation", "TCMP": "compilation", "cpil": "compilation", "ITUNESADVISORY": "advisory", "rtng": "advisory",
        "LYRICS": "lyrics", "SYNCEDLYRICS": "lyrics", "UNSYNCEDLYRICS": "lyrics", "USLT": "lyrics", "©lyr": "lyrics",
        "METADATA_BLOCK_PICTURE": "cover", "APIC": "cover", "covr": "cover",
    ]
    static func tags(_ asset: AVURLAsset) async throws -> Tags {
        var t = Tags()
        for format in try await asset.load(.availableMetadataFormats) {
            for m in try await asset.loadMetadata(for: format) {
                let raw = m.identifier?.rawValue ?? "", key = raw.split(separator: "/", maxSplits: 1).last.map { String($0).removingPercentEncoding ?? String($0) } ?? ""
                let common: String? = switch m.commonKey { case .commonKeyTitle: "title"; case .commonKeyArtist: "artist"; case .commonKeyAlbumName: "album"; case .commonKeyArtwork: "cover"; default: nil }
                guard let name = names[key] ?? names[key.uppercased()] ?? common else { continue }
                if name == "cover" { if t.cover == nil { t.cover = try? await m.load(.dataValue) }; continue }
                guard t.text[name] == nil || t.text[name]?.isEmpty == true else { continue }
                if ["number", "disc"].contains(name), let d = try? await m.load(.dataValue), d.count >= 4 { t.text[name] = String(Int(d[d.startIndex + 2]) << 8 | Int(d[d.startIndex + 3])) }
                else if let s = try? await m.load(.stringValue) { t.text[name] = s.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) }
                else if let n = try? await m.load(.numberValue) { t.text[name] = n.stringValue }
            }
        }
        return t
    }
    /// Reads a file's tags and format. Nil when macOS can't play it.
    static func read(_ url: URL, size: Int, modified: Date, added: Date, saveCover: @Sendable (Data) -> String?) async -> MusicFile? {
        let asset = AVURLAsset(url: url)
        guard let (length, sound, plays) = try? await asset.load(.duration, .tracks, .isPlayable), plays, length.seconds.isFinite, length.seconds > 0,
              let track = sound.first(where: { $0.mediaType == .audio }), let format = try? await track.load(.formatDescriptions).first,
              let basic = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return nil }
        let t = (try? await tags(asset)) ?? Tags(), named = name(from: url.deletingPathExtension().lastPathComponent)
        func text(_ k: String) -> String? { t.text[k].flatMap { $0.isEmpty ? nil : $0 } }
        func number(_ k: String) -> Int? { text(k).flatMap { Int($0.prefix { $0.isNumber }) }.flatMap { $0 > 0 ? $0 : nil } }
        let kbps = Int((Double(max(0, size - (t.cover?.count ?? 0))) * 8 / length.seconds / 1000).rounded())
        return MusicFile(path: url.path(percentEncoded: false), size: size, modified: modified, added: added, title: text("title") ?? named.title, artist: text("artist") ?? text("albumArtist") ?? named.artist ?? "Unknown artist",
                         albumArtist: text("albumArtist"), album: text("album") ?? "", number: number("number"), disc: number("disc"), year: text("year").map { String($0.prefix(4)) }, isrc: text("isrc").map { $0.uppercased().filter { $0.isLetter || $0.isNumber } },
                         isExplicit: number("advisory").map { $0 != 2 }, isCompilation: text("compilation") == "1", duration: length.seconds, quality: quality(basic, kbps), cover: t.cover.flatMap(saveCover))
    }
    private static func quality(_ b: AudioStreamBasicDescription, _ kbps: Int) -> AudioQuality {
        // Lossless formats keep the original's bit depth in the flags.
        let depth: Int? = switch b.mFormatID { case kAudioFormatFLAC, kAudioFormatAppleLossless: [1: 16, 2: 20, 3: 24, 4: 32][b.mFormatFlags]; default: b.mBitsPerChannel > 0 ? Int(b.mBitsPerChannel) : nil }
        let codec = switch b.mFormatID {
        case kAudioFormatFLAC: "FLAC"; case kAudioFormatAppleLossless: "ALAC"; case kAudioFormatLinearPCM: "PCM"; case kAudioFormatMPEGLayer3: "MP3"; case kAudioFormatOpus: "Opus"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD, kAudioFormatMPEG4AAC_ELD: "AAC"
        default: "Audio"
        }
        let whole = [kAudioFormatFLAC, kAudioFormatAppleLossless, kAudioFormatLinearPCM].contains(b.mFormatID)
        return AudioQuality(codec: codec, isLossless: whole, bitDepth: depth, sampleRate: b.mSampleRate > 0 ? Int(b.mSampleRate) : nil, kbps: kbps)
    }
    /// "03 - Artist - Title" and the like, for files without tags.
    static func name(from file: String) -> (artist: String?, title: String) {
        let s = file.replacing("_", with: " ").replacing(/^\s*(?:\d{1,2}-)?\d{1,3}(?:\s*[-.]\s*|\s+)(?=\S)/, with: "")
        let parts = s.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.count > 1 ? (parts[0], parts.dropFirst().joined(separator: " - ")) : (nil, parts.first ?? file)
    }
    /// Words saved beside the song or inside it.
    public static func lyrics(for url: URL) async -> Lyrics? {
        func read(_ s: String) -> Lyrics? { let l = Lyrics(lrc: s); return l.lines.contains { !$0.text.isEmpty } ? l : s.isEmpty ? nil : Lyrics(plain: s) }
        let base = url.deletingPathExtension()
        for kind in ["lrc", "txt"] { if let s = try? String(contentsOf: base.appendingPathExtension(kind), encoding: .utf8), let l = read(s), kind == "lrc" || !l.lines.isEmpty { return l } }
        return (try? await tags(AVURLAsset(url: url)))?.lyrics.flatMap(read)
    }
}
