// Draws the app icon: a glossy drop of blood falling from a notch, on Apple's icon grid. `swift tools/icon.swift out.png`
import AppKit
import SwiftUI

let size = 1024.0
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// From the top, as SwiftUI's paths are.
c.translateBy(x: 0, y: size)
c.scaleBy(x: 1, y: -1)

func color(_ hex: UInt32, _ a: Double = 1) -> CGColor {
    CGColor(colorSpace: space, components: [Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255, a])!
}
func gradient(_ stops: [(CGColor, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map(\.0) as CFArray, locations: stops.map(\.1))!
}
func inside(_ path: CGPath, _ draw: () -> Void) {
    c.saveGState()
    c.addPath(path)
    c.clip()
    draw()
    c.restoreGState()
}
func fall(_ g: CGGradient, _ y0: CGFloat, _ y1: CGFloat) {
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func glow(_ color0: CGColor, _ color1: CGColor, _ at: CGPoint, _ r: CGFloat) {
    c.drawRadialGradient(gradient([(color0, 0), (color1, 1)]), startCenter: at, startRadius: 0, endCenter: at, endRadius: r, options: [])
}

let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let body = RoundedRectangle(cornerRadius: 186, style: .continuous).path(in: tile).cgPath

c.saveGState()
c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0.35))
c.addPath(body)
c.setFillColor(color(0x1A0508))
c.fillPath()
c.restoreGState()

/// The drop: a point at the top that swells into a round belly.
let mid = 512.0, tip = 326.0, foot = 842.0, half = 178.0
let drop = CGMutablePath()
let belly = foot - half
drop.move(to: CGPoint(x: mid, y: tip))
drop.addCurve(to: CGPoint(x: mid + half, y: belly), control1: CGPoint(x: mid + 26, y: tip + 122), control2: CGPoint(x: mid + half, y: belly - 132))
drop.addArc(center: CGPoint(x: mid, y: belly), radius: half, startAngle: 0, endAngle: .pi, clockwise: false)
drop.addCurve(to: CGPoint(x: mid, y: tip), control1: CGPoint(x: mid - half, y: belly - 132), control2: CGPoint(x: mid - 26, y: tip + 122))
drop.closeSubpath()

inside(body) {
    fall(gradient([(color(0x4A0A14), 0), (color(0x24060B), 0.5), (color(0x0E0204), 1)]), tile.minY, tile.maxY)
    glow(color(0xFF1F3D, 0.55), color(0xFF1F3D, 0), CGPoint(x: mid, y: belly), 400)

    // The notch, with the small outward curves of the real one.
    let w = 214.0, depth = 268.0, r = 74.0, flare = 40.0, top = tile.minY
    let notch = CGMutablePath()
    notch.move(to: CGPoint(x: mid - w - flare, y: top))
    notch.addArc(tangent1End: CGPoint(x: mid - w, y: top), tangent2End: CGPoint(x: mid - w, y: top + flare), radius: flare)
    notch.addArc(tangent1End: CGPoint(x: mid - w, y: depth), tangent2End: CGPoint(x: mid, y: depth), radius: r)
    notch.addArc(tangent1End: CGPoint(x: mid + w, y: depth), tangent2End: CGPoint(x: mid + w, y: top), radius: r)
    notch.addArc(tangent1End: CGPoint(x: mid + w, y: top), tangent2End: CGPoint(x: mid + w + flare, y: top), radius: flare)
    notch.closeSubpath()
    c.addPath(notch)
    c.setFillColor(color(0))
    c.fillPath()

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -18), blur: 46, color: color(0, 0.55))
    c.addPath(drop)
    c.setFillColor(color(0xD0112B))
    c.fillPath()
    c.restoreGState()
}

inside(drop) {
    fall(gradient([(color(0xFF5A66), 0), (color(0xF0203C), 0.42), (color(0xA30720), 1)]), tip, foot)
    // Light gathers low inside a drop, opposite the highlight.
    glow(color(0xFF7A70, 0.75), color(0xFF4A50, 0), CGPoint(x: mid + 46, y: foot - 62), 150)
    c.addPath(drop)
    c.setStrokeColor(color(0xFFC2C2, 0.55))
    c.setLineWidth(7)
    c.strokePath()
}

// The highlight, a soft crescent on the upper left.
let shine = CGMutablePath()
shine.addArc(center: CGPoint(x: mid, y: belly), radius: half - 36, startAngle: .pi * 1.02, endAngle: .pi * 1.32, clockwise: false)
c.addPath(shine)
c.setLineWidth(27)
c.setLineCap(.round)
c.setStrokeColor(color(0xFFFFFF, 0.82))
c.strokePath()

// Light on the tile's own edge, from above.
inside(body) {
    c.addPath(body)
    c.setLineWidth(7)
    c.replacePathWithStrokedPath()
    c.clip()
    fall(gradient([(color(0xFFFFFF, 0.42), 0), (color(0xFFFFFF, 0.06), 0.45), (color(0xFFFFFF, 0.16), 1)]), tile.minY, tile.maxY)
}

let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
