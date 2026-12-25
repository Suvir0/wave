import SwiftUI
import WaveCore

struct StatsPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage("statsPeriod") private var period = Period.month
    @State private var stats: ListeningStats?
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            HStack(spacing: 10) {
                PageTitle("Stats"); Spacer()
                Picker("Period", selection: $period) { ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Button { if let stats { model.share = .recap(stats, AppModel.recapTitle(period)) } } label: { Label("Make Posters", systemImage: "square.and.arrow.up") }.buttonStyle(GlassButtonStyle(height: 30)).disabled(stats?.songs.isEmpty != false)
            }
            if let s = stats {
                if s.plays == 0 {
                    ContentUnavailableView(model.prefs.keepsStats ? "Nothing here yet" : "Stats are off", systemImage: "chart.bar", description: Text(model.prefs.keepsStats ? "Wave counts what you play from now on, and keeps it only on this Mac." : "Turn on listening stats in Settings, under Library.")).frame(maxWidth: .infinity, minHeight: 360)
                } else {
                    HStack(alignment: .top, spacing: 44) { figure(Self.long(s.seconds), "listened"); figure(s.plays.formatted(), "plays"); figure(s.songCount.formatted(), "songs"); figure(s.artistCount.formatted(), "artists") }
                    HStack(alignment: .top, spacing: 36) {
                        BarChart(title: s.barsAreMonths ? "Listening by month" : "Listening by day", bars: s.bars.enumerated().map { n, b in .init(id: n, seconds: b.seconds, label: axis(b.start, n, s), name: b.start.formatted(s.barsAreMonths ? .dateTime.month(.wide).year() : .dateTime.weekday(.wide).month().day())) })
                        BarChart(title: "Listening by time of day", bars: s.hours.enumerated().map { h, v in .init(id: h, seconds: v, label: h % 6 == 0 ? Self.hour(h) : nil, name: "\(Self.hour(h)) to \(Self.hour((h + 1) % 24))") })
                    }
                    LazyVGrid(columns: [.init(.adaptive(minimum: 280), spacing: 32, alignment: .top)], alignment: .leading, spacing: 30) {
                        ranking("Top songs", s.songs.prefix(10).map { t in .init(id: t.item.id, art: t.item.artwork, title: t.item.title, detail: t.item.artist, plays: t.plays, track: t.item) { model.play(s.songs.prefix(10).map(\.item), from: s.songs.firstIndex { $0.item.id == t.item.id } ?? 0) } })
                        ranking("Top artists", s.artists.prefix(10).map { t in .init(id: t.item.id, art: model.library.artists.first { $0.id == t.item.id }?.artwork ?? t.item.artwork, isRound: true, title: t.item.name, detail: Self.long(t.seconds), plays: t.plays) { model.open(.artist(t.item)) } })
                        ranking("Top albums", s.albums.prefix(10).map { t in .init(id: t.item.id, art: t.item.artwork, title: t.item.title, detail: t.item.subtitle, plays: t.plays) { model.open(.collection(t.item)) } })
                    }
                }
            } else { Loading() }
        }
        .task(id: "\(period) \(model.plays.count)") { let plays = model.plays, period = period; let new = await Task.detached { ListeningStats(plays, period) }.value; if !Task.isCancelled { stats = new } }
    }
    private func axis(_ d: Date, _ n: Int, _ s: ListeningStats) -> String? {
        if s.barsAreMonths { return s.bars.count <= 12 ? d.formatted(.dateTime.month(.narrow)) : n % max(1, s.bars.count / 8) == 0 ? d.formatted(.dateTime.month(.abbreviated).year(.twoDigits)) : nil }
        return s.bars.count <= 7 ? d.formatted(.dateTime.weekday(.abbreviated)) : n % 5 == 0 ? d.formatted(.dateTime.day()) : nil
    }
    static func hour(_ h: Int) -> String { Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: .now)!.formatted(.dateTime.hour()) }
    static func long(_ s: Double) -> String { let m = Int(s / 60); return m >= 60 ? m >= 6000 ? "\((m / 60).formatted()) hr" : "\(m / 60) hr \(m % 60) min" : "\(m) min" }
    private func figure(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(value).font(.ui(size: 28, weight: .bold)).tracking(-0.6); Text(name).font(.ui(size: 12)).foregroundStyle(Color.inkSoft) }.lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }
    struct Row: Identifiable { var id: String, art: Artwork, isRound = false, title: String, detail: String, plays: Int, track: Track? = nil, run: () -> Void }
    private func ranking(_ title: String, _ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 8) { SectionTitle(title).padding(.bottom, 4); ForEach(Array(rows.enumerated()), id: \.element.id) { RankRow(place: $0.offset + 1, row: $0.element) } }
    }
    private struct RankRow: View {
        var place: Int, row: Row
        @State private var hovering = false
        var body: some View {
            Button(action: row.run) {
                HStack(spacing: 11) {
                    Text("\(place)").font(.ui(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Color.inkSoft).frame(width: 18, alignment: .trailing)
                    ArtworkView(artwork: row.art, radius: row.isRound ? 100 : 5, size: .small).frame(width: 38)
                    VStack(alignment: .leading, spacing: 1) { Text(row.title).font(.ui(size: 13, weight: .semibold)); Text(row.detail).font(.ui(size: 12)).foregroundStyle(Color.inkSoft) }.lineLimit(1)
                    Spacer(minLength: 6)
                    Text(row.plays == 1 ? "1 play" : "\(row.plays) plays").font(.ui(size: 11)).monospacedDigit().foregroundStyle(Color.inkSoft)
                }.padding(.vertical, 4).padding(.trailing, 8).background(hovering ? Color.hover : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
            }.buttonStyle(.plain).onHover { hovering = $0 }.contextMenu { if let t = row.track { TrackMenu(track: t, playlist: nil) } }
        }
    }
}

/// One set of bars. Hovering names the bar and its value in the title row.
struct BarChart: View {
    struct Bar: Identifiable { var id: Int, seconds: Double, label: String?, name: String }
    var title: String, bars: [Bar]
    @State private var hovered: Int?
    var body: some View {
        // A round number of hours, or of minutes when there's little to show.
        let most = max(bars.map(\.seconds).max() ?? 0, 60), step = [600.0, 1800, 3600, 7200, 18000, 36000, 72000, 180_000, 360_000, 720_000].first { most / $0 <= 3 } ?? (most / 3).rounded(.up), top = max(step, (most / step).rounded(.up) * step)
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text(title).font(.ui(size: 13, weight: .semibold)); Spacer(); if let h = hovered, bars.indices.contains(h) { Text("\(bars[h].name): \(StatsPage.long(bars[h].seconds))").font(.ui(size: 12)).foregroundStyle(Color.inkSoft).lineLimit(1) } }
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 4) {
                    GeometryReader { geo in
                        ZStack(alignment: .bottomLeading) {
                            ForEach(Array(stride(from: 0.0, through: top, by: step)), id: \.self) { v in Rectangle().fill(Color.hairline).frame(height: 1).offset(y: -v / top * (geo.size.height - 1)) }
                            HStack(alignment: .bottom, spacing: 0) { ForEach(bars) { b in
                                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous).fill(hovered == b.id ? Color.ink : Color.ink.opacity(hovered == nil ? 0.78 : 0.4))
                                    .frame(maxWidth: 24).frame(height: b.seconds > 0 ? max(2, b.seconds / top * geo.size.height) : 0)
                                    .padding(.horizontal, 1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).contentShape(.rect)
                                    .onHover { if $0 { hovered = b.id } else if hovered == b.id { hovered = nil } }
                                    .accessibilityElement().accessibilityLabel(b.name).accessibilityValue(StatsPage.long(b.seconds))
                            } }
                        }
                    }.frame(height: 150)
                    HStack(spacing: 0) { ForEach(bars) { b in Color.clear.frame(maxWidth: .infinity).frame(height: 14).overlay { if let l = b.label { Text(l).font(.ui(size: 10)).foregroundStyle(Color.inkSoft).fixedSize() } } } }.accessibilityHidden(true)
                }
                // The scale, on the lines it belongs to.
                ZStack(alignment: .bottomLeading) { ForEach(Array(stride(from: step, through: top, by: step)), id: \.self) { v in Text(v >= 3600 ? "\((v / 3600).formatted(.number.precision(.fractionLength(0...1)))) hr" : "\(Int(v / 60)) min").font(.ui(size: 10)).foregroundStyle(Color.inkSoft).offset(y: -v / top * 149 + 6) } }
                    .frame(width: 40, height: 150, alignment: .bottomLeading).accessibilityHidden(true)
            }
        }.frame(maxWidth: .infinity)
    }
}
