import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WaveCore

extension UTType { static let waveTheme = UTType(exportedAs: "local.wave.theme", conformingTo: .json) }

// MARK: Themes, the background picture and everything that follows the settings
extension AppModel {
    nonisolated static let themeFolder = Files.folder.appending(path: "Themes"), pictureFile = Files.folder.appending(path: "background.jpg")
    var allThemes: [Theme] { Theme.builtIn + themes }
    func theme(dark: Bool) -> Theme {
        let id = !dark && !prefs.lightThemeID.isEmpty ? prefs.lightThemeID : prefs.themeID
        return allThemes.first { $0.id == id } ?? .black
    }
    /// Light or dark as chosen, unless the theme only comes in one of them.
    var appearance: NSAppearance? {
        guard prefs.lightThemeID.isEmpty else { return theme.appearance }
        let t = self.theme(dark: true); if t.hasBoth { return theme.appearance }
        return NSAppearance(named: t.dark != nil ? .darkAqua : .aqua)
    }
    static func savedThemes() -> [Theme] {
        let files = (try? FileManager.default.contentsOfDirectory(at: themeFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == Theme.fileExtension }.compactMap { try? JSONDecoder().decode(Theme.self, from: Data(contentsOf: $0)) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private static func file(_ t: Theme) -> URL? { UUID(uuidString: t.id).map { themeFolder.appending(path: "\($0.uuidString).\(Theme.fileExtension)") } }

    func save(_ t: Theme) {
        if let i = themes.firstIndex(where: { $0.id == t.id }) { themes[i] = t } else { themes.append(t) }
        applyLook()
        guard !isSample, let u = Self.file(t) else { return }
        saving[t.id]?.cancel() // Dragging through colors shouldn't write a file for each one.
        saving[t.id] = Task {
            try? await Task.sleep(for: .milliseconds(400)); guard !Task.isCancelled else { return }
            do { try FileManager.default.createDirectory(at: Self.themeFolder, withIntermediateDirectories: true); try t.file().write(to: u, options: .atomic) } catch { notice = Notice(text: "Couldn't save the theme.") }
        }
    }
    func delete(_ t: Theme) {
        saving[t.id]?.cancel(); themes.removeAll { $0.id == t.id }
        if prefs.themeID == t.id { prefs.themeID = "black" }; if prefs.lightThemeID == t.id { prefs.lightThemeID = "" }
        if !isSample, let u = Self.file(t) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
    }
    /// `everything` also takes the theme's settings, such as its corners and fonts.
    func use(_ t: Theme, everything: Bool = true) { var p = prefs; if everything, let s = t.settings { p.merge(s) }; p.themeID = t.id; prefs = p }
    /// A copy to change, starting from what's on screen.
    func copy(_ t: Theme) -> Theme {
        let names = Set(allThemes.map(\.name)); var name = "My \(t.name)", n = 2; while names.contains(name) { name = "My \(t.name) \(n)"; n += 1 }
        let new = Theme(name: name, dark: t.palette(dark: true), light: t.palette(dark: false), settings: t.settings); save(new); return new
    }
    @discardableResult func importTheme(_ d: Data) throws -> Theme { let t = try Theme.read(d); save(t); return t }
    func importTheme(at u: URL) throws -> Theme {
        guard ((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) <= 256 << 10 else { throw ThemeError.tooBig }
        return try importTheme(Data(contentsOf: u))
    }
    /// A theme file opened from Finder. It's added, and used only if you say so.
    func open(themeFile u: URL) {
        do { let t = try importTheme(at: u); notice = Notice(text: "“\(t.name)” was added to your themes.", action: "Use It") { [weak self] in self?.use(t) } } catch { notice = Notice(text: error.localizedDescription) }
    }

    func applyLook() {
        let strong = prefs.strongText, custom: Hex? = switch prefs.accentSource { case .theme: nil; case .custom: Hex(prefs.accentColor); case .cover: coverAccent }
        Look.current.use(prefs)
        Look.current.use(light: self.theme(dark: false).palette(dark: false).full(accent: custom, strong: strong), dark: self.theme(dark: true).palette(dark: true).full(accent: custom, strong: strong))
        if hasStarted, NSApp.appearance != appearance { NSApp.appearance = appearance }
    }
    /// Takes the accent from the song's cover, when that's switched on.
    func followCover() {
        coverTask?.cancel()
        guard prefs.accentSource == .cover, let art = player.current?.artwork else { return }
        coverTask = Task { let s = await SoftImage.load(art); if !Task.isCancelled, coverAccent != s?.accent { coverAccent = s?.accent; applyLook() } }
    }

    // MARK: Picture
    func choosePicture() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]; p.prompt = "Use Picture"
        p.begin { [weak self] r in if r == .OK, let u = p.url { self?.usePicture(u) } }
    }
    func usePicture(_ u: URL) {
        Task {
            guard let small = await Self.shrink(u, 2560) else { notice = Notice(text: "Wave can't read that picture."); return }
            if !isSample {
                let made = NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
                do { try Files.write(made ?? Data(), to: Self.pictureFile) } catch { notice = Notice(text: "Couldn't save the picture."); return }
            }
            sharp = small; prefs.picture = true; blurPicture()
        }
    }
    func removePicture() { prefs.picture = false; backdrop = nil; sharp = nil; if !isSample { try? FileManager.default.removeItem(at: Self.pictureFile) } }
    /// Blurred once and kept, so showing it costs no more than any other picture.
    func blurPicture() {
        blurring?.cancel()
        guard prefs.picture else { backdrop = nil; return }
        blurring = Task {
            try? await Task.sleep(for: .milliseconds(60)); guard !Task.isCancelled else { return }
            if sharp == nil { sharp = await Self.shrink(Self.pictureFile, 2560) }
            guard let sharp, let made = await Self.blur(sharp, prefs.pictureBlur), !Task.isCancelled else { return }
            backdrop = made
        }
    }
    @concurrent private static func shrink(_ u: URL, _ side: Int) async -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }
    @concurrent private static func blur(_ i: CGImage, _ amount: Double) async -> CGImage? {
        guard amount > 0.01 else { return i }
        // The blurrier it is, the fewer pixels it needs.
        let k = min(1, 0.6 - amount * 0.4), small = CIImage(cgImage: i).transformed(by: .init(scaleX: k, y: k)), box = small.extent.integral
        return CIContext().createCGImage(small.clampedToExtent().applyingGaussianBlur(sigma: amount * 60 * k).cropped(to: box), from: box)
    }
}
