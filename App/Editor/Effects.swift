import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Bildeffekte wie im Greenshot-Menü „Effekte“.
enum Effects {
    static func dropShadow(_ img: CGImage, scale: CGFloat) -> CGImage? {
        let off = 4 * scale, blur = 10 * scale
        let left = Int(ceil(max(0, blur - off))), right = Int(ceil(blur + off))
        let top = left, bottom = right
        let w = img.width + left + right, h = img.height + top + bottom
        guard let ctx = Renderer.makeContext(width: w, height: h, colorSpace: img.colorSpace) else { return nil }
        ctx.setShadow(offset: CGSize(width: off, height: -off), blur: blur, color: CGColor(gray: 0, alpha: 0.55))
        ctx.draw(img, in: CGRect(x: left, y: bottom, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    static func tornEdges(_ img: CGImage, scale: CGFloat) -> CGImage? {
        let W = CGFloat(img.width), H = CGFloat(img.height)
        let tooth = 8 * scale, step = 16 * scale
        func jag() -> CGFloat { CGFloat.random(in: 0...tooth) }
        func advance() -> CGFloat { CGFloat.random(in: step * 0.5...step * 1.5) }

        let path = CGMutablePath()
        var x: CGFloat = 0, y: CGFloat = H
        path.move(to: CGPoint(x: 0, y: H - jag()))
        while x < W { x = min(W, x + advance()); path.addLine(to: CGPoint(x: x, y: H - jag())) }
        while y > 0 { y = max(0, y - advance()); path.addLine(to: CGPoint(x: W - jag(), y: y)) }
        while x > 0 { x = max(0, x - advance()); path.addLine(to: CGPoint(x: x, y: jag())) }
        while y < H { y = min(H, y + advance()); path.addLine(to: CGPoint(x: jag(), y: y)) }
        path.closeSubpath()

        guard let ctx = Renderer.makeContext(width: img.width, height: img.height, colorSpace: img.colorSpace) else { return nil }
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
        guard let torn = ctx.makeImage() else { return nil }
        return dropShadow(torn, scale: scale)
    }

    static func border(_ img: CGImage, scale: CGFloat, color: CGColor, width: CGFloat = 2) -> CGImage? {
        let b = max(1, Int((width * scale).rounded()))
        guard let ctx = Renderer.makeContext(width: img.width + 2 * b, height: img.height + 2 * b, colorSpace: img.colorSpace) else { return nil }
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.draw(img, in: CGRect(x: b, y: b, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    static func grayscale(_ img: CGImage) -> CGImage? { Renderer.colorControls(img, saturation: 0) }

    static func invert(_ img: CGImage) -> CGImage? {
        let input = CIImage(cgImage: img)
        let f = CIFilter.colorInvert()
        f.inputImage = input
        guard let out = f.outputImage else { return nil }
        return Renderer.ciContext.createCGImage(out, from: input.extent, format: .RGBA8,
                                                colorSpace: img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB))
    }

    static func rotate(_ img: CGImage, clockwise: Bool) -> CGImage? {
        let w = img.height, h = img.width
        guard let ctx = Renderer.makeContext(width: w, height: h, colorSpace: img.colorSpace) else { return nil }
        if clockwise {
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.rotate(by: -.pi / 2)
        } else {
            ctx.translateBy(x: CGFloat(w), y: 0)
            ctx.rotate(by: .pi / 2)
        }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    static func resize(_ img: CGImage, factor: CGFloat) -> CGImage? {
        let w = max(1, Int((CGFloat(img.width) * factor).rounded()))
        let h = max(1, Int((CGFloat(img.height) * factor).rounded()))
        guard let ctx = Renderer.makeContext(width: w, height: h, colorSpace: img.colorSpace) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Schneidet einfarbige Ränder ab (Farbe der linken oberen Ecke).
    static func autoCrop(_ img: CGImage, tolerance: Int = 12) -> CGImage? {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let r0 = Int(px[0]), g0 = Int(px[1]), b0 = Int(px[2]), a0 = Int(px[3])

        func differs(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return abs(Int(px[i]) - r0) > tolerance || abs(Int(px[i + 1]) - g0) > tolerance
                || abs(Int(px[i + 2]) - b0) > tolerance || abs(Int(px[i + 3]) - a0) > tolerance
        }

        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where differs(x, y) {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                maxY = y
            }
        }
        guard maxX >= minX, maxY >= minY else { return img }
        return img.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
    }
}
