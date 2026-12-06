import AppKit

/// Menüeintrag, der eine Closure ausführt (spart Selektoren für dynamische Menüs).
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, keyEquivalent: String = "", symbol: String? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire(_:)), keyEquivalent: keyEquivalent)
        target = self
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) wird nicht unterstützt") }

    @objc private func fire(_ sender: Any?) { handler() }
}

/// Ziel-Objekt für Controls, deren Aktion eine Closure ist.
final class ActionTarget: NSObject {
    let handler: (Any?) -> Void
    init(_ handler: @escaping (Any?) -> Void) { self.handler = handler }
    @objc func fire(_ sender: Any?) { handler(sender) }
}

extension CGRect {
    /// Rechteck, das von zwei beliebigen Eckpunkten aufgespannt wird.
    static func span(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    var center: CGPoint { CGPoint(x: midX, y: midY) }

    func scaled(_ s: CGFloat) -> CGRect {
        CGRect(x: minX * s, y: minY * s, width: width * s, height: height * s)
    }
}

extension CGPoint {
    func distance(to p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
    func offset(_ d: CGSize) -> CGPoint { CGPoint(x: x + d.width, y: y + d.height) }
}

func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let len2 = dx * dx + dy * dy
    if len2 == 0 { return p.distance(to: a) }
    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
    return p.distance(to: CGPoint(x: a.x + t * dx, y: a.y + t * dy))
}

/// Rastet einen Punkt relativ zum Anker auf 45°-Schritte ein.
func snap45(_ anchor: CGPoint, _ p: CGPoint) -> CGPoint {
    let dx = p.x - anchor.x, dy = p.y - anchor.y
    let len = hypot(dx, dy)
    let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
    return CGPoint(x: anchor.x + cos(angle) * len, y: anchor.y + sin(angle) * len)
}

/// Macht aus dem aufgezogenen Rechteck ein Quadrat (⇧ gedrückt).
func squareSnap(_ anchor: CGPoint, _ p: CGPoint) -> CGPoint {
    let dx = p.x - anchor.x, dy = p.y - anchor.y
    let side = max(abs(dx), abs(dy))
    return CGPoint(x: anchor.x + (dx < 0 ? -side : side), y: anchor.y + (dy < 0 ? -side : side))
}

@MainActor
enum Alerts {
    static func error(_ title: String, _ message: String) {
        NSApp.activate()
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = message
        a.runModal()
    }
}

@MainActor
enum Sounds {
    static let shutter: NSSound? = {
        let base = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/"
        for name in ["Screen Capture.aif", "Grab.aif", "Shutter.aif"] {
            let path = base + name
            if FileManager.default.fileExists(atPath: path) {
                return NSSound(contentsOfFile: path, byReference: true)
            }
        }
        return NSSound(named: "Tink")
    }()

    static func playShutter() {
        guard Settings.shared.playSound, let s = shutter else { return }
        s.stop()
        s.play()
    }
}
