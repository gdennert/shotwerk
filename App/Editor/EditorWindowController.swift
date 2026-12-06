import AppKit
import UniformTypeIdentifiers

/// Hält die Zeichenfläche bei kleinen Bildern mittig.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return r }
        if r.width > doc.frame.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if r.height > doc.frame.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}

/// Werkzeugknopf mit sichtbarem Aktiv-Zustand.
private final class ToolButton: NSButton {
    var isActive = false { didSet { updateLook() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 6
        imageScaling = .scaleProportionallyDown
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 32).isActive = true
        heightAnchor.constraint(equalToConstant: 30).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateLook() {
        layer?.backgroundColor = isActive ? NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor : nil
        contentTintColor = isActive ? .controlAccentColor : .labelColor
    }
}

@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate, CanvasDelegate, NSMenuItemValidation {
    static var openEditors: [EditorWindowController] = []

    let doc: EditorDocument
    let canvas: CanvasView
    private let scrollView = NSScrollView()
    private var toolButtons: [Tool: ToolButton] = [:]
    private let statusLabel = NSTextField(labelWithString: "")
    private var undoButton: NSButton!
    private var redoButton: NSButton!

    // Eigenschaftsleiste
    private let lineLabel = NSTextField(labelWithString: String(localized: "Linie"))
    private let fillLabel = NSTextField(labelWithString: String(localized: "Füllung"))
    private let widthLabel = NSTextField(labelWithString: String(localized: "Stärke"))
    private let lineWell = NSColorWell(style: .minimal)
    private let fillWell = NSColorWell(style: .minimal)
    private let fillCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var widthPopup: NSPopUpButton!
    private var arrowPopup: NSPopUpButton!
    private var fontPopup: NSPopUpButton!
    private var sizePopup: NSPopUpButton!
    private let boldButton = NSButton()
    private let italicButton = NSButton()
    private var highlightPopup: NSPopUpButton!
    private var magnifyPopup: NSPopUpButton!
    private var obfuscatePopup: NSPopUpButton!
    private var strengthPopup: NSPopUpButton!
    private let shadowCheck = NSButton(checkboxWithTitle: String(localized: "Schatten"), target: nil, action: nil)
    private let hintLabel = NSTextField(labelWithString: "")

    private var lineGroup: NSStackView!
    private var fillGroup: NSStackView!
    private var widthGroup: NSStackView!
    private var arrowGroup: NSStackView!
    private var fontGroup: NSStackView!
    private var sizeGroup: NSStackView!
    private var highlightGroup: NSStackView!
    private var magnifyGroup: NSStackView!
    private var obfuscateGroup: NSStackView!
    private var strengthGroup: NSStackView!
    private var cropGroup: NSStackView!

    private let lineWidths: [CGFloat] = [0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 15, 20]
    private let fontSizes: [CGFloat] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 72, 96]
    private let strengths: [CGFloat] = [2, 3, 4, 5, 6, 8, 10, 12, 15, 20, 25, 30, 40]
    private let magnifications: [CGFloat] = [1.5, 2, 3, 4]
    private let fontFamilies = NSFontManager.shared.availableFontFamilies.sorted()

    // MARK: Öffnen

    static func open(_ c: CapturedImage, savedURL: URL? = nil) {
        let doc = EditorDocument(capture: c)
        doc.fileURL = savedURL
        doc.isDirty = savedURL == nil
        let wc = EditorWindowController(doc: doc)
        openEditors.append(wc)
        NSApp.setActivationPolicy(.regular)
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    static func openFromClipboard() {
        guard let img = NSImage(pasteboard: .general),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            Alerts.error(String(localized: "Kein Bild in der Zwischenablage"), String(localized: "Kopiere zuerst ein Bild, z. B. mit ⌘C in einem anderen Programm."))
            return
        }
        let raw = CGFloat(cg.width) / max(img.size.width, 1)
        open(CapturedImage(image: cg, scale: max(1, (raw * 2).rounded() / 2), title: String(localized: "Zwischenablage")))
    }

    static func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { openFile(url) }
    }

    static func openFile(_ url: URL) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            Alerts.error(String(localized: "Bild konnte nicht geöffnet werden"), url.path)
            return
        }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = (props?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        let scale = max(1, (CGFloat(dpi) / 72 * 2).rounded() / 2)
        let title = url.deletingPathExtension().lastPathComponent
        let editable = ImageFormat(ext: url.pathExtension) != nil
        open(CapturedImage(image: cg, scale: scale, title: title), savedURL: editable ? url : nil)
    }

    // MARK: Aufbau

    init(doc: EditorDocument) {
        self.doc = doc
        self.canvas = CanvasView(doc: doc)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 640, height: 380)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.delegate = self
        canvas.delegate = self
        NSColorPanel.shared.showsAlpha = true
        buildUI()
        sizeWindowToImage()
        updateTitle()
        refreshAll()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // Werkzeugleiste links
        let tools = NSStackView()
        tools.orientation = .vertical
        tools.spacing = 2
        tools.edgeInsets = NSEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        for t in Tool.allCases {
            let b = ToolButton(frame: .zero)
            b.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title)
            b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            b.target = self
            b.action = #selector(toolClicked(_:))
            b.identifier = NSUserInterfaceItemIdentifier(t.rawValue)
            let key = t.shortcut.map { " (\(String($0).uppercased()))" } ?? " (Esc)"
            b.toolTip = t.title + key
            tools.addArrangedSubview(b)
            toolButtons[t] = b
            if t == .select || t == .freehand || t == .counter { tools.addArrangedSubview(separator(vertical: false)) }
        }
        tools.addArrangedSubview(separator(vertical: false))
        let insert = ToolButton(frame: .zero)
        insert.image = NSImage(systemSymbolName: "photo.badge.plus", accessibilityDescription: String(localized: "Bild einfügen"))
        insert.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        insert.toolTip = String(localized: "Bild aus Datei einfügen")
        insert.target = self
        insert.action = #selector(insertImageFromFile(_:))
        tools.addArrangedSubview(insert)
        let trash = ToolButton(frame: .zero)
        trash.image = NSImage(systemSymbolName: "trash", accessibilityDescription: String(localized: "Löschen"))
        trash.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        trash.toolTip = String(localized: "Ausgewählte Objekte löschen (⌫)")
        trash.target = self
        trash.action = #selector(deleteSelected(_:))
        tools.addArrangedSubview(trash)

        // Aktionsleiste oben
        undoButton = actionButton("arrow.uturn.backward", String(localized: "Rückgängig (⌘Z)"), #selector(editorUndo(_:)))
        redoButton = actionButton("arrow.uturn.forward", String(localized: "Wiederholen (⇧⌘Z)"), #selector(editorRedo(_:)))
        let openWith = actionButton("arrow.up.forward.app", String(localized: "Öffnen mit …"), #selector(showOpenWithMenu(_:)))
        let share = actionButton("square.and.arrow.up", String(localized: "Teilen …"), #selector(share(_:)))
        let effects = actionButton("wand.and.stars", String(localized: "Effekte"), #selector(showEffectsMenu(_:)))
        let actions = NSStackView(views: [
            actionButton("square.and.arrow.down", String(localized: "Speichern (⌘S)"), #selector(saveImage(_:))),
            actionButton("square.and.arrow.down.on.square", String(localized: "Speichern unter … (⇧⌘S)"), #selector(saveImageAs(_:))),
            actionButton("doc.on.clipboard", String(localized: "Bild in Zwischenablage kopieren (⇧⌘C)"), #selector(copyImage(_:))),
            actionButton("printer", String(localized: "Drucken … (⌘P)"), #selector(printImage(_:))),
            openWith, share,
            separator(vertical: true),
            undoButton, redoButton,
            separator(vertical: true),
            effects,
            separator(vertical: true),
            actionButton("minus.magnifyingglass", String(localized: "Verkleinern (⌘-)"), #selector(zoomOut(_:))),
            actionButton("1.magnifyingglass", String(localized: "Originalgröße (⌘0)"), #selector(zoomActual(_:))),
            actionButton("plus.magnifyingglass", String(localized: "Vergrößern (⌘+)"), #selector(zoomIn(_:))),
            actionButton("arrow.up.left.and.arrow.down.right", String(localized: "Einpassen (⌘9)"), #selector(zoomFit(_:))),
        ])
        actions.spacing = 4

        let props = makePropertyBar()
        let top = NSStackView(views: [actions, props])
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 6
        top.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        top.setHuggingPriority(.required, for: .vertical)
        tools.setHuggingPriority(.required, for: .vertical)
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        // Zeichenfläche
        scrollView.contentView = CenteringClipView()
        scrollView.documentView = canvas
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.05
        scrollView.maxMagnification = 16
        scrollView.backgroundColor = .underPageBackgroundColor
        scrollView.drawsBackground = true
        NotificationCenter.default.addObserver(self, selector: #selector(magnificationChanged),
                                               name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView)

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail

        let topLine = separator(vertical: false)
        let sideLine = separator(vertical: true)
        let bottomLine = separator(vertical: false)
        for v in [top, topLine, tools, sideLine, scrollView, bottomLine, statusLabel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            top.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor),

            topLine.topAnchor.constraint(equalTo: top.bottomAnchor),
            topLine.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: content.trailingAnchor),

            tools.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            tools.leadingAnchor.constraint(equalTo: content.leadingAnchor),

            sideLine.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            sideLine.bottomAnchor.constraint(equalTo: bottomLine.topAnchor),
            sideLine.leadingAnchor.constraint(equalTo: tools.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: sideLine.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomLine.topAnchor),

            bottomLine.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottomLine.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -4),

            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -5),
        ])
    }

    private final class Line: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor.separatorColor.setFill()
            bounds.fill()
        }
    }

    private func separator(vertical: Bool) -> NSView {
        let b = Line()
        b.translatesAutoresizingMaskIntoConstraints = false
        if vertical {
            b.widthAnchor.constraint(equalToConstant: 1).isActive = true
        } else {
            b.heightAnchor.constraint(equalToConstant: 1).isActive = true
        }
        return b
    }

    private func actionButton(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage()
        let b = NSButton(image: img, target: self, action: action)
        b.bezelStyle = .toolbar
        b.toolTip = tip
        b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        return b
    }

    private func popup(_ titles: [String], _ action: Selector) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.addItems(withTitles: titles)
        p.target = self
        p.action = action
        p.controlSize = .small
        p.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        return p
    }

    private func group(_ views: NSView...) -> NSStackView {
        let s = NSStackView(views: views)
        s.spacing = 4
        for case let label as NSTextField in views where !label.isEditable {
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
        }
        return s
    }

    private func makePropertyBar() -> NSStackView {
        for well in [lineWell, fillWell] {
            well.target = self
            well.translatesAutoresizingMaskIntoConstraints = false
            well.widthAnchor.constraint(equalToConstant: 38).isActive = true
            well.heightAnchor.constraint(equalToConstant: 20).isActive = true
        }
        lineWell.action = #selector(lineColorChanged(_:))
        fillWell.action = #selector(fillColorChanged(_:))
        fillCheck.target = self
        fillCheck.action = #selector(fillToggled(_:))
        fillCheck.toolTip = String(localized: "Füllung an/aus")

        widthPopup = popup(lineWidths.map { "\(Int($0)) px" }, #selector(widthChanged(_:)))
        arrowPopup = popup(ArrowHeads.allCases.map(\.title), #selector(arrowChanged(_:)))
        fontPopup = popup(fontFamilies, #selector(fontChanged(_:)))
        fontPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
        sizePopup = popup(fontSizes.map { "\(Int($0)) pt" }, #selector(fontSizeChanged(_:)))
        highlightPopup = popup(HighlightMode.allCases.map(\.title), #selector(highlightModeChanged(_:)))
        magnifyPopup = popup(magnifications.map { $0 == 1.5 ? String(localized: "1,5×") : "\(Int($0))×" }, #selector(magnificationPopupChanged(_:)))
        obfuscatePopup = popup(ObfuscateMode.allCases.map(\.title), #selector(obfuscateModeChanged(_:)))
        strengthPopup = popup(strengths.map { "\(Int($0))" }, #selector(strengthChanged(_:)))

        for (b, symbol, tip) in [(boldButton, "bold", String(localized: "Fett")), (italicButton, "italic", String(localized: "Kursiv"))] {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
            b.setButtonType(.pushOnPushOff)
            b.bezelStyle = .toolbar
            b.controlSize = .small
            b.toolTip = tip
            b.target = self
            b.action = #selector(fontStyleChanged(_:))
        }
        shadowCheck.target = self
        shadowCheck.action = #selector(shadowChanged(_:))
        shadowCheck.controlSize = .small
        shadowCheck.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let cropApply = NSButton(title: String(localized: "Zuschneiden"), target: self, action: #selector(applyCrop(_:)))
        cropApply.controlSize = .small
        cropApply.keyEquivalent = ""
        let cropCancel = NSButton(title: String(localized: "Abbrechen"), target: self, action: #selector(cancelCrop(_:)))
        cropCancel.controlSize = .small

        lineGroup = group(lineLabel, lineWell)
        fillGroup = group(fillLabel, fillCheck, fillWell)
        widthGroup = group(widthLabel, widthPopup)
        arrowGroup = group(NSTextField(labelWithString: String(localized: "Pfeilspitzen")), arrowPopup)
        fontGroup = group(NSTextField(labelWithString: String(localized: "Schrift")), fontPopup, boldButton, italicButton)
        sizeGroup = group(NSTextField(labelWithString: String(localized: "Größe")), sizePopup)
        highlightGroup = group(NSTextField(labelWithString: String(localized: "Art")), highlightPopup)
        magnifyGroup = group(NSTextField(labelWithString: String(localized: "Faktor")), magnifyPopup)
        obfuscateGroup = group(NSTextField(labelWithString: String(localized: "Art")), obfuscatePopup)
        strengthGroup = group(NSTextField(labelWithString: String(localized: "Stärke")), strengthPopup)
        cropGroup = group(cropApply, cropCancel)

        hintLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hintLabel.textColor = .tertiaryLabelColor
        hintLabel.lineBreakMode = .byTruncatingTail

        let bar = NSStackView(views: [lineGroup, fillGroup, widthGroup, arrowGroup, fontGroup, sizeGroup,
                                      highlightGroup, magnifyGroup, obfuscateGroup, strengthGroup, shadowCheck,
                                      cropGroup, hintLabel])
        bar.spacing = 14
        bar.alignment = .centerY
        bar.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return bar
    }

    private func sizeWindowToImage() {
        guard let window else { return }
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let img = doc.canvasSize
        let chrome = CGSize(width: 64, height: 120)
        let w = min(max(img.width + chrome.width + 24, 820), visible.width * 0.92)
        let h = min(max(img.height + chrome.height + 24, 520), visible.height * 0.92)
        window.setContentSize(NSSize(width: w, height: h))
        window.center()
        window.contentView?.layoutSubtreeIfNeeded()
        let avail = scrollView.contentSize
        if img.width > avail.width || img.height > avail.height {
            scrollView.magnification = max(0.05, min(avail.width / img.width, avail.height / img.height) * 0.98)
        }
    }

    // MARK: Anzeige aktualisieren

    private func refreshAll() {
        refreshTools()
        refreshProperties()
        refreshStatus()
    }

    private func refreshTools() {
        for (t, b) in toolButtons { b.isActive = t == canvas.tool }
        undoButton.isEnabled = doc.canUndo
        redoButton.isEnabled = doc.canRedo
    }

    private func refreshProperties() {
        let all: [NSView] = [lineGroup, fillGroup, widthGroup, arrowGroup, fontGroup, sizeGroup, highlightGroup,
                             magnifyGroup, obfuscateGroup, strengthGroup, shadowCheck, cropGroup]
        for v in all { v.isHidden = true }
        hintLabel.stringValue = canvas.tool.hint
        if canvas.tool == .crop {
            cropGroup.isHidden = canvas.cropRect == nil
            return
        }
        guard let (kind, s) = canvas.styleContext else { return }

        lineWell.color = s.lineColor.nsColor
        fillWell.color = s.fillColor.withAlpha(s.fillColor.isVisible ? s.fillColor.a : 1).nsColor
        fillCheck.state = s.fillColor.isVisible ? .on : .off
        widthPopup.selectItem(at: nearest(lineWidths, s.lineWidth))
        arrowPopup.selectItem(at: ArrowHeads.allCases.firstIndex(of: s.arrowHeads) ?? 0)
        if let i = fontFamilies.firstIndex(of: s.fontName) { fontPopup.selectItem(at: i) }
        sizePopup.selectItem(at: nearest(fontSizes, s.fontSize))
        boldButton.state = s.bold ? .on : .off
        italicButton.state = s.italic ? .on : .off
        highlightPopup.selectItem(at: HighlightMode.allCases.firstIndex(of: s.highlightMode) ?? 0)
        magnifyPopup.selectItem(at: nearest(magnifications, s.magnification))
        obfuscatePopup.selectItem(at: ObfuscateMode.allCases.firstIndex(of: s.obfuscateMode) ?? 0)
        strengthPopup.selectItem(at: nearest(strengths, s.strength))
        shadowCheck.state = s.shadow ? .on : .off

        lineLabel.stringValue = String(localized: "Linie")
        fillLabel.stringValue = String(localized: "Füllung")
        widthLabel.stringValue = String(localized: "Stärke")
        var show: [NSView] = []
        switch kind {
        case .rectangle, .ellipse:
            show = [lineGroup, fillGroup, widthGroup, shadowCheck]
        case .line, .freehand:
            show = [lineGroup, widthGroup, shadowCheck]
        case .arrow:
            show = [lineGroup, widthGroup, arrowGroup, shadowCheck]
        case .text:
            lineLabel.stringValue = String(localized: "Text")
            fillLabel.stringValue = String(localized: "Hintergrund")
            widthLabel.stringValue = String(localized: "Rahmen")
            show = [lineGroup, fillGroup, widthGroup, fontGroup, sizeGroup, shadowCheck]
        case .speechBubble:
            lineLabel.stringValue = String(localized: "Rahmen & Text")
            widthLabel.stringValue = String(localized: "Rahmen")
            show = [lineGroup, fillGroup, widthGroup, fontGroup, sizeGroup, shadowCheck]
        case .counter:
            lineLabel.stringValue = String(localized: "Ziffer")
            fillLabel.stringValue = String(localized: "Kreis")
            show = [lineGroup, fillGroup, sizeGroup, shadowCheck]
        case .highlight:
            show = [highlightGroup]
            if s.highlightMode == .text { fillLabel.stringValue = String(localized: "Farbe"); show.append(fillGroup) }
            if s.highlightMode == .magnify { show.append(magnifyGroup) }
        case .obfuscate:
            show = [obfuscateGroup, strengthGroup]
        case .image:
            show = [shadowCheck]
        }
        for v in show { v.isHidden = false }
        fillCheck.isHidden = kind == .highlight || kind == .counter
    }

    private func nearest(_ values: [CGFloat], _ v: CGFloat) -> Int {
        values.indices.min { abs(values[$0] - v) < abs(values[$1] - v) } ?? 0
    }

    private func refreshStatus() {
        let mag = Int((scrollView.magnification * 100).rounded())
        var parts = ["\(doc.base.width) × \(doc.base.height) px", String(localized: "Zoom \(mag) %")]
        if !canvas.selection.isEmpty { parts.append(String(localized: "\(canvas.selection.count) ausgewählt")) }
        if let url = doc.fileURL { parts.append(url.path) }
        statusLabel.stringValue = parts.joined(separator: "   ·   ")
    }

    private func updateTitle() {
        guard let window else { return }
        if let url = doc.fileURL {
            window.title = url.lastPathComponent
            window.representedURL = url
        } else {
            window.title = "Shotwerk – \(doc.title)"
            window.representedURL = nil
        }
        window.isDocumentEdited = doc.isDirty
    }

    private func flash(_ text: String) {
        statusLabel.stringValue = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.refreshStatus() }
    }

    // MARK: CanvasDelegate

    func canvasSelectionChanged() {
        refreshProperties()
        refreshStatus()
    }

    func canvasDocumentChanged() {
        refreshTools()
        refreshStatus()
        updateTitle()
        if canvas.tool == .crop { cropGroup.isHidden = canvas.cropRect == nil }
    }

    func canvasToolChanged() {
        refreshTools()
        refreshProperties()
    }

    // MARK: Werkzeuge & Eigenschaften

    @objc private func toolClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let t = Tool(rawValue: id) else { return }
        canvas.tool = t
        window?.makeFirstResponder(canvas)
        refreshAll()
    }

    @objc private func lineColorChanged(_ sender: NSColorWell) {
        let c = RGBA(sender.color)
        canvas.applyStyle(key: "line") { $0.lineColor = c }
    }

    @objc private func fillColorChanged(_ sender: NSColorWell) {
        let c = RGBA(sender.color)
        canvas.applyStyle(key: "fill") { $0.fillColor = c.a < 0.01 ? c.withAlpha(1) : c }
        fillCheck.state = .on
    }

    @objc private func fillToggled(_ sender: NSButton) {
        let on = sender.state == .on
        let c = RGBA(fillWell.color)
        canvas.applyStyle(key: "fillToggle") { $0.fillColor = on ? (c.a < 0.01 ? c.withAlpha(1) : c) : c.withAlpha(0) }
    }

    @objc private func widthChanged(_ sender: NSPopUpButton) {
        let w = lineWidths[sender.indexOfSelectedItem]
        canvas.applyStyle(key: "width") { $0.lineWidth = w }
    }

    @objc private func arrowChanged(_ sender: NSPopUpButton) {
        let a = ArrowHeads.allCases[sender.indexOfSelectedItem]
        canvas.applyStyle(key: "arrow") { $0.arrowHeads = a }
    }

    @objc private func fontChanged(_ sender: NSPopUpButton) {
        let f = fontFamilies[sender.indexOfSelectedItem]
        canvas.applyStyle(key: "font") { $0.fontName = f }
    }

    @objc private func fontSizeChanged(_ sender: NSPopUpButton) {
        let s = fontSizes[sender.indexOfSelectedItem]
        canvas.applyStyle(key: "fontSize") { $0.fontSize = s }
    }

    @objc private func fontStyleChanged(_ sender: NSButton) {
        let bold = boldButton.state == .on, italic = italicButton.state == .on
        canvas.applyStyle(key: "fontStyle") { $0.bold = bold; $0.italic = italic }
    }

    @objc private func highlightModeChanged(_ sender: NSPopUpButton) {
        let m = HighlightMode.allCases[sender.indexOfSelectedItem]
        canvas.applyStyle(key: "highlight") { $0.highlightMode = m }
        refreshProperties()
    }

    @objc private func magnificationPopupChanged(_ sender: NSPopUpButton) {
        let m = magnifications[sender.indexOfSelectedItem]
        canvas.applyStyle(key: "magnify") { $0.magnification = m }
    }

    @objc private func obfuscateModeChanged(_ sender: NSPopUpButton) {
        let m = ObfuscateMode.allCases[sender.indexOfSelectedItem]
        canvas.applyStyle(key: "obfuscate") { $0.obfuscateMode = m }
    }

    @objc private func strengthChanged(_ sender: NSPopUpButton) {
        let s = strengths[sender.indexOfSelectedItem]
        canvas.applyStyle(key: "strength") { $0.strength = s }
    }

    @objc private func shadowChanged(_ sender: NSButton) {
        let on = sender.state == .on
        canvas.applyStyle(key: "shadow") { $0.shadow = on }
    }

    @objc private func applyCrop(_ sender: Any?) { canvas.applyCrop() }
    @objc private func cancelCrop(_ sender: Any?) { canvas.cropRect = nil; canvas.tool = .select }
    @objc private func deleteSelected(_ sender: Any?) { canvas.deleteSelection() }

    // MARK: Ablage

    private var flattened: CGImage? {
        canvas.commitTextEditing()
        return doc.render()
    }

    @objc func saveImage(_ sender: Any?) {
        guard let img = flattened else { return }
        if let url = doc.fileURL, let fmt = ImageFormat(ext: url.pathExtension) {
            do {
                try OutputManager.shared.write(img, scale: doc.scale, to: url, format: fmt)
                OutputManager.shared.didSave(url)
                didSave(url)
            } catch {
                Alerts.error(String(localized: "Speichern fehlgeschlagen"), error.localizedDescription)
            }
            return
        }
        if let url = OutputManager.shared.saveAutomatically(CapturedImage(image: img, scale: doc.scale, title: doc.title, date: doc.date)) {
            didSave(url)
        }
    }

    @objc func saveImageAs(_ sender: Any?) {
        guard let img = flattened else { return }
        let dir = doc.fileURL?.deletingLastPathComponent()
        let name = doc.fileURL?.deletingPathExtension().lastPathComponent
        if let url = OutputManager.shared.saveAs(img, scale: doc.scale, title: doc.title, date: doc.date, directory: dir, name: name) {
            didSave(url)
        }
    }

    private func didSave(_ url: URL) {
        doc.fileURL = url
        doc.isDirty = false
        updateTitle()
        flash(String(localized: "Gespeichert: \(url.path)"))
    }

    @objc func copyImage(_ sender: Any?) {
        guard let img = flattened else { return }
        OutputManager.shared.copyToClipboard(img, scale: doc.scale)
        flash(String(localized: "Bild in die Zwischenablage kopiert"))
    }

    @objc func printImage(_ sender: Any?) {
        guard let img = flattened else { return }
        OutputManager.shared.printImage(img, scale: doc.scale, window: window)
    }

    @objc private func showOpenWithMenu(_ sender: NSButton) {
        let menu = OutputManager.shared.openWithMenu { [weak self] in
            guard let self, let img = self.flattened else { return nil }
            return OutputManager.shared.temporaryFile(img, scale: self.doc.scale, title: self.doc.title, date: self.doc.date)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func share(_ sender: NSButton) {
        guard let img = flattened,
              let url = OutputManager.shared.temporaryFile(img, scale: doc.scale, title: doc.title, date: doc.date) else { return }
        NSSharingServicePicker(items: [url]).show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    @objc func insertImageFromFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let url = panel.url, let img = NSImage(contentsOf: url) else { return }
            self?.canvas.insertImage(img)
        }
    }

    // MARK: Bearbeiten

    @objc func editorUndo(_ sender: Any?) {
        canvas.commitTextEditing()
        doc.undo()
        canvas.cropRect = nil
        canvas.documentChanged()
        refreshProperties()
    }

    @objc func editorRedo(_ sender: Any?) {
        canvas.commitTextEditing()
        doc.redo()
        canvas.documentChanged()
        refreshProperties()
    }

    @objc func bringForward(_ sender: Any?) {
        canvas.reorder { els, ids in
            for i in stride(from: els.count - 2, through: 0, by: -1) where ids.contains(els[i].id) && !ids.contains(els[i + 1].id) {
                els.swapAt(i, i + 1)
            }
        }
    }

    @objc func sendBackward(_ sender: Any?) {
        canvas.reorder { els, ids in
            for i in 1..<max(els.count, 1) where ids.contains(els[i].id) && !ids.contains(els[i - 1].id) {
                els.swapAt(i, i - 1)
            }
        }
    }

    @objc func bringToFront(_ sender: Any?) {
        canvas.reorder { els, ids in
            let sel = els.filter { ids.contains($0.id) }
            els.removeAll { ids.contains($0.id) }
            els.append(contentsOf: sel)
        }
    }

    @objc func sendToBack(_ sender: Any?) {
        canvas.reorder { els, ids in
            let sel = els.filter { ids.contains($0.id) }
            els.removeAll { ids.contains($0.id) }
            els.insert(contentsOf: sel, at: 0)
        }
    }

    // MARK: Effekte

    static func effectsMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "Effekte"))
        m.addItem(withTitle: String(localized: "Schlagschatten"), action: #selector(effectDropShadow(_:)), keyEquivalent: "")
        m.addItem(withTitle: String(localized: "Abgerissene Kanten"), action: #selector(effectTornEdges(_:)), keyEquivalent: "")
        m.addItem(withTitle: String(localized: "Rahmen"), action: #selector(effectBorder(_:)), keyEquivalent: "")
        m.addItem(withTitle: String(localized: "Graustufen"), action: #selector(effectGrayscale(_:)), keyEquivalent: "")
        m.addItem(withTitle: String(localized: "Farben umkehren"), action: #selector(effectInvert(_:)), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: String(localized: "Nach links drehen"), action: #selector(effectRotateLeft(_:)), keyEquivalent: "l")
        m.addItem(withTitle: String(localized: "Nach rechts drehen"), action: #selector(effectRotateRight(_:)), keyEquivalent: "r")
        m.addItem(withTitle: String(localized: "Größe ändern …"), action: #selector(effectResize(_:)), keyEquivalent: "")
        m.addItem(withTitle: String(localized: "Automatisch zuschneiden"), action: #selector(effectAutoCrop(_:)), keyEquivalent: "")
        return m
    }

    @objc private func showEffectsMenu(_ sender: NSButton) {
        let menu = Self.effectsMenu()
        for item in menu.items { item.target = self }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    private func effect(_ name: String, _ f: @escaping (CGImage, CGFloat) -> CGImage?) {
        canvas.commitTextEditing()
        canvas.setSelection([])
        doc.applyEffect(f)
        canvas.documentChanged()
        flash(name)
    }

    @objc func effectDropShadow(_ sender: Any?) { effect(String(localized: "Schlagschatten")) { Effects.dropShadow($0, scale: $1) } }
    @objc func effectTornEdges(_ sender: Any?) { effect(String(localized: "Abgerissene Kanten")) { Effects.tornEdges($0, scale: $1) } }
    @objc func effectBorder(_ sender: Any?) {
        let color = Settings.shared.style(for: .rectangle).lineColor.cgColor
        effect(String(localized: "Rahmen")) { Effects.border($0, scale: $1, color: color) }
    }
    @objc func effectGrayscale(_ sender: Any?) { effect(String(localized: "Graustufen")) { img, _ in Effects.grayscale(img) } }
    @objc func effectInvert(_ sender: Any?) { effect(String(localized: "Farben umgekehrt")) { img, _ in Effects.invert(img) } }
    @objc func effectRotateLeft(_ sender: Any?) { effect(String(localized: "Nach links gedreht")) { img, _ in Effects.rotate(img, clockwise: false) } }
    @objc func effectRotateRight(_ sender: Any?) { effect(String(localized: "Nach rechts gedreht")) { img, _ in Effects.rotate(img, clockwise: true) } }
    @objc func effectAutoCrop(_ sender: Any?) { effect(String(localized: "Automatisch zugeschnitten")) { img, _ in Effects.autoCrop(img) } }

    @objc func effectResize(_ sender: Any?) {
        let a = NSAlert()
        a.messageText = String(localized: "Größe ändern")
        a.informativeText = String(localized: "Aktuell \(doc.base.width) × \(doc.base.height) px. Neue Größe in Prozent:")
        let field = NSTextField(string: "50")
        field.frame = NSRect(x: 0, y: 0, width: 80, height: 24)
        a.accessoryView = field
        a.addButton(withTitle: String(localized: "Ändern"))
        a.addButton(withTitle: String(localized: "Abbrechen"))
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let value = Double(field.stringValue.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespaces)) ?? 0
        guard value > 0, value <= 1000 else { NSSound.beep(); return }
        let f = CGFloat(value / 100)
        effect(String(localized: "Größe geändert")) { img, _ in Effects.resize(img, factor: f) }
    }

    // MARK: Zoom

    @objc private func magnificationChanged() {
        canvas.needsDisplay = true
        refreshStatus()
    }

    private func setZoom(_ m: CGFloat) {
        let center = CGPoint(x: canvas.visibleRect.midX, y: canvas.visibleRect.midY)
        scrollView.setMagnification(min(max(m, scrollView.minMagnification), scrollView.maxMagnification), centeredAt: center)
        magnificationChanged()
    }

    @objc func zoomIn(_ sender: Any?) { setZoom(scrollView.magnification * 1.25) }
    @objc func zoomOut(_ sender: Any?) { setZoom(scrollView.magnification / 1.25) }
    @objc func zoomActual(_ sender: Any?) { setZoom(1) }
    @objc func zoomFit(_ sender: Any?) {
        let avail = scrollView.contentView.frame.size
        let img = doc.canvasSize
        setZoom(min(avail.width / img.width, avail.height / img.height) * 0.98)
    }

    // MARK: Menüs

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(editorUndo(_:)): return doc.canUndo
        case #selector(editorRedo(_:)): return doc.canRedo
        case #selector(bringForward(_:)), #selector(sendBackward(_:)), #selector(bringToFront(_:)), #selector(sendToBack(_:)):
            return !canvas.selection.isEmpty
        default: return true
        }
    }

    // MARK: Fenster

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.commitTextEditing()
        guard Settings.shared.askToSaveOnClose, doc.isDirty else { return true }
        let a = NSAlert()
        a.messageText = String(localized: "Möchtest du den Screenshot speichern?")
        a.informativeText = String(localized: "Das Bild wurde noch nicht gespeichert. Diese Rückfrage lässt sich in den Einstellungen abschalten.")
        a.addButton(withTitle: String(localized: "Speichern"))
        a.addButton(withTitle: String(localized: "Abbrechen"))
        a.addButton(withTitle: String(localized: "Nicht speichern"))
        switch a.runModal() {
        case .alertFirstButtonReturn:
            saveImage(nil)
            return !doc.isDirty
        case .alertSecondButtonReturn:
            return false
        default:
            return true
        }
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        Self.openEditors.removeAll { $0 === self }
        if Self.openEditors.isEmpty {
            DispatchQueue.main.async {
                if Self.openEditors.isEmpty { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }
}
