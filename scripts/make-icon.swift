// Draws Resources/AppIcon.icns. Usage: swift scripts/make-icon.swift <folder for the .iconset>
import AppKit
import SwiftUI

/// The seek bar: a wave for the part that's played, a round handle, and a quiet line for the rest.
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!.cgContext, k = Double(px) / 1024, small = px <= 32
    g.scaleBy(x: k, y: k)
    let space = CGColorSpaceCreateDeviceRGB()
    func gray(_ v: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [v, v, v, a])! }
    func fade(_ a: CGColor, _ b: CGColor) -> CGGradient { CGGradient(colorsSpace: space, colors: [a, b] as CFArray, locations: [0, 1])! }
    let box = CGRect(x: 100, y: 100, width: 824, height: 824), shape = RoundedRectangle(cornerRadius: 186, style: .continuous).path(in: box).cgPath

    g.saveGState(); g.setShadow(offset: .init(width: 0, height: -10 * k), blur: 22 * k, color: gray(0, 0.35)); g.addPath(shape); g.setFillColor(gray(0.05)); g.fillPath(); g.restoreGState()
    g.saveGState(); g.addPath(shape); g.clip()
    g.drawLinearGradient(fade(gray(0.17), gray(0.015)), start: .init(x: 512, y: 924), end: .init(x: 512, y: 100), options: [])
    g.drawRadialGradient(fade(gray(1, 0.10), gray(1, 0)), startCenter: .init(x: 512, y: 512), startRadius: 0, endCenter: .init(x: 512, y: 512), endRadius: 400, options: [])
    // A thin bright edge at the top, like glass.
    g.addPath(shape); g.setLineWidth(8); g.replacePathWithStrokedPath(); g.clip()
    g.drawLinearGradient(fade(gray(1, 0.38), gray(1, 0.04)), start: .init(x: 512, y: 924), end: .init(x: 512, y: 380), options: [.drawsAfterEndLocation])
    g.restoreGState()

    // Played part, handle, and the quiet line still to come. Tiny sizes are bolder.
    let from = small ? 212.0 : 214, to = small ? 640.0 : 646, high = small ? 118.0 : 116, line = small ? 84.0 : 58, r = small ? 92.0 : 74
    func at(_ x: Double) -> CGPoint { CGPoint(x: x, y: 512 + sin((x - from) / (to - from) * 2 * .pi) * high) }
    let wave = CGMutablePath(); wave.move(to: at(from)); for x in stride(from: from + 2, through: to, by: 2) { wave.addLine(to: at(x)) }
    g.setLineCap(.round); g.setLineJoin(.round); g.setLineWidth(small ? 60 : 34); g.setStrokeColor(gray(1, 0.28)); g.move(to: .init(x: to, y: 512)); g.addLine(to: .init(x: small ? 816 : 810, y: 512)); g.setBlendMode(.normal); g.strokePath()
    g.saveGState(); g.setShadow(offset: .init(width: 0, height: -8 * k), blur: 28 * k, color: gray(0, 0.55)); g.beginTransparencyLayer(auxiliaryInfo: nil)
    g.setLineWidth(line); g.setStrokeColor(gray(1)); g.addPath(wave); g.strokePath()
    g.setFillColor(gray(1)); g.fillEllipse(in: .init(x: to - r, y: 512 - r, width: r * 2, height: r * 2)); g.endTransparencyLayer(); g.restoreGState()
    return rep.representation(using: .png, properties: [:])!
}
let folder = URL(filePath: CommandLine.arguments[1]); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] { for k in [1, 2] { try draw(s * k).write(to: folder.appending(path: "icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png")) } }
