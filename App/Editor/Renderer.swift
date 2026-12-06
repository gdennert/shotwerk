import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Zeichnet Bild + Objekte in eine Bitmap in voller Pixelauflösung.
enum Renderer {
    static let ciContext = CIContext(options: [.cacheIntermediates: false])

    static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace?) -> CGContext? {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        if let cs = colorSpace, cs.model == .rgb,
           let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info) {
            return ctx
        }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
    }

    /// Zeichnet ein CGImage aufrecht in ein Rechteck eines Kontexts mit Ursprung oben links.
    static func drawImage(_ img: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    static func render(base: CGImage, scale: CGFloat, elements: [Element], skipTextFor: UUID? = nil) -> CGImage? {
        guard let ctx = makeContext(width: base.width, height: base.height, colorSpace: base.colorSpace) else { return nil }
        let H = CGFloat(base.height)
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        ctx.translateBy(x: 0, y: H)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let canvas = CGSize(width: CGFloat(base.width) / scale, height: H / scale)
        var counter = 0
        for e in elements {
            if e.kind == .counter { counter += 1 }
            draw(e, ctx: ctx, scale: scale, canvas: canvas, number: counter, drawText: e.id != skipTextFor)
        }
        return ctx.makeImage()
    }

    // MARK: Einzelne Objekte

    private static func draw(_ e: Element, ctx: CGContext, scale: CGFloat, canvas: CGSize, number: Int, drawText: Bool) {
        let s = e.style
        let shadowKinds: Set<ElementKind> = [.rectangle, .ellipse, .line, .arrow, .freehand, .text, .speechBubble, .counter, .image]
        let useShadow = s.shadow && shadowKinds.contains(e.kind)
        if useShadow {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 2 * scale, height: -2 * scale), blur: 4 * scale,
                          color: CGColor(gray: 0, alpha: 0.5))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer {
            if useShadow {
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
        }

        switch e.kind {
        case .rectangle:
            fillAndStroke(CGPath(rect: e.rect, transform: nil), s, ctx)

        case .ellipse:
            fillAndStroke(CGPath(ellipseIn: e.rect, transform: nil), s, ctx)

        case .line, .arrow:
            drawLine(e, ctx)

        case .freehand:
            guard s.lineWidth > 0, let first = e.points.first else { return }
            let path = CGMutablePath()
            path.move(to: first)
            if e.points.count == 1 {
                path.addLine(to: first)
            } else {
                for i in 1..<e.points.count {
                    let a = e.points[i - 1], b = e.points[i]
                    path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
                }
                path.addLine(to: e.points[e.points.count - 1])
            }
            ctx.addPath(path)
            ctx.setStrokeColor(s.lineColor.cgColor)
            ctx.setLineWidth(s.lineWidth)
            ctx.strokePath()

        case .text:
            fillAndStroke(CGPath(rect: e.rect, transform: nil), s, ctx, strokeColor: s.lineColor)
            if drawText { drawString(e.text, in: textArea(e), style: s, centered: false, ctx: ctx) }

        case .speechBubble:
            fillAndStroke(bubblePath(e.rect, tail: e.tail), s, ctx)
            if drawText {
                let area = textArea(e)
                let h = min(textHeight(e.text, style: s, width: area.width), area.height)
                let r = CGRect(x: area.minX, y: area.midY - h / 2, width: area.width, height: h)
                drawString(e.text, in: r, style: s, centered: true, ctx: ctx)
            }

        case .counter:
            let r = e.rect
            ctx.setFillColor(s.fillColor.cgColor)
            ctx.fillEllipse(in: r)
            let font = NSFont.systemFont(ofSize: r.height * 0.55, weight: .bold)
            let str = "\(number)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: s.lineColor.nsColor]
            let size = str.size(withAttributes: attrs)
            withNSContext(ctx) {
                str.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
            }

        case .highlight:
            drawHighlight(e, ctx: ctx, scale: scale, canvas: canvas)

        case .obfuscate:
            guard let snap = ctx.makeImage(), let pr = pixelRect(e.rect, scale: scale, image: snap),
                  let crop = snap.cropping(to: pr) else { return }
            let out: CGImage?
            switch s.obfuscateMode {
            case .pixelate: out = pixelate(crop, block: max(2, s.strength * scale))
            case .blur: out = blur(crop, radius: s.strength * scale)
            }
            if let out { drawImage(out, in: pr.scaled(1 / scale), ctx: ctx) }

        case .image:
            if let img = e.image { drawImage(img, in: e.rect, ctx: ctx) }
        }
    }

    private static func fillAndStroke(_ path: CGPath, _ s: ElementStyle, _ ctx: CGContext, strokeColor: RGBA? = nil) {
        if s.fillColor.isVisible {
            ctx.addPath(path)
            ctx.setFillColor(s.fillColor.cgColor)
            ctx.fillPath()
        }
        if s.lineWidth > 0 {
            ctx.addPath(path)
            ctx.setStrokeColor((strokeColor ?? s.lineColor).cgColor)
            ctx.setLineWidth(s.lineWidth)
            ctx.strokePath()
        }
    }

    private static func drawLine(_ e: Element, _ ctx: CGContext) {
        let s = e.style
        guard s.lineWidth > 0 else { return }
        var a = e.p1, b = e.p2
        ctx.setStrokeColor(s.lineColor.cgColor)
        ctx.setFillColor(s.lineColor.cgColor)
        if e.kind == .arrow {
            let len = a.distance(to: b)
            let head = max(10, s.lineWidth * 3 + 6)
            if len > head {
                if s.arrowHeads == .end || s.arrowHeads == .both { b = arrowHead(from: a, to: b, size: head, ctx) }
                if s.arrowHeads == .start || s.arrowHeads == .both { a = arrowHead(from: e.p2, to: a, size: head, ctx) }
            }
        }
        ctx.setLineWidth(s.lineWidth)
        ctx.move(to: a)
        ctx.addLine(to: b)
        ctx.strokePath()
    }

    /// Zeichnet eine Pfeilspitze bei `tip` und gibt den Punkt zurück, an dem die Linie enden soll.
    private static func arrowHead(from a: CGPoint, to tip: CGPoint, size: CGFloat, _ ctx: CGContext) -> CGPoint {
        let ang = atan2(tip.y - a.y, tip.x - a.x)
        let half = size * 0.45
        let base = CGPoint(x: tip.x - cos(ang) * size, y: tip.y - sin(ang) * size)
        let left = CGPoint(x: base.x + sin(ang) * half, y: base.y - cos(ang) * half)
        let right = CGPoint(x: base.x - sin(ang) * half, y: base.y + cos(ang) * half)
        ctx.move(to: tip)
        ctx.addLine(to: left)
        ctx.addLine(to: right)
        ctx.closePath()
        ctx.fillPath()
        // Linie etwas in die Spitze hineinführen, damit keine Lücke entsteht
        return CGPoint(x: tip.x - cos(ang) * size * 0.7, y: tip.y - sin(ang) * size * 0.7)
    }

    private static func drawHighlight(_ e: Element, ctx: CGContext, scale: CGFloat, canvas: CGSize) {
        let s = e.style
        let r = e.rect
        let full = CGRect(origin: .zero, size: canvas)
        switch s.highlightMode {
        case .text:
            ctx.saveGState()
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(s.fillColor.withAlpha(1).cgColor)
            ctx.fill(r)
            ctx.restoreGState()
        case .area:
            let path = CGMutablePath()
            path.addRect(full)
            path.addRect(r)
            ctx.addPath(path)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
            ctx.fillPath(using: .evenOdd)
        case .grayscale:
            guard let snap = ctx.makeImage(), let gray = colorControls(snap, saturation: 0) else { return }
            ctx.saveGState()
            let path = CGMutablePath()
            path.addRect(full)
            path.addRect(r)
            ctx.addPath(path)
            ctx.clip(using: .evenOdd)
            drawImage(gray, in: full, ctx: ctx)
            ctx.restoreGState()
        case .magnify:
            guard let snap = ctx.makeImage(), let pr = pixelRect(r, scale: scale, image: snap) else { return }
            let f = max(1, s.magnification)
            let src = CGRect(x: pr.midX - pr.width / f / 2, y: pr.midY - pr.height / f / 2,
                             width: pr.width / f, height: pr.height / f).integral
            guard let crop = snap.cropping(to: src) else { return }
            ctx.saveGState()
            ctx.interpolationQuality = .high
            drawImage(crop, in: r, ctx: ctx)
            ctx.restoreGState()
            ctx.setStrokeColor(CGColor(gray: 0.3, alpha: 1))
            ctx.setLineWidth(1)
            ctx.stroke(r)
        }
    }

    // MARK: Text

    static func font(for s: ElementStyle) -> NSFont {
        var traits: NSFontTraitMask = []
        if s.bold { traits.insert(.boldFontMask) }
        if s.italic { traits.insert(.italicFontMask) }
        if let f = NSFontManager.shared.font(withFamily: s.fontName, traits: traits, weight: 5, size: s.fontSize) {
            return f
        }
        let base = NSFont.systemFont(ofSize: s.fontSize, weight: s.bold ? .bold : .regular)
        return s.italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
    }

    static func textAttributes(_ s: ElementStyle, centered: Bool) -> [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.alignment = centered ? .center : .left
        para.lineBreakMode = .byWordWrapping
        return [.font: font(for: s), .foregroundColor: s.lineColor.nsColor, .paragraphStyle: para]
    }

    /// Bereich, in dem der Text eines Objekts steht.
    static func textArea(_ e: Element) -> CGRect {
        switch e.kind {
        case .speechBubble:
            let pad = 6 + e.style.lineWidth + min(e.rect.width, e.rect.height) * 0.08
            return e.rect.insetBy(dx: pad, dy: pad)
        default:
            let pad = 4 + e.style.lineWidth
            return e.rect.insetBy(dx: pad, dy: pad)
        }
    }

    static func textHeight(_ text: String, style: ElementStyle, width: CGFloat) -> CGFloat {
        let str = NSAttributedString(string: text.isEmpty ? " " : text, attributes: textAttributes(style, centered: false))
        let r = str.boundingRect(with: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude),
                                 options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(r.height)
    }

    private static func drawString(_ text: String, in r: CGRect, style: ElementStyle, centered: Bool, ctx: CGContext) {
        guard !text.isEmpty else { return }
        let str = NSAttributedString(string: text, attributes: textAttributes(style, centered: centered))
        withNSContext(ctx) {
            str.draw(with: r, options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }

    private static func withNSContext(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Formen

    static func bubblePath(_ r: CGRect, tail: CGPoint) -> CGPath {
        let radius = min(16, min(r.width, r.height) / 3)
        let body = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        guard !r.contains(tail), r.width > 2, r.height > 2 else { return body }
        let c = r.center
        let ang = atan2(tail.y - c.y, tail.x - c.x)
        let bw = max(6, min(r.width, r.height) * 0.22)
        let b1 = CGPoint(x: c.x + sin(ang) * bw, y: c.y - cos(ang) * bw)
        let b2 = CGPoint(x: c.x - sin(ang) * bw, y: c.y + cos(ang) * bw)
        let tri = CGMutablePath()
        tri.move(to: b1)
        tri.addLine(to: tail)
        tri.addLine(to: b2)
        tri.closeSubpath()
        return body.union(tri)
    }

    // MARK: Bildfilter

    static func pixelRect(_ r: CGRect, scale: CGFloat, image: CGImage) -> CGRect? {
        let pr = r.scaled(scale).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (pr.isNull || pr.width < 1 || pr.height < 1) ? nil : pr
    }

    static func pixelate(_ img: CGImage, block: CGFloat) -> CGImage? {
        let w = img.width, h = img.height
        let sw = max(1, Int(ceil(CGFloat(w) / block))), sh = max(1, Int(ceil(CGFloat(h) / block)))
        guard let small = makeContext(width: sw, height: sh, colorSpace: img.colorSpace) else { return nil }
        small.interpolationQuality = .high
        small.draw(img, in: CGRect(x: 0, y: CGFloat(sh) - CGFloat(h) / block, width: CGFloat(w) / block, height: CGFloat(h) / block))
        guard let tiny = small.makeImage(), let big = makeContext(width: w, height: h, colorSpace: img.colorSpace) else { return nil }
        big.interpolationQuality = .none
        big.draw(tiny, in: CGRect(x: 0, y: CGFloat(h) - CGFloat(sh) * block, width: CGFloat(sw) * block, height: CGFloat(sh) * block))
        return big.makeImage()
    }

    static func blur(_ img: CGImage, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: img)
        let f = CIFilter.gaussianBlur()
        f.inputImage = input.clampedToExtent()
        f.radius = Float(radius)
        guard let out = f.outputImage?.cropped(to: input.extent) else { return nil }
        return ciContext.createCGImage(out, from: input.extent, format: .RGBA8,
                                       colorSpace: img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB))
    }

    static func colorControls(_ img: CGImage, saturation: Float) -> CGImage? {
        let input = CIImage(cgImage: img)
        let f = CIFilter.colorControls()
        f.inputImage = input
        f.saturation = saturation
        guard let out = f.outputImage else { return nil }
        return ciContext.createCGImage(out, from: input.extent, format: .RGBA8,
                                       colorSpace: img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB))
    }
}
