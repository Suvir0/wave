import SwiftUI
import WaveCore

struct ArtworkView: View {
    var artwork: Artwork
    var radius: CGFloat = 8
    var size = ImageStore.Size.card
    @Environment(\.cornerScale) private var cornerScale
    var body: some View {
        let radius = radius >= 100 ? radius : radius * cornerScale // 100 and up means a circle.
        Color.raised.aspectRatio(1, contentMode: .fit)
            .overlay {
                switch artwork {
                case .none: Image(systemName: "music.note").font(.title2).foregroundStyle(Color.inkFaint)
                case .remote(let url):
                    RemoteImage(url: url, size: size)
                case .pattern(let n): Pattern(n: n)
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.hairline, lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

private struct RemoteImage: View {
    var url: URL, size: ImageStore.Size
    @State private var loaded: (url: URL, image: CGImage)?
    var body: some View {
        // Covers seen before show at once, with no flash.
        let shown = loaded?.url == url ? loaded?.image : ImageStore.shared.ready(url, size)
        ZStack { if let shown { Image(decorative: shown, scale: 2).resizable().interpolation(.medium).scaledToFill().transition(.opacity) } }
            .task(id: url) {
                guard shown == nil else { return }
                // Rows that are only flying past don't load anything.
                if size == .small { try? await Task.sleep(for: .milliseconds(70)) }
                guard !Task.isCancelled, let new = await ImageStore.shared.load(url, size), !Task.isCancelled else { return }
                withAnimation(size == .small ? nil : .easeOut(duration: 0.2)) { loaded = (url, new) }
            }
    }
}

/// Drawn covers for the sample library.
private struct Pattern: View {
    var n: Int
    var body: some View {
        Canvas { c, size in
            let s = size.width
            func g(_ w: Double) -> GraphicsContext.Shading { .color(Color(white: w)) }
            func disc(_ x: Double, _ y: Double, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: (x - r) * s, y: (y - r) * s, width: 2 * r * s, height: 2 * r * s)) }
            func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Path { Path(CGRect(x: x * s, y: y * s, width: w * s, height: h * s)) }
            let full = box(0, 0, 1, 1)
            switch n % 8 {
            case 0:
                c.fill(full, with: g(0.85)); c.fill(disc(0.5, 0.58, 0.3), with: g(0.06)); c.fill(box(0, 0.58, 1, 0.42), with: g(0.54))
                for y in [0.68, 0.77, 0.87] { c.fill(box(0, y, 1, 0.015), with: g(0.85)) }
            case 1:
                c.fill(full, with: g(0.94))
                for (x, w) in [(0.14, 0.07), (0.29, 0.11), (0.48, 0.04), (0.6, 0.16), (0.82, 0.03)] { c.fill(box(x, 0, w, 1), with: g(0.08)) }
            case 2:
                c.fill(full, with: g(0.46))
                c.fill(Path { $0.move(to: .init(x: 0, y: s)); $0.addLine(to: .init(x: s / 2, y: s * 0.14)); $0.addLine(to: .init(x: s / 2, y: s)) }, with: g(0.93))
                c.fill(Path { $0.move(to: .init(x: s, y: s)); $0.addLine(to: .init(x: s / 2, y: s * 0.14)); $0.addLine(to: .init(x: s / 2, y: s)) }, with: g(0.1))
            case 3:
                c.fill(full, with: g(0.13))
                for r in stride(from: 0.22, to: 1.3, by: 0.16) { c.stroke(disc(1, 1, r), with: g(0.9), lineWidth: s * 0.02) }
            case 4:
                c.fill(full, with: g(0.22)); c.fill(disc(0.36, 0.5, 0.24), with: g(0.95)); c.fill(disc(0.64, 0.5, 0.24), with: .color(Color(white: 0.6).opacity(0.9)))
            case 5:
                c.fill(full, with: g(0.9))
                for i in 0..<6 { for j in 0..<6 { c.fill(disc(0.125 + Double(i) * 0.15, 0.125 + Double(j) * 0.15, 0.012 + Double((i * j + i) % 6) * 0.009), with: g(0.1)) } }
            case 6:
                c.fill(full, with: g(0.05))
                for i in 0..<7 { c.fill(box(Double(i) / 7, 1 - Double(i + 1) / 7, 1 / 7, Double(i + 1) / 7), with: g(0.2 + Double(i) * 0.11)) }
            default:
                c.fill(full, with: g(0.72))
                for y in stride(from: 0.2, through: 0.8, by: 0.12) {
                    c.stroke(Path { p in for x in 0...60 { let u = Double(x) / 60, pt = CGPoint(x: u * s, y: (y + sin(u * 9 + y * 8) * 0.05) * s); if x == 0 { p.move(to: pt) } else { p.addLine(to: pt) } } }, with: g(0.08), lineWidth: s * 0.022)
                }
            }
        }
    }
}
