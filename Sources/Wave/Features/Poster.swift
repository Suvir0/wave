import CoreImage.CIFilterBuiltins
import SwiftUI
import WaveCore

/// Everything a poster can show. Pictures are loaded beforehand, because a poster is drawn in one go.
struct PosterContent {
    var title: String, subtitle: String, detail = "", cover: CGImage? = nil, soft: CGImage? = nil, brightness = 0.5, link: URL?
    var lines: [String] = [], songs: [(title: String, artist: String)] = [], songCount = 0
    /// When each lyric line lights up in a video, in seconds.
    var lineTimes: [Double] = []
    var recap: RecapFacts?
}
struct RecapFacts { var minutes: Int, plays: Int, artist: String, song: String, album: String }
struct PosterStyle: Equatable {
    enum Look: String, CaseIterable, Identifiable { case glow = "Glow", mono = "Mono", vinyl = "Vinyl", type = "Type", print = "Print"; var id: String { rawValue } }
    enum Shape: String, CaseIterable, Identifiable {
        case story = "Story", post = "Post", square = "Square", wide = "Wallpaper"
        var id: String { rawValue }
        /// Drawn at this size and saved three times as large: 1080 pixels across, or 1920 for the wide one.
        var size: CGSize { switch self { case .story: .init(width: 360, height: 640); case .post: .init(width: 360, height: 450); case .square: .init(width: 360, height: 360); case .wide: .init(width: 640, height: 360) } }
    }
    var look = Look.glow, shape = Shape.story, isDark = true, showsCode = true, showsText = false, note = ""
}

struct PosterView: View {
    var content: PosterContent, style: PosterStyle
    /// Seconds into a video. Nil draws it standing still.
    var time: Double?
    private var size: CGSize { style.shape.size }
    private var isWide: Bool { style.shape == .wide }
    private var margin: CGFloat { 28 }
    private var ink: Color { style.isDark ? Color(white: 0.97) : Color(white: 0.05) }
    private var paper: Color { style.isDark ? Color(white: 0.03) : .white }
    private var isColored: Bool { style.look == .glow || style.look == .type || style.look == .print }

    var body: some View {
        ZStack {
            paper
            if isColored, let soft = content.soft {
                let far = style.isDark ? content.brightness : 1 - content.brightness
                backdrop(soft).frame(width: size.width, height: size.height).clipped()
                    .overlay(paper.opacity(0.15 + 0.55 * far))
                    .overlay(LinearGradient(colors: [paper.opacity(0), paper.opacity(0.4)], startPoint: .center, endPoint: .bottom))
            }
            main.padding(margin).frame(width: size.width, height: size.height)
        }
        .foregroundStyle(ink).frame(width: size.width, height: size.height).clipped().environment(\.colorScheme, style.isDark ? .dark : .light)
    }

    /// In a video, two copies of the colors turn slowly over each other.
    @ViewBuilder private func backdrop(_ soft: CGImage) -> some View {
        let picture = Image(decorative: soft, scale: 1).resizable().interpolation(.high)
        if let time {
            let side = hypot(size.width, size.height) * 1.3
            ZStack {
                picture.frame(width: side, height: side).rotationEffect(.degrees(time * 14))
                picture.frame(width: side, height: side).rotationEffect(.degrees(130 - time * 21)).mask(RadialGradient(colors: [.black, .clear], center: .center, startRadius: 0, endRadius: side * 0.42)).offset(x: cos(time * 0.55) * size.width * 0.3, y: sin(time * 0.55) * size.height * 0.25)
            }
        } else { picture.scaledToFill() }
    }
    private func light(_ line: Int) -> Double {
        guard let time, content.lineTimes.indices.contains(line) else { return 1 }
        let p = min(max((time - content.lineTimes[line]) / 0.4, 0), 1); return 0.28 + 0.72 * p * p * (3 - 2 * p)
    }

    @ViewBuilder private var main: some View {
        if let r = content.recap { recap(r) } else if style.showsText, !content.lines.isEmpty { words } else if style.showsText, !content.songs.isEmpty { list }
        else {
            switch style.look {
            case .glow: classic(art: { square($0).shadow(color: .black.opacity(0.35), radius: 24, y: 12) })
            case .mono: classic(art: { square($0, radius: 0).grayscale(1).contrast(1.08) })
            case .vinyl: classic(art: vinyl)
            case .type: big
            case .print: photo
            }
        }
    }

    // MARK: Layouts
    private func classic<A: View>(@ViewBuilder art: (CGFloat) -> A) -> some View {
        Group {
            if isWide {
                HStack(spacing: 32) { art(size.height - margin * 2 - 20); VStack(alignment: .leading, spacing: 0) { Spacer(); names(30); Spacer(); footer } }
            } else {
                let side = min(size.width - margin * 2, size.height - margin * 2 - (style.shape == .story ? 210 : 146))
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0); art(side).frame(maxWidth: .infinity); Spacer(minLength: 14)
                    names(style.shape == .story ? 30 : 21); Spacer(minLength: 10).frame(maxHeight: style.shape == .story ? 34 : 14); footer
                }
            }
        }
    }
    private func recap(_ r: RecapFacts) -> some View {
        let story = style.shape == .story, facts = [("Top artist", r.artist), ("Top song", r.song)] + (story ? [("Top album", r.album)] : [])
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) { Text(content.title).font(.system(size: 19, weight: .bold)); Spacer(); square(story ? 96 : 60, radius: 6).grayscale(style.look == .mono ? 1 : 0) }
            Spacer(minLength: 8)
            Text(r.minutes.formatted()).font(.system(size: story ? 92 : 68, weight: .heavy)).tracking(-3).lineLimit(1).minimumScaleFactor(0.4)
            Text("minutes of music, \(r.plays.formatted()) plays").font(.system(size: 15, weight: .medium)).opacity(0.75)
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: story ? 13 : 5) { ForEach(facts, id: \.0) { f in
                VStack(alignment: .leading, spacing: 0) { Text(f.0).font(.system(size: 11, weight: .medium)).opacity(0.6); Text(f.1).font(.system(size: story ? 22 : 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6) }
            } }
            footer.padding(.top, story ? 24 : 8)
        }
    }
    private var big: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                square(style.shape == .story ? 96 : 64, radius: 6)
                Spacer()
                Text(content.detail).font(.system(size: 11, weight: .medium)).multilineTextAlignment(.trailing).lineLimit(3)
            }
            Spacer(minLength: 8)
            let room = CGSize(width: size.width - margin * 2, height: style.shape == .story ? 330 : size.height * 0.42), s = Self.fit(content.title, in: room)
            Text(content.title).font(.system(size: s, weight: .heavy)).tracking(-s * 0.035).frame(maxWidth: .infinity, maxHeight: room.height, alignment: .bottomLeading).fixedSize(horizontal: false, vertical: true)
            Text(content.subtitle).font(.system(size: 19, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6).padding(.top, 6)
            note.padding(.top, 6)
            footer.padding(.top, style.shape == .story ? 26 : 12)
        }
    }
    private var photo: some View {
        let side = min(size.width - margin * 2 - 32, size.height - margin * 2 - (isWide ? 74 : 150))
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 0) {
                square(side, radius: 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(content.title).font(.system(size: 17, weight: .semibold, design: .serif)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(style.note.isEmpty ? content.subtitle : style.note).font(.system(size: 12, design: .serif)).italic(!style.note.isEmpty).opacity(0.65).lineLimit(1)
                }.foregroundStyle(Color(white: 0.1)).padding(.top, 11).frame(width: side, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 16).background(Color(white: 0.98)).compositingGroup().shadow(color: .black.opacity(0.4), radius: 22, y: 14).rotationEffect(.degrees(-2.5))
            Spacer(minLength: 0)
            if !isWide { footer }
        }.frame(maxWidth: .infinity).overlay(alignment: .bottomTrailing) { if isWide, style.showsCode { code } }
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: style.shape == .story ? 14 : 8) {
                ForEach(Array(content.lines.enumerated()), id: \.offset) { n, line in Text(line).font(.system(size: style.shape == .story ? 34 : 25, weight: .bold)).tracking(-0.6).lineLimit(3).minimumScaleFactor(0.5).opacity(light(n)) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            heading; footer.padding(.top, 14)
        }
    }
    private var list: some View {
        let room = switch style.shape { case .story: 12; case .post: 6; case .square: 4; case .wide: 5 }
        let shown = content.songs.prefix(room), story = style.shape == .story
        return VStack(alignment: .leading, spacing: 0) {
            heading
            Spacer(minLength: 8)
            VStack(alignment: .leading, spacing: story ? (shown.count > 10 ? 11 : 16) : 8) {
                ForEach(Array(shown.enumerated()), id: \.offset) { n, s in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(n + 1)").font(.system(size: 11, weight: .medium)).monospacedDigit().opacity(0.55).frame(width: 16, alignment: .trailing)
                        Text(s.title).font(.system(size: story && shown.count <= 10 ? 16 : 14, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(s.artist).font(.system(size: 11)).opacity(0.65).lineLimit(1).frame(maxWidth: 110, alignment: .trailing)
                    }
                }
                if content.songCount > shown.count { Text("and \(content.songCount - shown.count) more").font(.system(size: 11)).opacity(0.55).padding(.leading, 26) }
            }
            Spacer(minLength: 8)
            footer
        }
    }

    // MARK: Parts
    private var heading: some View {
        HStack(spacing: 12) {
            square(52, radius: 6).grayscale(style.look == .mono ? 1 : 0)
            VStack(alignment: .leading, spacing: 2) { Text(content.title).font(.system(size: 17, weight: .bold)).lineLimit(1); Text(content.subtitle).font(.system(size: 13)).opacity(0.7).lineLimit(1); note }
        }
    }
    private func names(_ s: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(content.title).font(.system(size: s, weight: .bold)).tracking(-s * 0.02).lineLimit(2).minimumScaleFactor(0.6)
            Text(content.subtitle).font(.system(size: s * 0.56)).opacity(0.75).lineLimit(1)
            note.padding(.top, 2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var note: some View { if !style.note.isEmpty { Text(style.note).font(.system(size: 13)).italic().opacity(0.85).lineLimit(2) } }
    private var footer: some View {
        HStack(alignment: .bottom, spacing: 16) {
            WaveMark(phase: (time ?? 0) * 3.6).stroke(style: .init(lineWidth: 2.5, lineCap: .round)).frame(height: 12).frame(maxWidth: .infinity).padding(.bottom, style.showsCode ? 17 : 0)
            if style.showsCode { code }
        }
    }
    @ViewBuilder private var code: some View {
        if let link = content.link, let c = Self.code(link) { Image(decorative: c, scale: 1).resizable().interpolation(.none).frame(width: 46, height: 46).padding(4).background(.white, in: .rect(cornerRadius: 6)) }
    }
    @ViewBuilder private func square(_ side: CGFloat, radius: CGFloat = 12) -> some View {
        Group { if let c = content.cover { Image(decorative: c, scale: 1).resizable().interpolation(.high).scaledToFill() } else { Rectangle().fill(ink.opacity(0.12)).overlay(Image(systemName: "music.note").font(.system(size: side * 0.3))) } }
            .frame(width: side, height: side).clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color(white: 0.5).opacity(0.25), lineWidth: 0.7))
    }
    private func vinyl(_ side: CGFloat) -> some View {
        let disc = side * 0.84
        return ZStack(alignment: .leading) {
            ZStack {
                Circle().fill(Color(white: 0.07))
                ForEach(0..<14) { n in Circle().strokeBorder(Color.white.opacity(n % 3 == 0 ? 0.13 : 0.06), lineWidth: 0.7).padding(6 + CGFloat(n) * disc * 0.021) }
                Circle().fill(AngularGradient(colors: [.white.opacity(0.18), .clear, .clear, .white.opacity(0.14), .clear, .clear, .white.opacity(0.18)], center: .center, angle: .degrees((time ?? 0) * 40)))
                square(disc * 0.34, radius: disc).rotationEffect(.degrees((time ?? 0) * 200)).overlay(Circle().fill(paper).frame(width: 9, height: 9)) // 33 turns a minute.
            }.frame(width: disc, height: disc).overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)).offset(x: side - disc).shadow(color: .black.opacity(0.4), radius: 12, y: 6)
            square(side * 0.74, radius: 4).shadow(color: .black.opacity(0.45), radius: 14, x: 6, y: 6)
        }.frame(width: side, height: side, alignment: .leading)
    }
    /// The largest type that fits without breaking a word.
    static func fit(_ title: String, in room: CGSize) -> CGFloat {
        for s in stride(from: 104.0, to: 20, by: -4) {
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: s, weight: .heavy), .kern: -s * 0.035]
            let widest = title.split(separator: " ").map { (String($0) as NSString).size(withAttributes: a).width }.max() ?? 0
            let height = (title as NSString).boundingRect(with: .init(width: room.width - 4, height: .infinity), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: a).height
            if widest <= room.width - 4, height <= room.height { return s }
        }
        return 20
    }
    static func code(_ url: URL) -> CGImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(url.absoluteString.utf8); f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}

/// Wave's own line, the same one as the seek bar.
struct WaveMark: Shape {
    var phase = 0.0
    func path(in r: CGRect) -> Path {
        Path { p in for x in stride(from: 0.0, through: r.width, by: 1) { let pt = CGPoint(x: x, y: r.midY + sin(x * 0.17 - phase) * r.height * 0.36); if x == 0 { p.move(to: pt) } else { p.addLine(to: pt) } } }
    }
}
