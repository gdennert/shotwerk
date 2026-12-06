// Erzeugt das App-Icon (1024 px) – Aufruf: swift scripts/make-icon.swift <ausgabe.png>
import AppKit

let size = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let S = CGFloat(size)

// Grundform mit Verlauf
let inset: CGFloat = 100
let body = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
ctx.addPath(shape)
ctx.setFillColor(CGColor(gray: 0, alpha: 1))
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
let gradient = CGGradient(colorsSpace: cs, colors: [
    CGColor(red: 0.16, green: 0.73, blue: 0.45, alpha: 1),
    CGColor(red: 0.05, green: 0.45, blue: 0.36, alpha: 1),
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: S - inset), end: CGPoint(x: 0, y: inset), options: [])
ctx.restoreGState()

// Sucher-Ecken
ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
ctx.setLineWidth(46)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
let f = CGRect(x: 250, y: 250, width: 524, height: 524)
let l: CGFloat = 150
for (corner, dx, dy) in [(CGPoint(x: f.minX, y: f.maxY), 1.0, -1.0), (CGPoint(x: f.maxX, y: f.maxY), -1.0, -1.0),
                          (CGPoint(x: f.maxX, y: f.minY), -1.0, 1.0), (CGPoint(x: f.minX, y: f.minY), 1.0, 1.0)] {
    ctx.move(to: CGPoint(x: corner.x, y: corner.y + dy * l))
    ctx.addLine(to: corner)
    ctx.addLine(to: CGPoint(x: corner.x + dx * l, y: corner.y))
}
ctx.strokePath()

// Roter Markierungspfeil
let red = CGColor(red: 0.95, green: 0.25, blue: 0.2, alpha: 1)
ctx.setStrokeColor(red)
ctx.setFillColor(red)
ctx.setLineWidth(40)
let a = CGPoint(x: 400, y: 400), tip = CGPoint(x: 600, y: 600)
ctx.move(to: a)
ctx.addLine(to: CGPoint(x: 545, y: 545))
ctx.strokePath()
ctx.move(to: tip)
ctx.addLine(to: CGPoint(x: 490, y: 615))
ctx.addLine(to: CGPoint(x: 615, y: 490))
ctx.closePath()
ctx.fillPath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Icon geschrieben: \(out)")
