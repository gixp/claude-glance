// Draws the app icon: a column of status rings with a glass card, on a dark squircle.
// swift tools/make-icon.swift <out.png> [size]
import AppKit

let out = CommandLine.arguments[1]
let S = CGFloat(Double(CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "1024")!)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let u = S / 1024

// macOS icon grid: 824 pt body centred in 1024
let body = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
let shape = CGPath(roundedRect: body, cornerWidth: 185 * u, cornerHeight: 185 * u, transform: nil)

// drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12 * u), blur: 28 * u, color: NSColor.black.withAlphaComponent(0.45).cgColor)
ctx.addPath(shape); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()

// background gradient
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [NSColor(red: 0.13, green: 0.14, blue: 0.22, alpha: 1).cgColor,
                             NSColor(red: 0.04, green: 0.04, blue: 0.07, alpha: 1).cgColor] as CFArray,
                    locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
// soft glow behind the rings
let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 0.35).cgColor,
                               NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 0).cgColor] as CFArray,
                      locations: [0, 1])!
let c = CGPoint(x: body.midX, y: body.midY)
ctx.drawRadialGradient(glow, startCenter: c, startRadius: 0, endCenter: c, endRadius: 420 * u, options: [])
// glass sheen on the top half
let sheen = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                       colors: [NSColor.white.withAlphaComponent(0.10).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                       locations: [0, 1])!
ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY), options: [])
ctx.restoreGState()

// rim light
ctx.addPath(shape)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
ctx.setLineWidth(3 * u)
ctx.strokePath()

// A column of three status rings and a glass card opening from the middle one,
// the way the app itself looks on screen.
let coral = NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1)
let green = NSColor(red: 0.30, green: 0.82, blue: 0.45, alpha: 1)
let orange = NSColor(red: 1.00, green: 0.62, blue: 0.18, alpha: 1)
let ringX = 690 * u
let r: CGFloat = 92 * u
let lw: CGFloat = 30 * u
let ys: [CGFloat] = [750 * u, 512 * u, 274 * u]
let rings: [(CGFloat, NSColor)] = [(1.0, green), (0.62, coral), (0.3, orange)]

// card
let card = CGRect(x: 168 * u, y: 512 * u - 112 * u, width: 400 * u, height: 224 * u)
let cardPath = CGPath(roundedRect: card, cornerWidth: 56 * u, cornerHeight: 56 * u, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8 * u), blur: 30 * u, color: NSColor.black.withAlphaComponent(0.5).cgColor)
ctx.addPath(cardPath); ctx.setFillColor(NSColor.white.withAlphaComponent(0.13).cgColor); ctx.fillPath()
ctx.restoreGState()
ctx.addPath(cardPath); ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.25).cgColor); ctx.setLineWidth(3 * u); ctx.strokePath()
// text lines on the card
func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ col: NSColor) {
    ctx.addPath(CGPath(roundedRect: CGRect(x: x * u, y: y * u, width: w * u, height: h * u),
                       cornerWidth: h * u / 2, cornerHeight: h * u / 2, transform: nil))
    ctx.setFillColor(col.cgColor); ctx.fillPath()
}
bar(214, 548, 280, 30, NSColor.white.withAlphaComponent(0.92))
bar(214, 490, 200, 24, orange.withAlphaComponent(0.95))
bar(214, 438, 150, 24, NSColor.white.withAlphaComponent(0.40))

ctx.setLineCap(.round)
for (i, (f, col)) in rings.enumerated() {
    let c = CGPoint(x: ringX, y: ys[i])
    ctx.setLineWidth(lw)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.13).cgColor)
    ctx.addArc(center: c, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
    ctx.strokePath()
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 22 * u, color: col.withAlphaComponent(0.65).cgColor)
    ctx.setStrokeColor(col.cgColor)
    if i == 2 {
        // the spinning one: a short arc
        ctx.addArc(center: c, radius: r, startAngle: .pi * 0.15, endAngle: .pi * 0.15 - 2 * .pi * 0.3, clockwise: true)
    } else {
        ctx.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * f, clockwise: true)
    }
    ctx.strokePath()
    ctx.restoreGState()
}
// check mark in the green ring
ctx.setStrokeColor(green.cgColor)
ctx.setLineWidth(22 * u)
ctx.setLineJoin(.round)
ctx.move(to: CGPoint(x: ringX - 40 * u, y: ys[0] + 2 * u))
ctx.addLine(to: CGPoint(x: ringX - 10 * u, y: ys[0] - 30 * u))
ctx.addLine(to: CGPoint(x: ringX + 44 * u, y: ys[0] + 32 * u))
ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
