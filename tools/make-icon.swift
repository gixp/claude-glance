// Draws the Claude Glance app icon: a glass lens holding a chat bubble,
// ringed by a coral progress arc, on a deep warm squircle.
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
let cs = CGColorSpaceCreateDeviceRGB()
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func grad(_ cols: [CGColor], _ locs: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: cs, colors: cols as CFArray, locations: locs)! }

let body = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
let shape = CGPath(roundedRect: body, cornerWidth: 186 * u, cornerHeight: 186 * u, transform: nil)
let c = CGPoint(x: body.midX, y: body.midY + 4 * u)

// shadow under the tile
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14 * u), blur: 34 * u, color: rgb(0, 0, 0, 0.5))
ctx.addPath(shape); ctx.setFillColor(rgb(0, 0, 0)); ctx.fillPath()
ctx.restoreGState()

// tile: deep plum to near black, warm light from below
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
ctx.drawLinearGradient(grad([rgb(0.20, 0.10, 0.16), rgb(0.07, 0.04, 0.07)], [0, 1]),
                       start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
ctx.drawRadialGradient(grad([rgb(0.95, 0.45, 0.30, 0.55), rgb(0.95, 0.45, 0.30, 0)], [0, 1]),
                       startCenter: CGPoint(x: body.midX, y: body.minY + 120 * u), startRadius: 0,
                       endCenter: CGPoint(x: body.midX, y: body.minY + 120 * u), endRadius: 560 * u, options: [])
ctx.drawRadialGradient(grad([rgb(1, 1, 1, 0.10), rgb(1, 1, 1, 0)], [0, 1]),
                       startCenter: CGPoint(x: body.minX + 200 * u, y: body.maxY - 120 * u), startRadius: 0,
                       endCenter: CGPoint(x: body.minX + 200 * u, y: body.maxY - 120 * u), endRadius: 520 * u, options: [])
ctx.restoreGState()
// rim
ctx.addPath(shape); ctx.setStrokeColor(rgb(1, 1, 1, 0.16)); ctx.setLineWidth(3 * u); ctx.strokePath()

// progress ring: track + coral-to-amber arc with a glow
let R: CGFloat = 268 * u, lw: CGFloat = 64 * u
ctx.setLineCap(.round)
ctx.setLineWidth(lw)
ctx.setStrokeColor(rgb(1, 1, 1, 0.09))
ctx.addArc(center: c, radius: R, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
ctx.strokePath()
let start: CGFloat = .pi / 2, end: CGFloat = .pi / 2 - 2 * .pi * 0.74
// gradient along the arc: short segments, colour interpolated by position
func lerp(_ a: [CGFloat], _ b: [CGFloat], _ t: CGFloat) -> CGColor {
    rgb(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)
}
func gradientArc(center: CGPoint, radius: CGFloat, width: CGFloat, from a0: CGFloat, to a1: CGFloat,
                 stops: [[CGFloat]], glow: CGColor) {
    let n = 160
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 40 * u, color: glow)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setLineWidth(width)
    for i in 0..<n {
        let t0 = CGFloat(i) / CGFloat(n), t1 = CGFloat(i + 1) / CGFloat(n)
        let seg = t0 * CGFloat(stops.count - 1)
        let k = min(Int(seg), stops.count - 2)
        ctx.setStrokeColor(lerp(stops[k], stops[k + 1], seg - CGFloat(k)))
        ctx.setLineCap(i == 0 || i == n - 1 ? .round : .butt)
        ctx.addArc(center: center, radius: radius, startAngle: a0 + (a1 - a0) * t0,
                   endAngle: a0 + (a1 - a0) * t1 + (i == n - 1 ? 0 : (a1 - a0) * 0.004), clockwise: a1 < a0)
        ctx.strokePath()
    }
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}
gradientArc(center: c, radius: R, width: lw, from: start, to: end,
            stops: [[1.0, 0.74, 0.42], [0.95, 0.52, 0.32], [0.86, 0.40, 0.30]], glow: rgb(0.98, 0.50, 0.32, 0.8))
// bright head of the arc
let head = CGPoint(x: c.x + R * cos(end), y: c.y + R * sin(end))
ctx.drawRadialGradient(grad([rgb(1, 0.95, 0.85, 0.95), rgb(1, 0.8, 0.6, 0)], [0, 1]),
                       startCenter: head, startRadius: 0, endCenter: head, endRadius: 46 * u, options: [])

// glass lens
let lensR: CGFloat = 196 * u
let lens = CGPath(ellipseIn: CGRect(x: c.x - lensR, y: c.y - lensR, width: 2 * lensR, height: 2 * lensR), transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 30 * u, color: rgb(0, 0, 0, 0.45))
ctx.addPath(lens); ctx.setFillColor(rgb(0.16, 0.10, 0.14, 0.9)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(lens); ctx.clip()
ctx.drawLinearGradient(grad([rgb(1, 1, 1, 0.26), rgb(1, 1, 1, 0.06), rgb(1, 0.7, 0.55, 0.16)], [0, 0.55, 1]),
                       start: CGPoint(x: c.x, y: c.y + lensR), end: CGPoint(x: c.x, y: c.y - lensR), options: [])
// specular highlight
ctx.drawRadialGradient(grad([rgb(1, 1, 1, 0.55), rgb(1, 1, 1, 0)], [0, 1]),
                       startCenter: CGPoint(x: c.x - 70 * u, y: c.y + 120 * u), startRadius: 0,
                       endCenter: CGPoint(x: c.x - 70 * u, y: c.y + 120 * u), endRadius: 150 * u, options: [])
ctx.restoreGState()
ctx.addPath(lens); ctx.setStrokeColor(rgb(1, 1, 1, 0.42)); ctx.setLineWidth(4 * u); ctx.strokePath()

// chat bubble inside the lens
let bw: CGFloat = 196 * u, bh: CGFloat = 146 * u
let bubble = CGMutablePath()
bubble.addRoundedRect(in: CGRect(x: c.x - bw / 2, y: c.y - bh / 2 + 14 * u, width: bw, height: bh),
                      cornerWidth: 54 * u, cornerHeight: 54 * u)
bubble.move(to: CGPoint(x: c.x - 54 * u, y: c.y - bh / 2 + 24 * u))
bubble.addLine(to: CGPoint(x: c.x - 82 * u, y: c.y - bh / 2 - 34 * u))
bubble.addLine(to: CGPoint(x: c.x - 4 * u, y: c.y - bh / 2 + 20 * u))
bubble.closeSubpath()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6 * u), blur: 14 * u, color: rgb(0, 0, 0, 0.35))
ctx.addPath(bubble); ctx.setFillColor(rgb(1, 1, 1, 0.95)); ctx.fillPath()
ctx.restoreGState()
// three dots
for i in -1...1 {
    let p = CGPoint(x: c.x + CGFloat(i) * 52 * u, y: c.y + 14 * u)
    ctx.addEllipse(in: CGRect(x: p.x - 17 * u, y: p.y - 17 * u, width: 34 * u, height: 34 * u))
}
ctx.setFillColor(rgb(0.86, 0.42, 0.30)); ctx.fillPath()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
