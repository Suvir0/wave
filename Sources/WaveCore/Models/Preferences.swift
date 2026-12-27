import Foundation

/// Everything that can be customized. Saved as one piece; settings added in later versions start at their default.
public struct Preferences: Codable, Equatable, Sendable {
    public enum Glass: String, Codable, Sendable, CaseIterable { case clear = "Clear", frosted = "Frosted", solid = "Solid" }
    public enum SeekBar: String, Codable, Sendable, CaseIterable { case wave = "Wave", calm = "Calm wave", line = "Straight line", waveform = "Waveform" }
    public enum StartPage: String, Codable, Sendable, CaseIterable { case home = "Home", search = "Search", songs = "Songs", albums = "Albums", artists = "Artists", playlists = "Playlists", stats = "Stats", files = "My Files" }
    public enum DiscordStatus: String, Codable, Sendable, CaseIterable { case song = "Song", artist = "Artist", app = "App name" }

    public enum MenuBarText: String, Codable, Sendable, CaseIterable { case none = "Icon only", song = "Song", lyric = "Lyrics" }
    public enum HotKeyAction: String, Codable, Sendable, CaseIterable {
        case playPause = "Play or pause", next = "Next song", previous = "Previous song", like = "Like this song", louder = "Volume up", quieter = "Volume down", show = "Show Wave", lyrics = "Floating lyrics", ambient = "Ambient mode", forward = "Skip ahead", back = "Skip back"
    }
    /// A key and its modifiers, in the numbers macOS uses for shortcuts that work everywhere.
    public struct HotKey: Codable, Equatable, Hashable, Sendable {
        public var key: UInt32, modifiers: UInt32, label: String
        public init(key: UInt32, modifiers: UInt32, label: String) { self.key = key; self.modifiers = modifiers; self.label = label }
    }

    public enum AccentSource: String, Codable, Sendable, CaseIterable { case theme = "Theme", cover = "Album cover", custom = "My color" }
    public enum FontFace: String, Codable, Sendable, CaseIterable { case standard = "Standard", rounded = "Rounded", serif = "Serif", mono = "Mono", custom = "Other" }
    public enum LyricFace: String, Codable, Sendable, CaseIterable { case app = "Same as Wave", standard = "Standard", rounded = "Rounded", serif = "Serif", mono = "Mono" }
    public enum Weight: String, Codable, Sendable, CaseIterable { case regular = "Regular", medium = "Medium", semibold = "Semibold", bold = "Bold", heavy = "Heavy" }
    public enum Align: String, Codable, Sendable, CaseIterable { case left = "Left", center = "Center", right = "Right" }
    public enum Click: String, Codable, Sendable, CaseIterable { case single = "One click", double = "Double-click" }
    public enum PlayerStyle: String, Codable, Sendable, CaseIterable { case floating = "Floating", docked = "Full width" }
    public enum CoverShape: String, Codable, Sendable, CaseIterable { case round = "Round", square = "Square", hidden = "Hidden" }
    public enum Backdrop: String, Codable, Sendable, CaseIterable { case colors = "Album colors", moving = "Moving colors", plain = "Plain" }
    public enum Corner: String, Codable, Sendable, CaseIterable { case topRight = "Top right", topLeft = "Top left", bottomRight = "Bottom right", bottomLeft = "Bottom left" }
    public enum Backing: String, Codable, Sendable, CaseIterable { case glass = "Glass", solid = "Solid", none = "None" }
    public enum ClockStyle: String, Codable, Sendable, CaseIterable { case system = "Mac's setting", twelve = "12-hour", day = "24-hour" }
    public enum Power: String, Codable, Sendable, CaseIterable { case smooth = "Smoothest", balanced = "Balanced", saver = "Power saver" }
    /// The buttons at the end of the player.
    public enum PlayerButton: String, Codable, Sendable, CaseIterable { case like = "Like", lyrics = "Lyrics", queue = "Queue", sleep = "Sleep timer", share = "Share", volume = "Volume", speakers = "Speakers", mini = "Mini player", ambient = "Ambient mode", floating = "Floating lyrics" }
    public enum SidebarItem: String, Codable, Sendable, CaseIterable { case home = "Home", search = "Search", songs = "Songs", albums = "Albums", artists = "Artists", playlists = "Playlists", stats = "Stats", files = "My Files", server = "My Server" }
    /// Which copy of a song plays when it's both a file and on Tidal.
    public enum SourceOrder: String, Codable, Sendable, CaseIterable { case best = "Best quality", files = "My files", tidal = "Tidal" }
    /// Which copy comes first when a song is both on this Mac and on the server.
    public enum OwnOrder: String, Codable, Sendable, CaseIterable { case best = "Best quality", files = "This Mac", server = "Server" }
    public enum SourceSide: String, Codable, Sendable, CaseIterable { case files = "My files", tidal = "Tidal" }
    public enum TidalLimit: String, Codable, Sendable, CaseIterable { case low = "Low", high = "High", max = "Max" }
    public enum HomeSection: String, Codable, Sendable, CaseIterable { case tiles = "Playlist shortcuts", pins = "Pinned", mixes = "Made for you", recent = "Recently played", added = "Recently added" }

    // Colors
    public var themeID = "black"
    /// A second theme for light mode. Empty means the same one.
    public var lightThemeID = ""
    public var accentSource = AccentSource.theme, accentColor = "#FF6B4A"
    public var strongText = false
    /// How strongly album colors light things up.
    public var glowAmount = 0.55
    public var picture = false, pictureDim = 0.55, pictureBlur = 0.3
    // Shapes and text
    public var glass = Glass.frosted, glassTint = 1.0
    public var cornerScale = 1.0
    public var cardWidth = 168.0
    public var font = FontFace.standard, fontName = "", textScale = 1.0
    public var animates = true, animationSpeed = 1.0
    // Sidebar
    public var sidebarOrder = SidebarItem.allCases.map(\.rawValue), sidebarHidden: [String] = []
    public var sidebarIcons = true, sidebarPins = true, sidebarPlaylists = true, sidebarCovers = true, sidebarRow = 32.0
    // Home
    public var startPage = StartPage.home
    public var showsGreeting = true, greeting = ""
    public var homeOrder = HomeSection.allCases.map(\.rawValue), homeHidden: [String] = []
    public var tileCount = 8.0, shelfCount = 20.0
    // Songs
    public var rowHeight = 52.0
    public var rowCovers = true, rowArtist = true, rowAlbum = true, rowTime = true, rowExplicit = true, rowLines = false, rowStripes = false, rowSource = true
    public var click = Click.single
    // Player
    public var playerStyle = PlayerStyle.floating, playerWidth = 1060.0, playerHeight = 62.0, playerCover = CoverShape.round
    public var playerModes = false, playerTimes = true
    public var buttonOrder = PlayerButton.allCases.map(\.rawValue), buttonsHidden = [PlayerButton.mini, .ambient, .floating].map(\.rawValue)
    public var seekBar = SeekBar.wave, seekThickness = 2.5, seekSpeed = 1.0, seekKnob = true
    /// Wave may measure how loud Tidal is. A theme can pick the style but never turn this on.
    public var measuresWaveform = false
    public var showsQuality = true, showsRemaining = false, showsVolume = false
    public var smartShuffle = true, sleepFades = true
    public var volumeStep = 5.0, skipSeconds = 10.0, spacePlays = true
    // Full window
    public var stageCover = 1.0, stageCoverRight = false, stageRound = false, stageText = true, stageAlbum = true, stageShrinks = true, stageHides = false
    public var stageBackdrop = Backdrop.colors
    // Lyrics
    public var lyricScale = 1.0, lyricSideScale = 1.0
    public var lyricFace = LyricFace.app, lyricWeight = Weight.bold, lyricAlign = Align.left, lyricSpacing = 1.0
    public var lyricWords = true, lyricLift = true, lyricAccent = false
    public var lyricBlur = 1.0, lyricDim = 0.3, lyricPosition = 0.38
    /// Seconds. Above zero shows lyrics earlier.
    public var lyricOffset = 0.0
    /// Extra correction for each speaker, by its ID.
    public var speakerTiming: [String: Double] = [:]
    /// Extra correction for each song's lyrics, by its ID.
    public var songTiming: [String: Double] = [:]
    // Outside the main window
    public var menuBar = true, menuBarText = MenuBarText.none
    public var songPopup = true, popupCorner = Corner.topRight, popupSeconds = 4.0
    public var floatingLyrics = false, floatingScale = 1.0, floatingLocked = false, floatingNext = true, floatingBacking = Backing.glass
    public var ambientClock = true, ambientLyrics = true, ambientCover = true, ambientMoves = true, ambientScale = 1.0, clockStyle = ClockStyle.system
    public var miniSize = 260.0, miniOnTop = true
    /// By the action's name.
    public var hotKeys: [String: HotKey] = [:]
    // Listening
    public var keepsStats = true, lastFM = false
    // Files and sources
    public var musicFolders: [String] = []
    public var sourceOrder = SourceOrder.best, sourceTie = SourceSide.files, ownOrder = OwnOrder.best, tidalLimit = TidalLimit.max
    /// Files may play in place of Tidal's songs, and the other way around.
    public var swapsToFiles = true, swapsToTidal = true
    /// Only the same recording ID counts as the same song.
    public var matchesStrictly = false
    /// Songs that play from the server count as played there.
    public var countsOnServer = true
    public var mixesFiles = true, hidesCopies = true, shortestFile = 0.0
    // Mouse wheel
    public var glides = true
    public var glideDistance = 40.0
    // Resources
    public var power = Power.balanced, savesOnBattery = true, restsTidal = true, inIsland = false, coverMemory = 64.0, quitsTidal = false
    // Discord
    public var discordOn = false
    public var discordID = ""
    public var discordStatus = DiscordStatus.song
    public var discordCover = true, discordAlbum = true, discordTime = true, discordLink = true

    public init() {}

    /// What a theme file may change. Nothing here can affect the account, Discord, shortcuts or what's kept.
    public static let lookKeys: Set<String> = ["accentSource", "accentColor", "strongText", "glowAmount", "glass", "glassTint", "cornerScale", "cardWidth", "font", "fontName", "textScale", "animates", "animationSpeed",
        "sidebarOrder", "sidebarHidden", "sidebarIcons", "sidebarPins", "sidebarPlaylists", "sidebarCovers", "sidebarRow", "homeOrder", "homeHidden", "tileCount", "shelfCount",
        "rowHeight", "rowCovers", "rowArtist", "rowAlbum", "rowTime", "rowExplicit", "rowLines", "rowStripes", "rowSource", "playerStyle", "playerWidth", "playerHeight", "playerCover", "playerModes", "playerTimes", "buttonOrder", "buttonsHidden",
        "seekBar", "seekThickness", "seekSpeed", "seekKnob", "showsQuality", "showsRemaining", "showsVolume", "stageCover", "stageCoverRight", "stageRound", "stageText", "stageAlbum", "stageShrinks", "stageBackdrop",
        "lyricScale", "lyricSideScale", "lyricFace", "lyricWeight", "lyricAlign", "lyricSpacing", "lyricWords", "lyricLift", "lyricAccent", "lyricBlur", "lyricDim", "lyricPosition"]
    /// Personal things that a reset or an imported settings file leaves alone.
    public static let personalKeys: Set<String> = ["hotKeys", "musicFolders", "countsOnServer", "measuresWaveform", "speakerTiming", "songTiming", "keepsStats", "lastFM", "discordOn", "discordID", "discordStatus", "discordCover", "discordAlbum", "discordTime", "discordLink"]
    /// How far each number can go, for the sliders and for files made by hand.
    public static let ranges: [WritableKeyPath<Self, Double> & Sendable: ClosedRange<Double>] = [\.glowAmount: 0...1.4, \.pictureDim: 0...0.95, \.pictureBlur: 0...1, \.glassTint: 0...2, \.cornerScale: 0...2.4, \.cardWidth: 110...300, \.textScale: 0.85...1.25, \.animationSpeed: 0.5...2.5,
        \.sidebarRow: 24...44, \.tileCount: 2...16, \.shelfCount: 5...40, \.rowHeight: 34...84, \.playerWidth: 640...1600, \.playerHeight: 52...84, \.seekThickness: 1.5...6, \.seekSpeed: 0.25...3, \.volumeStep: 1...20, \.skipSeconds: 5...60,
        \.stageCover: 0.5...1.4, \.lyricScale: 0.6...1.8, \.lyricSideScale: 0.7...1.6, \.lyricSpacing: 0.4...2, \.lyricBlur: 0...2, \.lyricDim: 0.1...0.7, \.lyricPosition: 0.15...0.6, \.lyricOffset: -2...2,
        \.popupSeconds: 2...12, \.floatingScale: 0.7...1.8, \.ambientScale: 0.7...1.3, \.miniSize: 220...420, \.glideDistance: 15...100, \.coverMemory: 24...256, \.shortestFile: 0...120]
    private mutating func tidy() {
        for (k, r) in Self.ranges { self[keyPath: k] = min(max(self[keyPath: k], r.lowerBound), r.upperBound) }
        speakerTiming = speakerTiming.mapValues { min(max($0, -3), 3) }; songTiming = songTiming.mapValues { min(max($0, -3), 3) }
        // Lists keep only names this version knows, each once, with anything new at the end.
        func full<T: RawRepresentable & CaseIterable>(_ l: [String], _: T.Type) -> [String] where T.RawValue == String { let all = T.allCases.map(\.rawValue); var seen = Set<String>(); let have = l.filter { all.contains($0) && seen.insert($0).inserted }; return have + all.filter { !seen.contains($0) } }
        sidebarOrder = full(sidebarOrder, SidebarItem.self); homeOrder = full(homeOrder, HomeSection.self); buttonOrder = full(buttonOrder, PlayerButton.self)
        sidebarHidden.removeAll { $0 == SidebarItem.home.rawValue } // Settings offers no way to bring Home back.
        fontName = String(fontName.prefix(80)); greeting = String(greeting.prefix(60))
    }
    private var json: [String: Any] { (try? JSONEncoder().encode(self)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }

    /// Takes over the values it understands, one at a time if it has to, so one bad value can't reset the others.
    public mutating func merge(_ new: [String: Any]) {
        var all = json; let known = new.filter { all[$0.key] != nil }
        func made(_ d: [String: Any]) -> Self? { (try? JSONSerialization.data(withJSONObject: d)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } }
        if let whole = made(all.merging(known) { $1 }) { self = whole }
        else { for (key, value) in known { let before = all[key]; all[key] = value; if let next = made(all) { self = next } else { all[key] = before } } }
        tidy()
    }
    public mutating func merge(_ theme: [String: Value]) { merge(theme.filter { Self.lookKeys.contains($0.key) }.mapValues(\.any)) }
    /// The settings that differ from the defaults, to go with a theme.
    public var look: [String: Value] {
        let base = Self().json, d = (try? JSONEncoder().encode(self)) ?? Data(), all = (try? JSONDecoder().decode([String: Value?].self, from: d.filteredForValues)) ?? [:]
        return all.compactMapValues { $0 }.filter { k, v in Self.lookKeys.contains(k) && !((base[k] as? NSObject)?.isEqual(v.any) ?? false) }
    }
    /// Every setting except personal ones, as a file.
    public func settingsFile() throws -> Data { try JSONSerialization.data(withJSONObject: ["waveSettings": json.filter { !Self.personalKeys.contains($0.key) }], options: [.prettyPrinted, .sortedKeys]) }
    /// Returns whether the file held settings.
    public mutating func read(settingsFile d: Data) -> Bool {
        guard d.count <= 256 << 10, let all = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let new = all["waveSettings"] as? [String: Any] else { return false }
        merge(new.filter { !Self.personalKeys.contains($0.key) }); return true
    }
    public mutating func reset() { let keep = json.filter { Self.personalKeys.contains($0.key) }; self = Self(); merge(keep) }

    public init(saved: Data?) {
        self.init()
        guard let saved, var old = (try? JSONSerialization.jsonObject(with: saved)) as? [String: Any] else { return }
        // Settings that used to be a few fixed choices.
        func move(_ from: String, _ to: String, _ values: [String: Any]) { if old[to] == nil, let v = (old[from] as? String).flatMap({ values[$0] }) { old[to] = v } }
        move("shade", "themeID", ["Gray": "graphite"]); move("glow", "glowAmount", ["Off": 0.0, "Subtle": 0.55, "Vivid": 1.0]); move("corners", "cornerScale", ["Sharp": 0.2, "Soft": 1.0, "Round": 1.9])
        move("cards", "cardWidth", ["Small": 132.0, "Medium": 168.0, "Large": 220.0]); move("rows", "rowHeight", ["Small": 42.0, "Medium": 52.0, "Large": 66.0])
        if let b = old["lyricBlur"] as? Bool, CFGetTypeID(old["lyricBlur"] as CFTypeRef) == CFBooleanGetTypeID() { old["lyricBlur"] = b ? 1.0 : 0.0 }
        if old["lyricCentered"] as? Bool == true, old["lyricAlign"] == nil { old["lyricAlign"] = "Center" }
        if old["homeHidden"] == nil { old["homeHidden"] = [("showsTiles", "Playlist shortcuts"), ("showsPins", "Pinned"), ("showsMixes", "Made for you"), ("showsRecent", "Recently played"), ("showsAdded", "Recently added")].filter { old[$0.0] as? Bool == false }.map(\.1) }
        merge(old)
    }
}
private extension Data {
    /// Drops the values that aren't simple, such as shortcuts.
    var filteredForValues: Data {
        let all = (try? JSONSerialization.jsonObject(with: self)) as? [String: Any] ?? [:]
        return (try? JSONSerialization.data(withJSONObject: all.filter { !($0.value is [String: Any]) })) ?? Data()
    }
}
