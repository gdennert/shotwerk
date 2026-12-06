import AppKit

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Zeigt das eingefrorene Bildschirmbild.
private final class FrozenImageView: NSView {
    let image: CGImage
    init(frame: NSRect, image: CGImage) {
        self.image = image
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.contents = image
        layer?.contentsGravity = .resize
    }
}

/// Vollbild-Auswahl über allen Bildschirmen: Bereich aufziehen oder Fenster anklicken – wie bei Greenshot.
@MainActor
final class CaptureOverlay {
    enum Mode { case region, window }
    enum Result {
        case region(CGRect, title: String?)
        case window(WindowCandidate)
        case cancelled
    }

    let snapshot: DesktopSnapshot
    private(set) var mode: Mode
    private(set) var anchor: CGPoint?
    private(set) var mouse: CGPoint
    private(set) var hovered: WindowCandidate?
    private var panels: [NSPanel] = []
    private var views: [OverlayView] = []
    private var completion: ((Result) -> Void)?

    init(snapshot: DesktopSnapshot, mode: Mode) {
        self.snapshot = snapshot
        self.mode = mode
        self.mouse = NSEvent.mouseLocation
    }

    var selection: CGRect? {
        guard let anchor else { return nil }
        let a = anchor, b = mouse
        let x0 = floor(min(a.x, b.x)), y0 = floor(min(a.y, b.y))
        let x1 = ceil(max(a.x, b.x)), y1 = ceil(max(a.y, b.y))
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Das, was gerade hervorgehoben (und bei Klick aufgenommen) wird.
    var highlightRect: CGRect? {
        if let s = selection { return s }
        if let h = hovered { return h.frame.intersection(snapshot.union) }
        if mode == .region { return snapshot.display(containing: mouse)?.frame }
        return nil
    }

    func run(completion: @escaping (Result) -> Void) {
        self.completion = completion
        for shot in snapshot.displays {
            let panel = OverlayPanel(contentRect: shot.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.isOpaque = true
            panel.hasShadow = false
            panel.backgroundColor = .black
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isReleasedWhenClosed = false
            panel.acceptsMouseMovedEvents = true
            panel.hidesOnDeactivate = false
            panel.animationBehavior = .none

            let bounds = CGRect(origin: .zero, size: shot.frame.size)
            let container = FrozenImageView(frame: bounds, image: shot.image)
            let view = OverlayView(frame: bounds, overlay: self, shot: shot)
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
            panel.contentView = container
            panel.setFrame(shot.frame, display: false)
            panels.append(panel)
            views.append(view)
        }
        NSApp.activate()
        for p in panels { p.orderFrontRegardless() }
        let keyIndex = snapshot.displays.firstIndex { $0.frame.contains(mouse) } ?? 0
        panels[keyIndex].makeKeyAndOrderFront(nil)
        panels[keyIndex].makeFirstResponder(views[keyIndex])
        NSCursor.crosshair.set()
        updateHover()
        refresh()
    }

    // MARK: Ereignisse aus den Ansichten

    func mouseMoved(_ p: CGPoint) {
        mouse = p
        if anchor == nil { updateHover() }
        refresh()
    }

    func mouseDown(_ p: CGPoint) {
        mouse = p
        if mode == .region { anchor = p }
        refresh()
    }

    func mouseDragged(_ p: CGPoint) {
        mouse = p
        if anchor != nil { hovered = nil }
        refresh()
    }

    func mouseUp(_ p: CGPoint) {
        mouse = p
        switch mode {
        case .region:
            if let sel = selection, sel.width >= 3, sel.height >= 3 {
                finish(.region(sel, title: nil))
                return
            }
            // Klick ohne Ziehen: Fenster (oder Bildschirm) unter dem Mauszeiger übernehmen.
            anchor = nil
            updateHover()
            if let h = hovered {
                finish(.region(h.frame.intersection(snapshot.union), title: h.title))
            } else if let screen = snapshot.display(containing: p) {
                finish(.region(screen.frame, title: nil))
            }
        case .window:
            if let h = hovered { finish(.window(h)) }
        }
    }

    func keyDown(_ event: NSEvent) {
        switch event.keyCode {
        case 53: // Esc
            finish(.cancelled)
        case 49: // Leertaste: zwischen Bereichs- und Fenstermodus wechseln
            mode = (mode == .region) ? .window : .region
            anchor = nil
            updateHover()
            refresh()
        case 36, 76: // Return
            if let sel = selection, sel.width >= 1, sel.height >= 1 {
                finish(.region(sel, title: nil))
            } else if mode == .window, let h = hovered {
                finish(.window(h))
            } else if mode == .region {
                anchor = mouse
                hovered = nil
                refresh()
            }
        case 123, 124, 125, 126: // Pfeiltasten: Mauszeiger pixelgenau bewegen
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            var p = mouse
            switch event.keyCode {
            case 123: p.x -= step
            case 124: p.x += step
            case 125: p.y -= step
            default: p.y += step
            }
            CGWarpMouseCursorPosition(ScreenCapturer.toCG(p))
            CGAssociateMouseAndMouseCursorPosition(1)
            mouseMoved(p)
        default:
            break
        }
    }

    func cancel() { finish(.cancelled) }

    // MARK: Intern

    private func updateHover() {
        hovered = snapshot.windows.first { $0.frame.contains(mouse) }
    }

    private func refresh() {
        for v in views { v.needsDisplay = true }
    }

    private func finish(_ result: Result) {
        guard let completion else { return }
        self.completion = nil
        for p in panels { p.orderOut(nil) }
        panels.removeAll()
        views.removeAll()
        NSCursor.arrow.set()
        completion(result)
    }
}

/// Zeichnet Abdunklung, Auswahlrahmen, Maße und Lupe für einen Bildschirm.
private final class OverlayView: NSView {
    unowned let overlay: CaptureOverlay
    let shot: DisplayShot

    init(frame: NSRect, overlay: CaptureOverlay, shot: DisplayShot) {
        self.overlay = overlay
        self.shot = shot
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) { overlay.mouseMoved(NSEvent.mouseLocation) }
    override func mouseDown(with event: NSEvent) { overlay.mouseDown(NSEvent.mouseLocation) }
    override func mouseDragged(with event: NSEvent) { overlay.mouseDragged(NSEvent.mouseLocation) }
    override func mouseUp(with event: NSEvent) { overlay.mouseUp(NSEvent.mouseLocation) }
    override func rightMouseDown(with event: NSEvent) { overlay.cancel() }
    override func keyDown(with event: NSEvent) { overlay.keyDown(event) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let origin = shot.frame.origin
        let hole = overlay.highlightRect.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }

        // Abdunkeln außerhalb der Auswahl
        let path = CGMutablePath()
        path.addRect(bounds)
        if let hole { path.addRect(hole) }
        ctx.addPath(path)
        ctx.setFillColor(NSColor(white: 0, alpha: 0.4).cgColor)
        ctx.fillPath(using: .evenOdd)

        if let hole, hole.intersects(bounds) {
            ctx.setStrokeColor(NSColor.systemRed.cgColor)
            ctx.setLineWidth(overlay.selection != nil ? 1 : 2)
            ctx.stroke(hole.insetBy(dx: -0.5, dy: -0.5))
        }

        let m = CGPoint(x: overlay.mouse.x - origin.x, y: overlay.mouse.y - origin.y)
        guard bounds.contains(m) else { return }

        // Fadenkreuz-Hilfslinien vor dem Aufziehen
        if overlay.mode == .region && overlay.anchor == nil {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor(white: 1, alpha: 0.55).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            ctx.move(to: CGPoint(x: 0, y: floor(m.y) + 0.5)); ctx.addLine(to: CGPoint(x: bounds.maxX, y: floor(m.y) + 0.5))
            ctx.move(to: CGPoint(x: floor(m.x) + 0.5, y: 0)); ctx.addLine(to: CGPoint(x: floor(m.x) + 0.5, y: bounds.maxY))
            ctx.strokePath()
            ctx.restoreGState()
        }

        let label: String
        if let sel = overlay.selection {
            let s = shot.scale
            label = "\(Int((sel.width * s).rounded())) × \(Int((sel.height * s).rounded()))"
        } else if overlay.mode == .window || overlay.hovered != nil, let h = overlay.hovered {
            label = h.appName.isEmpty || h.appName == h.title ? h.title : "\(h.appName) – \(h.title)"
        } else {
            let px = Int((m.x * shot.scale).rounded()), py = Int(((bounds.height - m.y) * shot.scale).rounded())
            label = "\(px), \(py)"
        }
        drawLabel(label, near: m)

        if Settings.shared.showMagnifier && overlay.mode == .region {
            drawMagnifier(at: m, ctx: ctx)
        }
        drawHint()
    }

    private func drawLabel(_ text: String, near m: CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var r = CGRect(x: m.x + 16, y: m.y + 16, width: min(size.width, 420) + 12, height: size.height + 6)
        if r.maxX > bounds.maxX { r.origin.x = m.x - 16 - r.width }
        if r.maxY > bounds.maxY { r.origin.y = m.y - 16 - r.height }
        NSColor(white: 0, alpha: 0.78).setFill()
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(with: r.insetBy(dx: 6, dy: 3), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin],
                                attributes: attrs)
    }

    private func drawMagnifier(at m: CGPoint, ctx: CGContext) {
        let zoom: CGFloat = 8
        let count = 15
        let half = CGFloat(count / 2)
        let size = CGFloat(count) * zoom
        var box = CGRect(x: m.x + 20, y: m.y - 20 - size, width: size, height: size)
        if box.maxX > bounds.maxX { box.origin.x = m.x - 20 - size }
        if box.minY < bounds.minY { box.origin.y = m.y + 40 }

        let s = shot.scale
        let px = floor(m.x * s), py = floor((bounds.height - m.y) * s)
        let src = CGRect(x: px - half, y: py - half, width: CGFloat(count), height: CGFloat(count))
        let clipped = src.intersection(CGRect(x: 0, y: 0, width: shot.image.width, height: shot.image.height))

        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.clip()
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(box)
        if !clipped.isNull, let crop = shot.image.cropping(to: clipped) {
            let dx = (clipped.minX - src.minX) * zoom
            let dyTop = (clipped.minY - src.minY) * zoom
            let dest = CGRect(x: box.minX + dx, y: box.maxY - dyTop - clipped.height * zoom,
                              width: clipped.width * zoom, height: clipped.height * zoom)
            ctx.interpolationQuality = .none
            ctx.draw(crop, in: dest)
        }
        // Mittelpixel markieren
        let c = CGRect(x: box.minX + half * zoom, y: box.minY + half * zoom, width: zoom, height: zoom)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(3)
        ctx.stroke(c)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(c)
        ctx.restoreGState()

        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.9).cgColor)
        ctx.setLineWidth(1.5)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.strokePath()
    }

    private func drawHint() {
        let text = overlay.mode == .region
            ? String(localized: "Bereich aufziehen · Klick nimmt Fenster · Leertaste: Fenstermodus · Pfeiltasten + ⏎ · Esc")
            : String(localized: "Fenster anklicken · Leertaste: Bereichsmodus · Esc")
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let r = CGRect(x: bounds.midX - size.width / 2 - 12, y: 28, width: size.width + 24, height: size.height + 10)
        NSColor(white: 0, alpha: 0.7).setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        (text as NSString).draw(at: CGPoint(x: r.minX + 12, y: r.minY + 5), withAttributes: attrs)
    }
}
