import AppKit

struct RGBA: Codable, Equatable {
    var r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat

    init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .black
        self.init(c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }

    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var cgColor: CGColor { nsColor.cgColor }
    var isVisible: Bool { a > 0.001 }

    func withAlpha(_ a: CGFloat) -> RGBA { RGBA(r, g, b, a) }

    static let red = RGBA(0.89, 0.10, 0.11)
    static let white = RGBA(1, 1, 1)
    static let black = RGBA(0, 0, 0)
    static let yellow = RGBA(1, 0.92, 0.2)
    static let clear = RGBA(1, 1, 1, 0)
}

enum ElementKind: String, Codable, CaseIterable {
    case rectangle, ellipse, line, arrow, freehand, text, speechBubble, counter, highlight, obfuscate, image
}

enum ArrowHeads: String, Codable, CaseIterable {
    case none, start, end, both
    var title: String {
        switch self {
        case .none: return String(localized: "Keine")
        case .start: return String(localized: "Anfang")
        case .end: return String(localized: "Ende")
        case .both: return String(localized: "Beide")
        }
    }
}

enum HighlightMode: String, Codable, CaseIterable {
    case text, area, grayscale, magnify
    var title: String {
        switch self {
        case .text: return String(localized: "Textmarker")
        case .area: return String(localized: "Bereich hervorheben")
        case .grayscale: return String(localized: "Umgebung grau")
        case .magnify: return String(localized: "HighlightMode.magnify", defaultValue: "Vergrößern")
        }
    }
}

enum ObfuscateMode: String, Codable, CaseIterable {
    case pixelate, blur
    var title: String {
        switch self {
        case .pixelate: return String(localized: "Verpixeln")
        case .blur: return String(localized: "Weichzeichnen")
        }
    }
}

/// Eigenschaften eines Objekts (wie die Eigenschaftsleiste in Greenshot).
struct ElementStyle: Codable, Equatable {
    var lineColor = RGBA.red
    var fillColor = RGBA.clear
    var lineWidth: CGFloat = 2
    var shadow = true
    var arrowHeads: ArrowHeads = .end
    var fontName = "Helvetica Neue"
    var fontSize: CGFloat = 18
    var bold = false
    var italic = false
    var highlightMode: HighlightMode = .text
    var obfuscateMode: ObfuscateMode = .pixelate
    /// Pixelgröße beim Verpixeln bzw. Radius beim Weichzeichnen.
    var strength: CGFloat = 8
    var magnification: CGFloat = 2

    static func defaults(for kind: ElementKind) -> ElementStyle {
        var s = ElementStyle()
        switch kind {
        case .rectangle, .ellipse:
            break
        case .line, .arrow:
            s.lineWidth = 3
        case .freehand:
            s.lineWidth = 3
        case .text:
            s.lineWidth = 0
            s.shadow = false
            s.bold = true
        case .speechBubble:
            s.fillColor = .white
            s.lineWidth = 2
            s.fontSize = 16
        case .counter:
            s.fillColor = .red
            s.lineColor = .white
            s.lineWidth = 0
            s.fontSize = 14
        case .highlight:
            s.fillColor = .yellow
            s.shadow = false
        case .obfuscate:
            s.shadow = false
        case .image:
            s.shadow = false
        }
        return s
    }
}

enum Handle: Equatable {
    case corner(Int)   // 0 oben links, im Uhrzeigersinn bis 7 links Mitte
    case p1, p2, tail
}

/// Ein Zeichenobjekt auf dem Bild. Koordinaten in Punkten, Ursprung oben links.
struct Element {
    var id = UUID()
    var kind: ElementKind
    var style: ElementStyle
    var rect: CGRect = .zero
    var p1: CGPoint = .zero
    var p2: CGPoint = .zero
    var tail: CGPoint = .zero
    var points: [CGPoint] = []
    var text = ""
    var image: CGImage?

    init(kind: ElementKind, style: ElementStyle) {
        self.kind = kind
        self.style = style
    }

    var isLineLike: Bool { kind == .line || kind == .arrow }

    var pointsBounds: CGRect {
        guard let first = points.first else { return .zero }
        var r = CGRect(origin: first, size: .zero)
        for p in points.dropFirst() { r = r.union(CGRect(origin: p, size: .zero)) }
        return r
    }

    /// Rahmen, der sich mit den Anfassern ändern lässt.
    var frame: CGRect {
        switch kind {
        case .freehand: return pointsBounds
        case .line, .arrow: return .span(p1, p2)
        default: return rect
        }
    }

    /// Alles, was gezeichnet wird (für Auswahl per Rahmen).
    var bounds: CGRect {
        let pad = style.lineWidth / 2
        switch kind {
        case .speechBubble: return rect.union(CGRect(origin: tail, size: .zero))
        default: return frame.insetBy(dx: -pad, dy: -pad)
        }
    }

    mutating func move(by d: CGSize) {
        rect = rect.offsetBy(dx: d.width, dy: d.height)
        p1 = p1.offset(d)
        p2 = p2.offset(d)
        tail = tail.offset(d)
        points = points.map { $0.offset(d) }
    }

    mutating func setFrame(_ r: CGRect) {
        if kind == .freehand {
            let old = pointsBounds
            let sx = old.width > 0 ? r.width / old.width : 1
            let sy = old.height > 0 ? r.height / old.height : 1
            points = points.map { CGPoint(x: r.minX + ($0.x - old.minX) * sx, y: r.minY + ($0.y - old.minY) * sy) }
        } else {
            rect = r
        }
    }

    var handles: [(Handle, CGPoint)] {
        switch kind {
        case .line, .arrow:
            return [(.p1, p1), (.p2, p2)]
        case .counter:
            return []
        default:
            let r = frame
            var hs: [(Handle, CGPoint)] = [
                (.corner(0), CGPoint(x: r.minX, y: r.minY)),
                (.corner(1), CGPoint(x: r.midX, y: r.minY)),
                (.corner(2), CGPoint(x: r.maxX, y: r.minY)),
                (.corner(3), CGPoint(x: r.maxX, y: r.midY)),
                (.corner(4), CGPoint(x: r.maxX, y: r.maxY)),
                (.corner(5), CGPoint(x: r.midX, y: r.maxY)),
                (.corner(6), CGPoint(x: r.minX, y: r.maxY)),
                (.corner(7), CGPoint(x: r.minX, y: r.midY)),
            ]
            if kind == .speechBubble { hs.append((.tail, tail)) }
            return hs
        }
    }

    static func resize(_ r0: CGRect, handle i: Int, to p: CGPoint) -> CGRect {
        var minX = r0.minX, minY = r0.minY, maxX = r0.maxX, maxY = r0.maxY
        switch i {
        case 0: minX = p.x; minY = p.y
        case 1: minY = p.y
        case 2: maxX = p.x; minY = p.y
        case 3: maxX = p.x
        case 4: maxX = p.x; maxY = p.y
        case 5: maxY = p.y
        case 6: minX = p.x; maxY = p.y
        default: minX = p.x
        }
        return CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
    }

    func hitTest(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        let tol = max(style.lineWidth / 2, 0) + tolerance
        switch kind {
        case .line, .arrow:
            return distanceToSegment(p, p1, p2) <= tol
        case .freehand:
            if points.count == 1 { return p.distance(to: points[0]) <= tol }
            return zip(points, points.dropFirst()).contains { distanceToSegment(p, $0, $1) <= tol }
        case .ellipse:
            let r = rect.insetBy(dx: -tol, dy: -tol)
            return CGPath(ellipseIn: r, transform: nil).contains(p)
        case .speechBubble:
            return Renderer.bubblePath(rect, tail: tail).contains(p) || rect.insetBy(dx: -tol, dy: -tol).contains(p)
        default:
            return rect.insetBy(dx: -tol, dy: -tol).contains(p)
        }
    }
}

/// Werkzeuge der linken Leiste, mit Greenshot-Tastenkürzeln.
enum Tool: String, CaseIterable {
    case select, rectangle, ellipse, line, arrow, freehand, text, speechBubble, counter, highlight, obfuscate, crop

    var elementKind: ElementKind? {
        switch self {
        case .select, .crop: return nil
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .line: return .line
        case .arrow: return .arrow
        case .freehand: return .freehand
        case .text: return .text
        case .speechBubble: return .speechBubble
        case .counter: return .counter
        case .highlight: return .highlight
        case .obfuscate: return .obfuscate
        }
    }

    var title: String {
        switch self {
        case .select: return String(localized: "Auswählen")
        case .rectangle: return String(localized: "Rechteck")
        case .ellipse: return String(localized: "Ellipse")
        case .line: return String(localized: "Linie")
        case .arrow: return String(localized: "Pfeil")
        case .freehand: return String(localized: "Freihand")
        case .text: return String(localized: "Text")
        case .speechBubble: return String(localized: "Sprechblase")
        case .counter: return String(localized: "Nummerierung")
        case .highlight: return String(localized: "Hervorheben")
        case .obfuscate: return String(localized: "Unkenntlich machen")
        case .crop: return String(localized: "Zuschneiden")
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .freehand: return "scribble"
        case .text: return "textformat"
        case .speechBubble: return "bubble.left"
        case .counter: return "1.circle"
        case .highlight: return "highlighter"
        case .obfuscate: return "eye.slash"
        case .crop: return "crop"
        }
    }

    var shortcut: Character? {
        switch self {
        case .select: return nil // Esc
        case .rectangle: return "r"
        case .ellipse: return "e"
        case .line: return "l"
        case .arrow: return "a"
        case .freehand: return "f"
        case .text: return "t"
        case .speechBubble: return "s"
        case .counter: return "i"
        case .highlight: return "h"
        case .obfuscate: return "o"
        case .crop: return "c"
        }
    }

    var hint: String {
        switch self {
        case .select: return String(localized: "Objekt anklicken zum Auswählen, ziehen zum Verschieben · Doppelklick bearbeitet Text")
        case .rectangle, .ellipse, .highlight, .obfuscate: return String(localized: "Rahmen aufziehen · ⇧ für Quadrat")
        case .line, .arrow: return String(localized: "Linie ziehen · ⇧ rastet in 45°-Schritten ein")
        case .freehand: return String(localized: "Mit gedrückter Maustaste zeichnen")
        case .text: return String(localized: "Klicken oder Rahmen aufziehen, dann tippen · Esc beendet die Eingabe")
        case .speechBubble: return String(localized: "Rahmen aufziehen, dann tippen · Spitze über den Anfasser verschieben")
        case .counter: return String(localized: "Klicken setzt eine fortlaufende Nummer")
        case .crop: return String(localized: "Bereich aufziehen · ⏎ oder Doppelklick schneidet zu · Esc bricht ab")
        }
    }
}
