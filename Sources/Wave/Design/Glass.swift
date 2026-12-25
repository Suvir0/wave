import SwiftUI
import WaveCore

/// The one glass surface everything floating is made of, so one setting changes them all.
struct Surface<S: InsettableShape>: ViewModifier {
    @Environment(AppModel.self) private var model
    var shape: S, interactive: Bool, heavy: Bool
    func body(content: Content) -> some View {
        switch model.prefs.glass {
        case .clear: content.glassEffect(.clear.tint(Look.current.colors.glass.color.opacity(min(0.95, (heavy ? 0.6 : 0.3) * model.prefs.glassTint))).interactive(interactive), in: shape)
        case .frosted: content.glassEffect(.regular.tint(Look.current.colors.glass.color.opacity(min(0.95, (heavy ? 0.5 : 0.18) * model.prefs.glassTint))).interactive(interactive), in: shape)
        case .solid: content.background(Color.raised, in: shape).overlay(shape.strokeBorder(Color.hairline).allowsHitTesting(false))
        }
    }
}
extension View {
    /// `heavy` keeps text readable over busy pages.
    func surface<S: InsettableShape>(_ shape: S, interactive: Bool = false, heavy: Bool = false) -> some View { modifier(Surface(shape: shape, interactive: interactive, heavy: heavy)) }
}

/// A capsule of glass that reacts to the pointer. The main one on a page is solid, because tinted glass loses its color in background windows.
struct GlassButtonStyle: ButtonStyle {
    var isMain = false, height: CGFloat = 36
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label.font(.ui(size: 13, weight: .semibold)).lineLimit(1).fixedSize().padding(.horizontal, height / 2).frame(height: height).contentShape(.capsule)
        Group {
            if isMain { label.foregroundStyle(Color.onAccent).background(Color.accent, in: .capsule).opacity(configuration.isPressed ? 0.7 : 1) }
            else { label.surface(.capsule, interactive: true) }
        }.opacity(isEnabled ? 1 : 0.45)
    }
}

/// Colors taken from a cover: the picture, blurred until only its colors are left.
struct Glow: View {
    @Environment(\.colorScheme) private var scheme
    var artwork: Artwork
    @State private var shown: (artwork: Artwork, soft: SoftImage)?
    var body: some View {
        let ready = shown?.artwork == artwork ? shown?.soft : SoftImage.ready(artwork)
        ZStack {
            if let s = ready ?? shown?.soft {
                // Bright covers are toned down in dark mode, and dark ones in light mode, so text on top stays readable.
                let far = scheme == .dark ? s.brightness : 1 - s.brightness
                Image(decorative: s.image, scale: 1).resizable().interpolation(.high).scaledToFill()
                    .overlay(Color.canvas.opacity(0.28 + 0.5 * far)).id(artwork).transition(.opacity)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipped()
        .animation(.easeInOut(duration: 0.6), value: ready?.id)
        .task(id: artwork) { guard shown?.artwork != artwork else { return }; if let s = await SoftImage.load(artwork) { shown = (artwork, s) } }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A small blurred copy of a cover. Blurred once and then stretched, so showing it costs nothing.
final class SoftImage: Sendable {
    let id = UUID(), image: CGImage, brightness: Double
    /// The cover's strongest color, for an accent that follows the music.
    let accent: Hex?
    private init(image: CGImage, brightness: Double, accent: Hex?) { self.image = image; self.brightness = brightness; self.accent = accent }
    @MainActor private static let made: NSCache<NSString, SoftImage> = { let c = NSCache<NSString, SoftImage>(); c.countLimit = 60; return c }()
    @MainActor static func ready(_ a: Artwork) -> SoftImage? { made.object(forKey: "\(a)" as NSString) }
    @MainActor static func load(_ a: Artwork) async -> SoftImage? {
        if let s = ready(a) { return s }
        guard let cover = await CoverImage.load(a, .small), let s = await soften(cover) else { return nil }
        made.setObject(s, forKey: "\(a)" as NSString)
        return s
    }
    @concurrent private static func soften(_ cover: CGImage) async -> SoftImage? {
        let n = 64
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let small = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        small.interpolationQuality = .medium; small.draw(cover, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let picture = small.makeImage() else { return nil }
        let box = CGRect(x: 0, y: 0, width: n, height: n)
        let out = CIImage(cgImage: picture).clampedToExtent().applyingGaussianBlur(sigma: 9).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5]).cropped(to: box)
        guard let made = CIContext(options: [.useSoftwareRenderer: false]).createCGImage(out, from: box) else { return nil }
        let bytes = UnsafeBufferPointer(start: small.data?.assumingMemoryBound(to: UInt8.self), count: n * n * 4)
        var sum = 0.0; for i in stride(from: 0, to: bytes.count, by: 4) { sum += 0.2126 * Double(bytes[i]) + 0.7152 * Double(bytes[i + 1]) + 0.0722 * Double(bytes[i + 2]) }
        return SoftImage(image: made, brightness: sum / Double(n * n) / 255, accent: strongest(bytes))
    }
}

extension SoftImage {
    /// Sorts pixels into twelve hues and averages the one that's both vivid and common. Nil for gray covers.
    private static func strongest(_ b: UnsafeBufferPointer<UInt8>) -> Hex? {
        var bins = [(w: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        for i in stride(from: 0, to: b.count, by: 4) {
            let r = Double(b[i]) / 255, g = Double(b[i + 1]) / 255, l = Double(b[i + 2]) / 255, hi = max(r, g, l), lo = min(r, g, l), c = hi - lo
            guard c > 0.16 else { continue }
            let h = hi == r ? ((g - l) / c).truncatingRemainder(dividingBy: 6) : hi == g ? (l - r) / c + 2 : (r - g) / c + 4, n = Int((h < 0 ? h + 6 : h) * 2) % 12, w = c * c
            bins[n].w += w; bins[n].r += r * w; bins[n].g += g * w; bins[n].b += l * w
        }
        guard let top = bins.max(by: { $0.w < $1.w }), top.w > 12 else { return nil }
        let r = top.r / top.w, g = top.g / top.w, l = top.b / top.w, k = max(1, 0.8 / max(r, g, l, 0.01))
        return Hex(r * k, g * k, l * k)
    }
}

/// A cover as a picture, including the drawn ones in the sample library.
@MainActor enum CoverImage {
    static func load(_ a: Artwork, _ size: ImageStore.Size) async -> CGImage? {
        switch a {
        case .none: return nil
        case .remote(let url): return await ImageStore.shared.load(url, size)
        case .pattern:
            let r = ImageRenderer(content: ArtworkView(artwork: a, radius: 0).environment(\.cornerScale, 1).frame(width: 320, height: 320)); r.scale = 2
            return r.cgImage
        }
    }
}

private struct CornerScale: EnvironmentKey { static let defaultValue = 1.0 }
extension EnvironmentValues { var cornerScale: Double { get { self[CornerScale.self] } set { self[CornerScale.self] = newValue } } }
