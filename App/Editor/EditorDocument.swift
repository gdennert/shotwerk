import AppKit

/// Bild + Objekte eines Editorfensters, mit Rückgängig/Wiederholen.
@MainActor
final class EditorDocument {
    private struct State {
        var base: CGImage
        var scale: CGFloat
        var elements: [Element]
    }

    var base: CGImage
    var scale: CGFloat
    var elements: [Element] = []
    var title: String
    var date: Date
    var fileURL: URL?
    /// Noch nicht gespeichert (für die Rückfrage beim Schließen).
    var isDirty = true

    private var undoStack: [State] = []
    private var redoStack: [State] = []

    init(capture: CapturedImage) {
        base = capture.image
        scale = capture.scale
        title = capture.title
        date = capture.date
    }

    var canvasSize: CGSize { CGSize(width: CGFloat(base.width) / scale, height: CGFloat(base.height) / scale) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private var state: State { State(base: base, scale: scale, elements: elements) }

    private func restore(_ s: State) {
        base = s.base
        scale = s.scale
        elements = s.elements
    }

    /// Vor jeder Änderung aufrufen.
    func checkpoint() {
        undoStack.append(state)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
        isDirty = true
    }

    /// Letzten Sicherungspunkt verwerfen (z. B. wenn ein Objekt doch nicht angelegt wurde).
    func discardLastCheckpoint() { _ = undoStack.popLast() }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(state)
        restore(s)
        isDirty = true
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(state)
        restore(s)
        isDirty = true
    }

    // MARK: Objekte

    func index(of id: UUID) -> Int? { elements.firstIndex { $0.id == id } }
    func element(_ id: UUID) -> Element? { index(of: id).map { elements[$0] } }

    func update(_ e: Element) {
        if let i = index(of: e.id) { elements[i] = e }
    }

    func remove(_ ids: Set<UUID>) { elements.removeAll { ids.contains($0.id) } }

    func topElement(at p: CGPoint, tolerance: CGFloat) -> Element? {
        elements.reversed().first { $0.hitTest(p, tolerance: tolerance) }
    }

    // MARK: Bild

    func render(skipTextFor: UUID? = nil) -> CGImage? {
        Renderer.render(base: base, scale: scale, elements: elements, skipTextFor: skipTextFor)
    }

    /// Objekte fest ins Bild einrechnen.
    func flatten() {
        guard !elements.isEmpty, let img = render() else { return }
        base = img
        elements = []
    }

    func crop(to r: CGRect) {
        let pr = r.scaled(scale).integral.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        guard !pr.isNull, let img = base.cropping(to: pr) else { return }
        base = img
        let d = CGSize(width: -pr.minX / scale, height: -pr.minY / scale)
        elements = elements.map { var e = $0; e.move(by: d); return e }
    }

    /// Effekt auf das ganze Bild (Objekte werden vorher eingerechnet).
    func applyEffect(_ effect: (CGImage, CGFloat) -> CGImage?) {
        checkpoint()
        flatten()
        if let out = effect(base, scale) { base = out } else { discardLastCheckpoint() }
    }
}
