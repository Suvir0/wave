import AppKit
import SwiftUI
import WaveCore

/// The colors and fonts in use right now. Observed, so whatever reads them redraws when they change and nothing else does.
@Observable final class Look {
    nonisolated(unsafe) static let current = Look()
    /// One color for both modes, ready for SwiftUI and AppKit.
    struct Pair { let ns: NSColor, color: Color
        init(_ l: Hex, _ d: Hex) { ns = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d.ns : l.ns }; color = Color(nsColor: ns) }
    }
    struct Colors {
        let canvas, canvasEnd, raised, sidebar, ink, soft, faint, line, hover, glass: Pair
        init(_ l: Palette.Full, _ d: Palette.Full) {
            func p(_ k: KeyPath<Palette.Full, Hex>) -> Pair { Pair(l[keyPath: k], d[keyPath: k]) }
            canvas = p(\.background); canvasEnd = p(\.backgroundEnd); raised = p(\.surface); sidebar = p(\.sidebar); ink = p(\.text); soft = p(\.secondaryText); faint = p(\.faint); line = p(\.line); hover = p(\.hover); glass = p(\.glass)
        }
    }
    private(set) var colors: Colors
    private(set) var accent: Pair
    private(set) var onAccent: Pair
    /// Goes up whenever anything here changes, for the parts drawn outside SwiftUI.
    private(set) var version = 0
    private(set) var scale = 1.0
    private(set) var face = Preferences.FontFace.standard
    private(set) var family = ""
    @ObservationIgnored private var shown: [Palette.Full] = []
    private init() {
        let l = Theme.black.palette(dark: false).full(), d = Theme.black.palette(dark: true).full()
        colors = Colors(l, d); accent = Pair(l.accent, d.accent); onAccent = Pair(l.onAccent, d.onAccent); shown = [l, d]
    }
    func use(light l: Palette.Full, dark d: Palette.Full) {
        guard [l, d] != shown else { return }
        func base(_ p: Palette.Full) -> Palette.Full { var p = p; p.accent = p.text; p.onAccent = p.text; return p }
        // A new accent alone, as when it follows the cover, leaves everything else be.
        if shown.map(base) != [l, d].map(base) { colors = Colors(l, d) }
        accent = Pair(l.accent, d.accent); onAccent = Pair(l.onAccent, d.onAccent); shown = [l, d]; version += 1
    }
    func use(_ p: Preferences) {
        guard scale != p.textScale || face != p.font || family != p.fontName else { return }
        scale = p.textScale; face = p.font; family = p.fontName; version += 1
    }
}
extension Hex {
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    init(_ c: Color) { let n = NSColor(c).usingColorSpace(.sRGB) ?? .black; self.init(n.redComponent, n.greenComponent, n.blueComponent, n.alphaComponent) }
}

extension Color {
    static var canvas: Color { Look.current.colors.canvas.color }
    static var canvasEnd: Color { Look.current.colors.canvasEnd.color }
    static var raised: Color { Look.current.colors.raised.color }
    static var hover: Color { Look.current.colors.hover.color }
    static var ink: Color { Look.current.colors.ink.color }
    static var inkSoft: Color { Look.current.colors.soft.color }
    static var inkFaint: Color { Look.current.colors.faint.color }
    static var hairline: Color { Look.current.colors.line.color }
    /// The theme's highlight color: play buttons, the seek bar, whatever is switched on.
    static var accent: Color { Look.current.accent.color }
    static var onAccent: Color { Look.current.onAccent.color }
}

// MARK: Fonts
extension Font {
    /// Wave's own text, in the chosen font and size.
    static func ui(size: CGFloat, weight: Weight = .regular, design: Design? = nil) -> Font { face(size: size * Look.current.scale, weight: weight, design: design) }
    /// The chosen font at exactly this size.
    static func face(size: CGFloat, weight: Weight = .regular, design: Design? = nil, _ face: Preferences.FontFace? = nil) -> Font {
        let face = face ?? Look.current.face
        if design == nil, face == .custom, let f = NSFont.named(Look.current.family, size, weight.ns) { return Font(f as CTFont) }
        return .system(size: size, weight: weight, design: design ?? face.design)
    }
}
extension NSFont {
    static func ui(_ size: CGFloat, _ weight: Weight = .regular) -> NSFont { face(size * Look.current.scale, weight) }
    static func face(_ size: CGFloat, _ weight: Weight, _ face: Preferences.FontFace? = nil) -> NSFont {
        let face = face ?? Look.current.face
        if face == .custom, let f = named(Look.current.family, size, weight) { return f }
        let base = systemFont(ofSize: size, weight: weight)
        let design: NSFontDescriptor.SystemDesign = switch face { case .rounded: .rounded; case .serif: .serif; case .mono: .monospaced; default: .default }
        return base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }
    /// A font installed on this Mac, in the weight closest to the one asked for.
    static func named(_ family: String, _ size: CGFloat, _ weight: Weight) -> NSFont? {
        guard !family.isEmpty else { return nil }
        let w = weight.rawValue <= 0.05 ? 5 : weight.rawValue <= 0.25 ? 6 : weight.rawValue <= 0.35 ? 8 : weight.rawValue <= 0.45 ? 9 : 10
        return NSFontManager.shared.font(withFamily: family, traits: [], weight: w, size: size)
    }
    var digits: NSFont {
        NSFont(descriptor: fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]]]), size: pointSize) ?? self
    }
}
extension Preferences.FontFace { var design: Font.Design? { switch self { case .standard, .custom: nil; case .rounded: .rounded; case .serif: .serif; case .mono: .monospaced } } }
extension Font.Weight { var ns: NSFont.Weight { switch self { case .thin: .thin; case .medium: .medium; case .semibold: .semibold; case .bold: .bold; case .heavy: .heavy; default: .regular } } }
extension Preferences.Weight { var font: Font.Weight { switch self { case .regular: .regular; case .medium: .medium; case .semibold: .semibold; case .bold: .bold; case .heavy: .heavy } } }
extension Preferences.Align {
    var text: TextAlignment { switch self { case .left: .leading; case .center: .center; case .right: .trailing } }
    var frame: Alignment { switch self { case .left: .leading; case .center: .center; case .right: .trailing } }
    var stack: HorizontalAlignment { switch self { case .left: .leading; case .center: .center; case .right: .trailing } }
    var unit: UnitPoint { switch self { case .left: .leading; case .center: .center; case .right: .trailing } }
}
extension Preferences {
    private var lyricFont: FontFace? { switch lyricFace { case .app: nil; case .standard: .standard; case .rounded: .rounded; case .serif: .serif; case .mono: .mono } }
    func lyricFont(_ size: CGFloat) -> Font { .face(size: size, weight: lyricWeight.font, lyricFont) }
    func lyricNSFont(_ size: CGFloat) -> NSFont { .face(size, lyricWeight.font.ns, lyricFont) }
    var waveHeight: Double { switch seekBar { case .wave: 0.2; case .calm: 0.09; case .line, .waveform: 0 } }
    func shows(_ b: PlayerButton) -> Bool { !buttonsHidden.contains(b.rawValue) }
    var buttons: [PlayerButton] { buttonOrder.filter { !buttonsHidden.contains($0) }.compactMap(PlayerButton.init) }
}
/// How often moving parts redraw.
struct Pace: Equatable {
    var words: Float, wave: Float, moves: Bool, blurs: Bool
    init(_ p: Preferences.Power) { switch p { case .smooth: self.init(120, 60, true, true); case .balanced: self.init(60, 24, true, true); case .saver: self.init(24, 0, false, false) } }
    private init(_ w: Float, _ v: Float, _ m: Bool, _ b: Bool) { words = w; wave = v; moves = m; blurs = b }
}

// MARK: Behind everything
/// The window's background: a color, a fade between two, or a picture.
struct Backdrop: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ZStack {
            LinearGradient(colors: [.canvas, .canvasEnd], startPoint: .top, endPoint: .bottom)
            if model.prefs.picture, let p = model.backdrop {
                Color.clear.overlay { Image(decorative: p, scale: 1).resizable().interpolation(.medium).scaledToFill() }.clipped()
                Color.canvas.opacity(model.prefs.pictureDim)
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
