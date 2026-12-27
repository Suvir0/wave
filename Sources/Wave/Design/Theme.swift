import SwiftUI
import WaveCore

enum ThemeChoice: String, CaseIterable, Identifiable {
    case system = "Automatic", light = "Light", dark = "Dark"
    var id: String { rawValue }
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

extension TimeInterval {
    var clock: String {
        let s = max(0, Int(self))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct IconButton: View {
    var symbol: String
    var label: String
    var size: CGFloat = 15
    var isOn = false
    var action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.ui(size: size, weight: .medium))
                .foregroundStyle(isOn ? Color.accent : hovering ? Color.ink : Color.inkSoft)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: max(30, size * 1.9), height: max(30, size * 1.9))
                .overlay(alignment: .bottom) { if isOn { Circle().fill(Color.accent).frame(width: 3, height: 3) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help(label).accessibilityLabel(label).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A small solid button that stays readable when the window is in the background.
struct SolidButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.ui(size: 13, weight: .semibold)).foregroundStyle(Color.onAccent)
            .padding(.horizontal, 14).frame(height: 28).background(Color.accent, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1).contentShape(.capsule)
    }
}

struct PlayButton: View {
    var isPlaying: Bool
    var size: CGFloat = 36
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.ui(size: size * 0.42, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(Color.onAccent).frame(width: size, height: size)
                .background(Color.accent, in: .circle)
        }
        .buttonStyle(.plain).help(isPlaying ? "Pause" : "Play").accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

struct QualityBadge: View {
    var format: StreamFormat
    var body: some View {
        if !format.detail.isEmpty {
            HStack(spacing: 4) { if format.isFile || format.isOnServer { Image(systemName: format.isFile ? "internaldrive" : "server.rack").font(.ui(size: 9, weight: .medium)) }; Text(format.detail) }.font(.ui(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(Color.inkSoft).lineLimit(1).fixedSize()
                .padding(.horizontal, 7).padding(.vertical, 3)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.hairline))
                .help(format.isFile ? "Playing your file, \(format.codec ?? "")" : format.isOnServer ? "Playing from your server, \(format.codec ?? "")" : "\(format.name) quality\(format.codec.map { ", \($0.uppercased())" } ?? "")")
        }
    }
}
