import Foundation

/// A color as people write it: "#RRGGBB", or "#RRGGBBAA" to make it see-through.
public struct Hex: Codable, Equatable, Hashable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { func c(_ x: Double) -> Double { min(max(x, 0), 1) }; self.r = c(r); self.g = c(g); self.b = c(b); self.a = c(a) }
    public init(white: Double, _ a: Double = 1) { self.init(white, white, white, a) }
    public init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines); if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 || s.count == 4 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, s.allSatisfy(\.isHexDigit), let v = UInt64(s, radix: 16) else { return nil }
        let n = s.count == 8 ? v : v << 8 | 0xFF
        self.init(Double(n >> 24 & 0xFF) / 255, Double(n >> 16 & 0xFF) / 255, Double(n >> 8 & 0xFF) / 255, Double(n & 0xFF) / 255)
    }
    public init(from d: any Decoder) throws {
        let c = try d.singleValueContainer(), s = try c.decode(String.self)
        guard let h = Hex(s) else { throw ThemeError.badColor(String(s.prefix(30))) }
        self = h
    }
    public func encode(to e: any Encoder) throws { var c = e.singleValueContainer(); try c.encode(text) }
    public var text: String { let v = [r, g, b, a].map { Int(($0 * 255).rounded()) }; return "#" + (a < 0.998 ? v : Array(v.prefix(3))).map { String(format: "%02X", $0) }.joined() }
    public func mixed(with o: Hex, _ t: Double) -> Hex { Hex(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t, a + (o.a - a) * t) }
    public func faded(_ a: Double) -> Hex { Hex(r, g, b, a) }
    public var luminance: Double { func l(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }; return 0.2126 * l(r) + 0.7152 * l(g) + 0.0722 * l(b) }
    /// How far apart two colors are for reading, from 1 to 21.
    public func contrast(_ o: Hex) -> Double { let x = luminance, y = o.luminance; return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
    /// The same color, moved toward white or black until it can be seen on `back`.
    public func readable(on back: Hex, _ least: Double = 3) -> Hex {
        let to = back.luminance < 0.18 ? Hex(white: 1) : Hex(white: 0); var c = self
        for n in 1...20 where c.contrast(back) < least { c = mixed(with: to, Double(n) / 20) }
        return c
    }
}

public enum ThemeError: LocalizedError, Equatable {
    case tooBig, notATheme, badColor(String), noColors, noName
    public var errorDescription: String? {
        switch self {
        case .tooBig: "That file is too big to be a theme."
        case .notATheme: "That isn't a Wave theme."
        case .badColor(let c): "“\(c)” isn't a color. Colors look like #1A2B3C."
        case .noColors: "That theme has no colors. It needs a “dark” or “light” part."
        case .noName: "That theme has no name."
        }
    }
}

/// Colors for one mode. Only the background and text are needed; the rest is worked out from them.
public struct Palette: Codable, Equatable, Hashable, Sendable {
    public var background: Hex, text: Hex
    /// The bottom of a background that fades from one color to another.
    public var backgroundEnd: Hex?
    public var accent: Hex?, onAccent: Hex?, surface: Hex?, sidebar: Hex?, secondaryText: Hex?, faint: Hex?, line: Hex?, hover: Hex?, glass: Hex?
    public init(background: Hex, text: Hex, accent: Hex? = nil, surface: Hex? = nil, sidebar: Hex? = nil, backgroundEnd: Hex? = nil) {
        self.background = background; self.text = text; self.accent = accent; self.surface = surface; self.sidebar = sidebar; self.backgroundEnd = backgroundEnd
    }
    public struct Full: Equatable, Sendable { public var background, backgroundEnd, text, accent, onAccent, surface, sidebar, secondaryText, faint, line, hover, glass: Hex }
    public func full(accent custom: Hex? = nil, strong: Bool = false) -> Full {
        let base = background.faded(1), accent = custom.map { $0.readable(on: base) } ?? accent ?? text, soft = secondaryText ?? { var t = 0.645; while t < 0.95, base.mixed(with: text, t).contrast(base) < 4.6 { t += 0.02 }; return base.mixed(with: text, t) }()
        return Full(background: base, backgroundEnd: backgroundEnd?.faded(1) ?? base, text: text, accent: accent,
             onAccent: (custom == nil ? onAccent : nil) ?? (accent == text ? base : Hex(white: 0).contrast(accent) > Hex(white: 1).contrast(accent) ? Hex(white: 0) : Hex(white: 1)),
             surface: surface ?? base.mixed(with: text, 0.085), sidebar: sidebar ?? .init(0, 0, 0, 0), secondaryText: strong ? soft.mixed(with: text, 0.5) : soft, faint: faint ?? base.mixed(with: text, 0.32),
             line: line ?? text.faded(0.11), hover: hover ?? text.faded(0.085), glass: glass ?? base)
    }
    /// Whether the text is easy to read on every part of the background.
    public var isReadable: Bool { let c = full(); return min(text.contrast(c.background), text.contrast(c.backgroundEnd)) >= 4.5 }
}

/// One setting inside a theme file.
public enum Value: Codable, Equatable, Hashable, Sendable {
    case bool(Bool), number(Double), text(String), list([String])
    public init(from d: any Decoder) throws {
        let c = try d.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) } else if let n = try? c.decode(Double.self) { self = .number(n) } else if let s = try? c.decode(String.self) { self = .text(s) } else { self = .list(try c.decode([String].self)) }
    }
    public func encode(to e: any Encoder) throws {
        var c = e.singleValueContainer()
        switch self { case .bool(let b): try c.encode(b); case .number(let n): try c.encode(n); case .text(let s): try c.encode(s); case .list(let l): try c.encode(l) }
    }
    var any: Any { switch self { case .bool(let b): b; case .number(let n): n; case .text(let s): s; case .list(let l): l } }
}

/// A look people can make, save as a file and share. It only holds colors and settings, so it can't run anything.
public struct Theme: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String, name: String, author: String?
    public var dark: Palette?, light: Palette?
    /// Settings that come with the theme, such as corners, fonts and lyrics. Only those that affect the look count.
    public var settings: [String: Value]?
    public init(id: String = UUID().uuidString, name: String, author: String? = nil, dark: Palette?, light: Palette?, settings: [String: Value]? = nil) { self.id = id; self.name = name; self.author = author; self.dark = dark; self.light = light; self.settings = settings }
    enum CodingKeys: String, CodingKey { case id, name, author, dark, light, settings }
    public init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        guard let n = try c.decodeIfPresent(String.self, forKey: .name) else { throw ThemeError.noName }
        name = n; author = try c.decodeIfPresent(String.self, forKey: .author); dark = try c.decodeIfPresent(Palette.self, forKey: .dark); light = try c.decodeIfPresent(Palette.self, forKey: .light)
        settings = try c.decodeIfPresent([String: Value].self, forKey: .settings)
    }
    /// A theme made for one mode is used for both.
    public func palette(dark isDark: Bool) -> Palette { (isDark ? dark ?? light : light ?? dark) ?? Palette(background: .init(white: isDark ? 0 : 1), text: .init(white: isDark ? 1 : 0)) }
    public var hasBoth: Bool { dark != nil && light != nil }

    public static let fileExtension = "wavetheme"
    /// Reads a theme someone shared. Gives it a new ID, so it can never replace one that's already here.
    public static func read(_ data: Data) throws -> Theme {
        guard data.count <= 256 << 10 else { throw ThemeError.tooBig }
        var t: Theme
        do { t = try JSONDecoder().decode(Theme.self, from: data) }
        catch let e as ThemeError { throw e }
        catch let DecodingError.dataCorrupted(c) where c.underlyingError is ThemeError { throw c.underlyingError as! ThemeError }
        catch { throw ThemeError.notATheme }
        guard t.dark != nil || t.light != nil else { throw ThemeError.noColors }
        func tidy(_ s: String) -> String { String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(60)).trimmingCharacters(in: .whitespaces) }
        t.name = tidy(t.name); t.author = t.author.map(tidy).flatMap { $0.isEmpty ? nil : $0 }
        guard !t.name.isEmpty else { throw ThemeError.noName }
        t.settings = t.settings.map { $0.filter { Preferences.lookKeys.contains($0.key) } }.flatMap { $0.isEmpty ? nil : $0 }
        t.id = UUID().uuidString
        return t
    }
    public func file() throws -> Data { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; return try e.encode(self) }

    // MARK: Built in
    public static let black = Theme(id: "black", name: "Black and White", dark: gray(0, 0.085), light: gray(1, 0.955))
    public static let graphite = Theme(id: "graphite", name: "Graphite", dark: gray(0.115, 0.175), light: gray(0.93, 0.98))
    private static func gray(_ back: Double, _ raised: Double) -> Palette {
        var p = Palette(background: .init(white: back), text: .init(white: back < 0.5 ? 0.96 : 0.04), surface: .init(white: raised)); let d = back < 0.5
        p.secondaryText = .init(white: d ? 0.62 : 0.38); p.faint = .init(white: d ? 0.32 : 0.74); p.line = .init(white: d ? 1 : 0, d ? 0.11 : 0.09); p.hover = .init(white: d ? 1 : 0, d ? 0.09 : 0.055)
        return p
    }
    private static func make(_ id: String, _ name: String, _ d: (String, String, String, String?), _ l: (String, String, String, String?)) -> Theme {
        func p(_ c: (String, String, String, String?)) -> Palette { Palette(background: Hex(c.0)!, text: Hex(c.1)!, accent: Hex(c.2)!, backgroundEnd: c.3.flatMap(Hex.init)) }
        return Theme(id: id, name: name, dark: p(d), light: p(l))
    }
    public static let builtIn: [Theme] = [
        black, graphite,
        make("midnight", "Midnight", ("#0B1020", "#E8ECFA", "#8FA8FF", "#05070F"), ("#F3F5FC", "#141A2E", "#3D57C9", nil)),
        make("ocean", "Ocean", ("#06181D", "#E1F3F4", "#4FD1C5", "#030C10"), ("#EFF8F8", "#0C2A2F", "#0E7C78", nil)),
        make("forest", "Forest", ("#0D1510", "#E8F0E6", "#8CCB8A", "#070B08"), ("#F3F7F1", "#16241A", "#35713C", nil)),
        make("ember", "Ember", ("#17100D", "#F8ECE4", "#FF8A5B", "#0C0806"), ("#FCF5F0", "#2C1A12", "#B8441A", nil)),
        make("rose", "Rose", ("#180F14", "#F9EAF0", "#FF8FB3", "#0D080B"), ("#FDF4F7", "#2E1520", "#B63263", nil)),
        make("violet", "Violet", ("#120E1D", "#EFEAFA", "#B79CFF", "#09070F"), ("#F7F4FD", "#211738", "#6A41C9", nil)),
        make("gold", "Gold", ("#14120B", "#F6F0DE", "#E8C15A", "#0A0905"), ("#FBF8EE", "#2A2410", "#85651A", nil)),
        make("paper", "Paper", ("#1E1B17", "#EDE4D3", "#D9B98A", nil), ("#F6F0E4", "#2F2920", "#8A5A2B", nil)),
        Theme(id: "contrast", name: "High Contrast", dark: { var p = Palette(background: .init(white: 0), text: .init(white: 1), accent: Hex("#FFE600")!, surface: .init(white: 0.12)); p.secondaryText = .init(white: 0.86); p.line = .init(white: 1, 0.45); return p }(),
              light: { var p = Palette(background: .init(white: 1), text: .init(white: 0), accent: Hex("#0038B8")!, surface: .init(white: 0.92)); p.secondaryText = .init(white: 0.2); p.line = .init(white: 0, 0.5); return p }()),
    ]
}
