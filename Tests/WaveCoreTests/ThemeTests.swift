import Foundation
import Testing
@testable import WaveCore

@Suite struct ThemeTests {
    @Test func colorsReadAndWrite() {
        #expect(Hex("#1a2B3c")?.text == "#1A2B3C"); #expect(Hex("fff") == Hex(white: 1)); #expect(Hex("#00000080")?.text == "#00000080")
        for bad in ["", "#12", "#12345G", "red", "#1234567890"] { #expect(Hex(bad) == nil) }
        #expect(abs(Hex(white: 0).contrast(Hex(white: 1)) - 21) < 0.01)
    }
    @Test func builtInThemesAreReadable() {
        #expect(Set(Theme.builtIn.map(\.id)).count == Theme.builtIn.count)
        for t in Theme.builtIn { for d in [true, false] {
            let p = t.palette(dark: d), c = p.full()
            #expect(p.isReadable, "\(t.name)"); #expect(c.secondaryText.contrast(c.background) >= 4.5, "\(t.name) \(d) secondary"); #expect(c.accent.contrast(c.background) >= 3, "\(t.name) accent"); #expect(c.onAccent.contrast(c.accent) >= 3, "\(t.name) on accent")
        } }
    }
    @Test func aSmallThemeIsEnough() throws {
        let t = try Theme.read(Data(##"{"name":"Mine","dark":{"background":"#101010","text":"#fff"},"settings":{"cornerScale":0,"discordOn":true,"lyricAlign":"Center"}}"##.utf8))
        #expect(t.palette(dark: false) == t.dark); #expect(!t.hasBoth)
        #expect(t.settings == ["cornerScale": .number(0), "lyricAlign": .text("Center")]) // Can't touch Discord.
        var p = Preferences(); p.merge(t.settings!); #expect(p.cornerScale == 0); #expect(p.lyricAlign == .center); #expect(!p.discordOn)
    }
    @Test func badThemesExplainThemselves() {
        func why(_ s: String) -> ThemeError? { do { _ = try Theme.read(Data(s.utf8)); return nil } catch { return error as? ThemeError } }
        #expect(why("hello") == .notATheme); #expect(why("[]") == .notATheme); #expect(why(#"{"name":"x"}"#) == .noColors); #expect(why(##"{"dark":{"background":"#000","text":"#fff"}}"##) == .noName)
        #expect(why(##"{"name":"x","dark":{"background":"blue","text":"#fff"}}"##) == .badColor("blue"))
        #expect(why(##"{"name":"  ","dark":{"background":"#000","text":"#fff"}}"##) == .noName)
        #expect(why(String(repeating: " ", count: 300_000)) == .tooBig)
    }
    @Test func sharedThemesComeBackTheSame() throws {
        var p = Preferences(); p.cornerScale = 2; p.seekBar = .line; p.rowStripes = true; p.discordOn = true
        #expect(p.look == ["cornerScale": .number(2), "seekBar": .text("Straight line"), "rowStripes": .bool(true)])
        var t = Theme.builtIn[3]; t.settings = p.look
        let back = try Theme.read(t.file()); #expect(back.id != t.id); #expect(back.dark == t.dark); #expect(back.light == t.light); #expect(back.settings == t.settings)
    }
    @Test func oldSettingsCarryOver() {
        let p = Preferences(saved: Data(#"{"shade":"Gray","glow":"Vivid","corners":"Round","cards":"Large","rows":"Small","lyricBlur":false,"lyricCentered":true,"showsMixes":false,"lyricScale":1.2}"#.utf8))
        #expect(p.themeID == "graphite"); #expect(p.glowAmount == 1); #expect(p.cornerScale == 1.9); #expect(p.cardWidth == 220); #expect(p.rowHeight == 42); #expect(p.lyricBlur == 0); #expect(p.lyricAlign == .center); #expect(p.homeHidden == ["Made for you"]); #expect(p.lyricScale == 1.2)
    }
    @Test func wildValuesAreTamed() {
        let p = Preferences(saved: Data(#"{"rowHeight":9999,"textScale":-4,"buttonOrder":["Queue","Queue","Nonsense"],"font":"Comic","lyricBlur":1}"#.utf8))
        #expect(p.rowHeight == 84); #expect(p.textScale == 0.85); #expect(p.buttonOrder.first == "Queue"); #expect(p.buttonOrder.count == Preferences.PlayerButton.allCases.count); #expect(p.font == .standard); #expect(p.lyricBlur == 1)
    }
    @Test func homeCannotBeHidden() {
        var p = Preferences(); p.merge(["sidebarHidden": .list(["Home", "Stats"])]); #expect(p.sidebarHidden == ["Stats"])
    }
    @Test func settingsFilesLeavePersonalThingsAlone() throws {
        var p = Preferences(); p.discordID = "12345678901234567"; p.rowHeight = 60; p.lastFM = true
        let f = try p.settingsFile(); #expect(!String(decoding: f, as: UTF8.self).contains("12345678901234567"))
        var q = Preferences(); q.discordID = "keep"; let took = q.read(settingsFile: f); #expect(took); #expect(q.rowHeight == 60); #expect(q.discordID == "keep"); #expect(!q.lastFM)
        let odd = q.read(settingsFile: Data("{}".utf8)); #expect(!odd)
        q.reset(); #expect(q.rowHeight == 52); #expect(q.discordID == "keep")
    }
    @Test func everyThemeSettingExists() throws {
        let all = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Preferences())) as! [String: Any]
        for k in Preferences.lookKeys.union(Preferences.personalKeys) { #expect(all[k] != nil, "\(k)") }
    }
}
