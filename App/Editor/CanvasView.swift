import AppKit

@MainActor
protocol CanvasDelegate: AnyObject {
    func canvasSelectionChanged()
    func canvasDocumentChanged()
    func canvasToolChanged()
}

/// Gemeinsame Ablage für kopierte Objekte (zwischen Editorfenstern).
@MainActor
enum ElementClipboard {
    static var elements: [Element] = []
    static var changeCount = -1
    static let type = NSPasteboard.PasteboardType("com.dennert.shotwerk.elements")
}

/// Zeichenfläche des Editors. Koordinaten in Punkten, Ursprung oben links.
final class CanvasView: NSView, NSTextViewDelegate, NSMenuItemValidation {
    let doc: EditorDocument
    weak var delegate: CanvasDelegate?

    var tool: Tool = .select {
        didSet {
            guard tool != oldValue else { return }
            commitTextEditing()
            if tool != .crop { cropRect = nil }
            if tool != .select { selection = [] }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
            delegate?.canvasToolChanged()
        }
    }

    private(set) var selection: [UUID] = []
    var cropRect: CGRect? { didSet { needsDisplay = true } }

    private var composite: CGImage?

    private enum Drag {
        case none
        case create(id: UUID, anchor: CGPoint)
        case move(start: CGPoint, originals: [UUID: Element], didCheckpoint: Bool)
        case resize(id: UUID, handle: Handle, original: Element, didCheckpoint: Bool)
        case crop(anchor: CGPoint)
        case rubber(start: CGPoint, current: CGPoint)
    }
    private var drag: Drag = .none

    private var textView: NSTextView?
    private(set) var editingID: UUID?
    private var editingOriginalText = ""
    private var editingIsNew = false
    private var editingStyleChanged = false

    private var lastStyleKey = ""
    private var lastStyleTime = Date.distantPast

    init(doc: EditorDocument) {
        self.doc = doc
        super.init(frame: CGRect(origin: .zero, size: doc.canvasSize))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var magnification: CGFloat { enclosingScrollView?.magnification ?? 1 }
    /// Ein Bildschirmpunkt in Zeichenflächen-Einheiten.
    private var onePoint: CGFloat { 1 / max(magnification, 0.01) }

    // MARK: Änderungen

    func documentChanged() {
        composite = nil
        if frame.size != doc.canvasSize { setFrameSize(doc.canvasSize) }
        selection = selection.filter { doc.index(of: $0) != nil }
        needsDisplay = true
        delegate?.canvasDocumentChanged()
    }

    func setSelection(_ ids: [UUID]) {
        selection = ids
        needsDisplay = true
        delegate?.canvasSelectionChanged()
    }

    func selectAllElements() {
        commitTextEditing()
        tool = .select
        setSelection(doc.elements.map(\.id))
    }

    /// Stil, den die Eigenschaftsleiste gerade anzeigt.
    var styleContext: (kind: ElementKind, style: ElementStyle)? {
        if let id = editingID ?? selection.first, let e = doc.element(id) { return (e.kind, e.style) }
        if let k = tool.elementKind { return (k, Settings.shared.style(for: k)) }
        return nil
    }

    /// Eigenschaft ändern – wirkt auf die Auswahl und merkt sich den Wert fürs Werkzeug.
    func applyStyle(key: String, _ mutate: (inout ElementStyle) -> Void) {
        let targets = editingID.map { [$0] } ?? selection
        if targets.isEmpty {
            if let k = tool.elementKind {
                var s = Settings.shared.style(for: k)
                mutate(&s)
                Settings.shared.setStyle(s, for: k)
            }
            return
        }
        if editingID != nil {
            editingStyleChanged = true
        } else {
            let fullKey = key + targets.map(\.uuidString).joined()
            if fullKey != lastStyleKey || Date().timeIntervalSince(lastStyleTime) > 1.5 { doc.checkpoint() }
            lastStyleKey = fullKey
            lastStyleTime = Date()
        }
        for id in targets {
            guard var e = doc.element(id) else { continue }
            mutate(&e.style)
            if e.kind == .counter {
                let d = e.style.fontSize * 1.8
                let c = e.rect.center
                e.rect = CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)
            }
            doc.update(e)
            Settings.shared.setStyle(e.style, for: e.kind)
        }
        if let tv = textView, let id = editingID, let e = doc.element(id) {
            tv.font = Renderer.font(for: e.style)
            tv.textColor = e.style.lineColor.nsColor
            tv.insertionPointColor = e.style.lineColor.nsColor
            tv.typingAttributes = Renderer.textAttributes(e.style, centered: e.kind == .speechBubble)
            layoutTextView()
        }
        documentChanged()
    }

    // MARK: Zeichnen

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        drawChecker(ctx, dirtyRect)
        if composite == nil { composite = doc.render(skipTextFor: editingID) }
        if let img = composite {
            ctx.interpolationQuality = magnification >= 2 ? .none : .high
            Renderer.drawImage(img, in: bounds, ctx: ctx)
        }

        let px = onePoint
        let accent = NSColor.controlAccentColor
        for id in selection {
            guard let e = doc.element(id) else { continue }
            if !e.isLineLike {
                ctx.saveGState()
                ctx.setStrokeColor(accent.cgColor)
                ctx.setLineWidth(px)
                ctx.setLineDash(phase: 0, lengths: [4 * px, 3 * px])
                ctx.stroke(e.frame.insetBy(dx: -2 * px, dy: -2 * px))
                ctx.restoreGState()
            }
            for (h, p) in e.handles {
                let size = 8 * px
                let r = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
                ctx.setFillColor(h == .tail ? NSColor.systemOrange.cgColor : NSColor.white.cgColor)
                ctx.setStrokeColor(accent.cgColor)
                ctx.setLineWidth(px)
                if h == .tail { ctx.fillEllipse(in: r); ctx.strokeEllipse(in: r) } else { ctx.fill(r); ctx.stroke(r) }
            }
        }

        if case .rubber(let s, let c) = drag {
            let r = CGRect.span(s, c)
            ctx.setFillColor(accent.withAlphaComponent(0.12).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(px)
            ctx.stroke(r)
        }

        if let r = cropRect {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(r)
            ctx.addPath(path)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.45))
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(px)
            ctx.setLineDash(phase: 0, lengths: [5 * px, 4 * px])
            ctx.stroke(r)
            ctx.setLineDash(phase: 0, lengths: [])
        }
    }

    private func drawChecker(_ ctx: CGContext, _ rect: CGRect) {
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        let s: CGFloat = 8
        ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
        let r = rect.intersection(bounds)
        guard !r.isNull else { return }
        var y = floor(r.minY / s) * s
        while y < r.maxY {
            var x = floor(r.minX / s) * s
            while x < r.maxX {
                if (Int(x / s) + Int(y / s)) % 2 == 0 { ctx.fill(CGRect(x: x, y: y, width: s, height: s)) }
                x += s
            }
            y += s
        }
    }

    override func resetCursorRects() {
        let cursor: NSCursor
        switch tool {
        case .select: cursor = .arrow
        case .text: cursor = .iBeam
        default: cursor = .crosshair
        }
        addCursorRect(visibleRect, cursor: cursor)
    }

    // MARK: Maus

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    private func handleHit(_ p: CGPoint) -> (UUID, Handle)? {
        let r = 6 * onePoint
        for id in selection.reversed() {
            guard let e = doc.element(id) else { continue }
            for (h, hp) in e.handles where abs(hp.x - p.x) <= r && abs(hp.y - p.y) <= r { return (id, h) }
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        commitTextEditing()
        window?.makeFirstResponder(self)
        let p = point(event)
        let shift = event.modifierFlags.contains(.shift)

        if tool != .crop, let (id, h) = handleHit(p), let e = doc.element(id) {
            drag = .resize(id: id, handle: h, original: e, didCheckpoint: false)
            return
        }

        switch tool {
        case .select:
            if let e = doc.topElement(at: p, tolerance: 4 * onePoint) {
                if event.clickCount == 2, e.kind == .text || e.kind == .speechBubble {
                    setSelection([e.id])
                    beginTextEditing(e.id, isNew: false)
                    return
                }
                if shift {
                    if let i = selection.firstIndex(of: e.id) { selection.remove(at: i) } else { selection.append(e.id) }
                    setSelection(selection)
                } else if !selection.contains(e.id) {
                    setSelection([e.id])
                }
                var originals: [UUID: Element] = [:]
                for id in selection { originals[id] = doc.element(id) }
                drag = .move(start: p, originals: originals, didCheckpoint: false)
            } else {
                if !shift { setSelection([]) }
                drag = .rubber(start: p, current: p)
            }

        case .crop:
            if let r = cropRect, r.contains(p), event.clickCount == 2 {
                applyCrop()
                return
            }
            cropRect = nil
            drag = .crop(anchor: p)

        case .counter:
            doc.checkpoint()
            var el = Element(kind: .counter, style: Settings.shared.style(for: .counter))
            let d = el.style.fontSize * 1.8
            el.rect = CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
            doc.elements.append(el)
            setSelection([el.id])
            documentChanged()
            drag = .move(start: p, originals: [el.id: el], didCheckpoint: true)

        default:
            if tool == .text, let e = doc.topElement(at: p, tolerance: 2 * onePoint), e.kind == .text {
                setSelection([e.id])
                beginTextEditing(e.id, isNew: false)
                return
            }
            guard let kind = tool.elementKind else { return }
            doc.checkpoint()
            var el = Element(kind: kind, style: Settings.shared.style(for: kind))
            el.rect = CGRect(origin: p, size: .zero)
            el.p1 = p
            el.p2 = p
            el.points = [p]
            doc.elements.append(el)
            selection = [el.id]
            drag = .create(id: el.id, anchor: p)
            documentChanged()
            delegate?.canvasSelectionChanged()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        var p = point(event)
        let shift = event.modifierFlags.contains(.shift)
        autoscroll(with: event)

        switch drag {
        case .none:
            break

        case .create(let id, let anchor):
            guard var el = doc.element(id) else { return }
            switch el.kind {
            case .line, .arrow:
                el.p2 = shift ? snap45(anchor, p) : p
            case .freehand:
                if let last = el.points.last, last.distance(to: p) > 1.5 * onePoint { el.points.append(p) }
            default:
                if shift { p = squareSnap(anchor, p) }
                el.rect = .span(anchor, p)
            }
            doc.update(el)
            documentChanged()

        case .move(let start, let originals, var did):
            let d = CGSize(width: p.x - start.x, height: p.y - start.y)
            if !did {
                guard abs(d.width) + abs(d.height) > 0 else { return }
                doc.checkpoint()
                did = true
            }
            for (_, orig) in originals {
                var e = orig
                e.move(by: d)
                doc.update(e)
            }
            drag = .move(start: start, originals: originals, didCheckpoint: did)
            documentChanged()

        case .resize(let id, let h, let orig, var did):
            if !did { doc.checkpoint(); did = true }
            var e = orig
            switch h {
            case .p1: e.p1 = shift ? snap45(orig.p2, p) : p
            case .p2: e.p2 = shift ? snap45(orig.p1, p) : p
            case .tail: e.tail = p
            case .corner(let i): e.setFrame(Element.resize(orig.frame, handle: i, to: p))
            }
            doc.update(e)
            drag = .resize(id: id, handle: h, original: orig, didCheckpoint: did)
            documentChanged()

        case .crop(let anchor):
            if shift { p = squareSnap(anchor, p) }
            cropRect = CGRect.span(anchor, p).intersection(bounds)

        case .rubber(let s, _):
            drag = .rubber(start: s, current: p)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let current = drag
        drag = .none
        switch current {
        case .create(let id, _):
            guard var el = doc.element(id) else { break }
            var tooSmall = false
            switch el.kind {
            case .text, .speechBubble:
                if el.rect.width < 12 || el.rect.height < 12 {
                    let w: CGFloat = el.kind == .text ? 220 : 180
                    let h: CGFloat = el.kind == .text ? Renderer.textHeight(" ", style: el.style, width: w) + 2 * (4 + el.style.lineWidth) : 80
                    el.rect = CGRect(x: el.rect.minX, y: el.rect.minY, width: w, height: h)
                }
                if el.kind == .speechBubble {
                    el.tail = CGPoint(x: el.rect.minX + el.rect.width * 0.2, y: el.rect.maxY + max(24, el.rect.height * 0.45))
                }
                doc.update(el)
                documentChanged()
                beginTextEditing(id, isNew: true)
                return
            case .line, .arrow:
                tooSmall = el.p1.distance(to: el.p2) < 3
            case .freehand:
                tooSmall = el.points.count < 2
            default:
                tooSmall = el.rect.width < 3 || el.rect.height < 3
            }
            if tooSmall {
                doc.remove([id])
                doc.discardLastCheckpoint()
                selection = []
                documentChanged()
            }
        case .crop:
            if let r = cropRect, r.width < 3 || r.height < 3 { cropRect = nil }
        case .rubber(let s, let c):
            let r = CGRect.span(s, c)
            if r.width > 2 || r.height > 2 {
                let hits = doc.elements.filter { $0.bounds.intersects(r) }.map(\.id)
                var sel = event.modifierFlags.contains(.shift) ? selection : []
                for id in hits where !sel.contains(id) { sel.append(id) }
                selection = sel
            }
        default:
            break
        }
        needsDisplay = true
        delegate?.canvasSelectionChanged()
    }

    // MARK: Tastatur

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        switch event.keyCode {
        case 36, 76: // Return
            if cropRect != nil { applyCrop(); return }
            if let id = selection.first, let e = doc.element(id), e.kind == .text || e.kind == .speechBubble {
                beginTextEditing(id, isNew: false)
                return
            }
        case 53: // Esc
            if cropRect != nil { cropRect = nil; return }
            if !selection.isEmpty { setSelection([]) } else { tool = .select }
            return
        case 51, 117: // Löschen
            deleteSelection()
            return
        case 123, 124, 125, 126:
            nudge(event.keyCode, step: event.modifierFlags.contains(.shift) ? 10 : 1)
            return
        default:
            break
        }
        if mods.isEmpty, let ch = event.charactersIgnoringModifiers?.lowercased().first,
           let t = Tool.allCases.first(where: { $0.shortcut == ch }) {
            tool = t
            return
        }
        super.keyDown(with: event)
    }

    private func nudge(_ keyCode: UInt16, step: CGFloat) {
        guard !selection.isEmpty else { return }
        var d = CGSize.zero
        switch keyCode {
        case 123: d.width = -step
        case 124: d.width = step
        case 125: d.height = step
        default: d.height = -step
        }
        let key = "nudge" + selection.map(\.uuidString).joined()
        if key != lastStyleKey || Date().timeIntervalSince(lastStyleTime) > 1.5 { doc.checkpoint() }
        lastStyleKey = key
        lastStyleTime = Date()
        for id in selection {
            guard var e = doc.element(id) else { continue }
            e.move(by: d)
            doc.update(e)
        }
        documentChanged()
    }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        doc.checkpoint()
        doc.remove(Set(selection))
        selection = []
        documentChanged()
        delegate?.canvasSelectionChanged()
    }

    func applyCrop() {
        guard let r = cropRect?.integral.intersection(bounds), r.width >= 1, r.height >= 1 else { return }
        doc.checkpoint()
        doc.crop(to: r)
        cropRect = nil
        tool = .select
        documentChanged()
    }

    // MARK: Reihenfolge

    func reorder(_ op: (inout [Element], Set<UUID>) -> Void) {
        guard !selection.isEmpty else { return }
        doc.checkpoint()
        op(&doc.elements, Set(selection))
        documentChanged()
    }

    // MARK: Bearbeiten-Menü

    @objc func copy(_ sender: Any?) {
        if selection.isEmpty {
            guard let img = doc.render() else { return }
            OutputManager.shared.copyToClipboard(img, scale: doc.scale)
            return
        }
        ElementClipboard.elements = doc.elements.filter { selection.contains($0.id) }
        let pb = NSPasteboard.general
        pb.clearContents()
        // Zusätzlich ein Bild der ausgewählten Objekte für andere Programme
        let sub = doc.elements.filter { selection.contains($0.id) }
        let union = sub.reduce(CGRect.null) { $0.union($1.bounds) }.integral.intersection(bounds)
        if !union.isNull, let full = doc.render(), let crop = full.cropping(to: union.scaled(doc.scale).integral) {
            let rep = NSBitmapImageRep(cgImage: crop)
            rep.size = union.size
            if let png = rep.representation(using: .png, properties: [:]) { pb.setData(png, forType: .png) }
        }
        pb.setString("Shotwerk", forType: ElementClipboard.type)
        ElementClipboard.changeCount = pb.changeCount
    }

    @objc func cut(_ sender: Any?) {
        copy(sender)
        deleteSelection()
    }

    @objc func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if pb.changeCount == ElementClipboard.changeCount, !ElementClipboard.elements.isEmpty {
            doc.checkpoint()
            var ids: [UUID] = []
            for var e in ElementClipboard.elements {
                e.id = UUID()
                e.move(by: CGSize(width: 12, height: 12))
                doc.elements.append(e)
                ids.append(e.id)
            }
            ElementClipboard.elements = ElementClipboard.elements.map { var e = $0; e.move(by: CGSize(width: 12, height: 12)); return e }
            tool = .select
            selection = ids
            documentChanged()
            delegate?.canvasSelectionChanged()
            return
        }
        if let img = NSImage(pasteboard: pb) { insertImage(img) }
    }

    @objc func duplicate(_ sender: Any?) {
        guard !selection.isEmpty else { return }
        doc.checkpoint()
        var ids: [UUID] = []
        for id in selection {
            guard var e = doc.element(id) else { continue }
            e.id = UUID()
            e.move(by: CGSize(width: 12, height: 12))
            doc.elements.append(e)
            ids.append(e.id)
        }
        selection = ids
        documentChanged()
        delegate?.canvasSelectionChanged()
    }

    @objc func delete(_ sender: Any?) { deleteSelection() }

    override func selectAll(_ sender: Any?) { selectAllElements() }

    /// Fügt ein Bild als verschiebbares Objekt ein.
    func insertImage(_ ns: NSImage) {
        guard let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        var size = ns.size
        let maxSize = CGSize(width: bounds.width * 0.9, height: bounds.height * 0.9)
        let f = min(1, maxSize.width / max(size.width, 1), maxSize.height / max(size.height, 1))
        size = CGSize(width: size.width * f, height: size.height * f)
        let visible = visibleRect
        doc.checkpoint()
        var el = Element(kind: .image, style: Settings.shared.style(for: .image))
        el.image = cg
        el.rect = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                         width: size.width, height: size.height).integral
        doc.elements.append(el)
        tool = .select
        selection = [el.id]
        documentChanged()
        delegate?.canvasSelectionChanged()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(cut(_:)), #selector(delete(_:)), #selector(duplicate(_:)):
            return !selection.isEmpty
        case #selector(paste(_:)):
            let pb = NSPasteboard.general
            return (pb.changeCount == ElementClipboard.changeCount && !ElementClipboard.elements.isEmpty)
                || NSImage.canInit(with: pb)
        case #selector(selectAll(_:)):
            return !doc.elements.isEmpty
        default:
            return true
        }
    }

    // MARK: Texteingabe

    func beginTextEditing(_ id: UUID, isNew: Bool) {
        commitTextEditing()
        guard let el = doc.element(id) else { return }
        if !isNew { doc.checkpoint() }
        editingID = id
        editingIsNew = isNew
        editingOriginalText = el.text
        editingStyleChanged = false

        let tv = NSTextView(frame: Renderer.textArea(el))
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.font = Renderer.font(for: el.style)
        tv.textColor = el.style.lineColor.nsColor
        tv.insertionPointColor = el.style.lineColor.nsColor
        tv.alignment = el.kind == .speechBubble ? .center : .left
        tv.typingAttributes = Renderer.textAttributes(el.style, centered: el.kind == .speechBubble)
        tv.string = el.text
        tv.delegate = self
        addSubview(tv)
        textView = tv
        layoutTextView()
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        selection = [id]
        composite = nil
        needsDisplay = true
        delegate?.canvasSelectionChanged()
    }

    private func layoutTextView() {
        guard let tv = textView, let id = editingID, var el = doc.element(id) else { return }
        var area = Renderer.textArea(el)
        let h = Renderer.textHeight(tv.string, style: el.style, width: area.width)
        if el.kind == .text, h > area.height {
            // Textfeld wächst mit dem Inhalt
            el.rect.size.height += h - area.height
            doc.update(el)
            area = Renderer.textArea(el)
            composite = nil
            needsDisplay = true
        }
        if el.kind == .speechBubble {
            let th = min(h, area.height)
            tv.frame = CGRect(x: area.minX, y: area.midY - th / 2, width: area.width, height: max(th, 1))
        } else {
            tv.frame = area
        }
    }

    func textDidChange(_ notification: Notification) { layoutTextView() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(cancelOperation(_:)) {
            commitTextEditing()
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    func commitTextEditing() {
        guard let tv = textView, let id = editingID else { return }
        let text = tv.string
        textView = nil
        editingID = nil
        tv.delegate = nil
        tv.removeFromSuperview()
        if var el = doc.element(id) {
            if el.kind == .text && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                doc.remove([id])
                if editingIsNew { doc.discardLastCheckpoint() }
                selection.removeAll { $0 == id }
            } else if text == editingOriginalText && !editingIsNew && !editingStyleChanged {
                doc.discardLastCheckpoint()
            } else {
                el.text = text
                doc.update(el)
            }
        }
        documentChanged()
        delegate?.canvasSelectionChanged()
    }
}
