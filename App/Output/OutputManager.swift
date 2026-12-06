import AppKit
import UniformTypeIdentifiers

/// Dateinamen aus Muster wie Greenshot: ${YYYY}-${MM}-${DD} ${hh}_${mm}_${ss}-${title}
@MainActor
enum FileNamer {
    static func name(pattern: String, title: String, date: Date, consumeCounter: Bool = true) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ v: Int?) -> String { String(format: "%02d", v ?? 0) }
        var s = pattern.isEmpty ? "${YYYY}-${MM}-${DD} ${hh}_${mm}_${ss}-${title}" : pattern
        let values: [String: String] = [
            "YYYY": String(c.year ?? 0),
            "YY": two((c.year ?? 0) % 100),
            "MM": two(c.month),
            "DD": two(c.day),
            "hh": two(c.hour),
            "mm": two(c.minute),
            "ss": two(c.second),
            "title": sanitize(title),
            "user": sanitize(NSUserName()),
        ]
        for (k, v) in values { s = s.replacingOccurrences(of: "${\(k)}", with: v) }
        if s.contains("${NUM}") {
            let n = consumeCounter ? Settings.shared.nextCounter() : UserDefaults.standard.integer(forKey: "fileCounter") + 1
            s = s.replacingOccurrences(of: "${NUM}", with: String(format: "%06d", n))
        }
        s = s.replacingOccurrences(of: ":", with: "_").trimmingCharacters(in: .whitespaces)
        // „/“ im Muster legt Unterordner an; leere Teile entfernen
        let parts = s.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != ".." }
        let joined = parts.joined(separator: "/")
        return joined.isEmpty ? "Shotwerk" : String(joined.prefix(240))
    }

    static func preview(pattern: String) -> String {
        name(pattern: pattern, title: "Safari", date: Date(), consumeCounter: false)
    }

    static func sanitize(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\\n\r\t")
        // Unsichtbare Steuerzeichen (z. B. Richtungsmarken in Fenstertiteln) entfernen
        let visible = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        return visible.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
    }

    /// Hängt „(2)“, „(3)“ … an, bis die Datei noch nicht existiert.
    static func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let dir = url.deletingLastPathComponent()
        var i = 2
        while true {
            let candidate = dir.appendingPathComponent("\(base) (\(i))").appendingPathExtension(ext)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            i += 1
        }
    }
}

enum ImageEncoder {
    static func encode(_ image: CGImage, format: ImageFormat, quality: Double, scale: CGFloat) -> Data? {
        var img = image
        if format == .jpg, let flat = flattenedOnWhite(image) { img = flat }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
        ]
        if format == .jpg || format == .heic {
            props[kCGImageDestinationLossyCompressionQuality] = quality / 100
        }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// JPEG kennt keine Transparenz → auf Weiß legen.
    static func flattenedOnWhite(_ image: CGImage) -> CGImage? {
        guard let ctx = Renderer.makeContext(width: image.width, height: image.height, colorSpace: image.colorSpace) else { return nil }
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(r)
        ctx.draw(image, in: r)
        return ctx.makeImage()
    }
}

/// Bringt das Bild an seine Ziele: Editor, Zwischenablage, Datei, Drucker, andere Apps.
@MainActor
final class OutputManager {
    static let shared = OutputManager()

    func deliver(_ c: CapturedImage, previousApp: NSRunningApplication?) {
        Sounds.playShutter()
        var dests = Settings.shared.destinations
        if dests.isEmpty { dests = [.editor] }
        if dests.contains(.picker) {
            showPicker(for: c, previousApp: previousApp)
        } else {
            run(dests, c, previousApp: previousApp)
        }
    }

    private func run(_ dests: Set<Destination>, _ c: CapturedImage, previousApp: NSRunningApplication?) {
        var savedURL: URL?
        if dests.contains(.clipboard) { copyToClipboard(c.image, scale: c.scale) }
        if dests.contains(.file) { savedURL = saveAutomatically(c) }
        if dests.contains(.fileAs) { savedURL = saveAs(c.image, scale: c.scale, title: c.title, date: c.date) ?? savedURL }
        if dests.contains(.printer) { printImage(c.image, scale: c.scale) }
        if dests.contains(.editor) {
            EditorWindowController.open(c, savedURL: savedURL)
        } else {
            previousApp?.activate()
        }
    }

    // MARK: Zielauswahl-Menü

    private func showPicker(for c: CapturedImage, previousApp: NSRunningApplication?) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        var handled = false
        func add(_ d: Destination) {
            menu.addItem(ClosureMenuItem(d.title, symbol: d.symbol) { [weak self] in
                handled = true
                self?.run([d], c, previousApp: previousApp)
            })
        }
        add(.editor)
        add(.clipboard)
        add(.file)
        add(.fileAs)
        add(.printer)
        menu.addItem(.separator())

        let openWith = NSMenuItem(title: String(localized: "Öffnen mit"), action: nil, keyEquivalent: "")
        openWith.image = NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: nil)
        openWith.submenu = openWithMenu(onChoose: { handled = true }) { [weak self] in
            self?.temporaryFile(c.image, scale: c.scale, title: c.title, date: c.date)
        }
        menu.addItem(openWith)

        if let url = temporaryFile(c.image, scale: c.scale, title: c.title, date: c.date) {
            let share = NSSharingServicePicker(items: [url]).standardShareMenuItem
            share.title = String(localized: "Teilen")
            menu.addItem(share)
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(String(localized: "Abbrechen"), symbol: "xmark") {})

        NSApp.activate()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if !handled && EditorWindowController.openEditors.isEmpty { previousApp?.activate() }
        }
    }

    /// Untermenü mit Programmen, die PNG-Bilder öffnen können.
    func openWithMenu(onChoose: @escaping () -> Void = {}, file: @escaping () -> URL?) -> NSMenu {
        let menu = NSMenu()
        let probe = FileManager.default.temporaryDirectory.appendingPathComponent("probe.png")
        var apps = NSWorkspace.shared.urlsForApplications(toOpen: .png)
        if let def = NSWorkspace.shared.urlForApplication(toOpen: probe) ?? apps.first {
            apps.removeAll { $0 == def }
            apps.insert(def, at: 0)
        }
        var seen = Set<String>()
        for appURL in apps.prefix(25) {
            let name = FileManager.default.displayName(atPath: appURL.path).replacingOccurrences(of: ".app", with: "")
            guard seen.insert(name).inserted else { continue }
            let item = ClosureMenuItem(name) {
                onChoose()
                guard let url = file() else { return }
                NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
            }
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        if menu.items.isEmpty {
            let none = NSMenuItem(title: String(localized: "Keine Programme gefunden"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        return menu
    }

    // MARK: Einzelne Ziele

    func copyToClipboard(_ image: CGImage, scale: CGFloat) {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = rep.representation(using: .png, properties: [:]) { pb.setData(png, forType: .png) }
        if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
    }

    /// Speichert mit Muster in den eingestellten Ordner.
    @discardableResult
    func saveAutomatically(_ c: CapturedImage) -> URL? {
        let s = Settings.shared
        let name = FileNamer.name(pattern: s.filenamePattern, title: c.title, date: c.date)
        let url = FileNamer.unique(s.outputFolderURL.appendingPathComponent(name).appendingPathExtension(s.imageFormat.ext))
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try write(c.image, scale: c.scale, to: url, format: s.imageFormat)
            didSave(url)
            return url
        } catch {
            Alerts.error(String(localized: "Speichern fehlgeschlagen"), "\(url.path)\n\(error.localizedDescription)")
            return nil
        }
    }

    func saveAs(_ image: CGImage, scale: CGFloat, title: String, date: Date, directory: URL? = nil, name: String? = nil) -> URL? {
        let s = Settings.shared
        var format = s.imageFormat
        let panel = NSSavePanel()
        panel.title = String(localized: "Bild speichern")
        panel.canCreateDirectories = true
        panel.directoryURL = directory ?? s.outputFolderURL
        let baseName = name ?? (FileNamer.name(pattern: s.filenamePattern, title: title, date: date) as NSString).lastPathComponent
        panel.nameFieldStringValue = baseName + "." + format.ext
        panel.allowedContentTypes = [format.utType]

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ImageFormat.allCases.map(\.label))
        popup.selectItem(at: ImageFormat.allCases.firstIndex(of: format) ?? 0)
        let target = ActionTarget { _ in
            format = ImageFormat.allCases[popup.indexOfSelectedItem]
            panel.allowedContentTypes = [format.utType]
            let stem = (panel.nameFieldStringValue as NSString).deletingPathExtension
            panel.nameFieldStringValue = stem + "." + format.ext
        }
        popup.target = target
        popup.action = #selector(ActionTarget.fire(_:))
        let label = NSTextField(labelWithString: String(localized: "Format:"))
        let accessory = NSStackView(views: [label, popup])
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        panel.accessoryView = accessory

        NSApp.activate()
        let response = withExtendedLifetime(target) { panel.runModal() }
        guard response == .OK, let url = panel.url else { return nil }
        let fmt = ImageFormat(ext: url.pathExtension) ?? format
        do {
            try write(image, scale: scale, to: url, format: fmt)
            didSave(url)
            return url
        } catch {
            Alerts.error(String(localized: "Speichern fehlgeschlagen"), error.localizedDescription)
            return nil
        }
    }

    func write(_ image: CGImage, scale: CGFloat, to url: URL, format: ImageFormat) throws {
        guard let data = ImageEncoder.encode(image, format: format, quality: Settings.shared.jpegQuality, scale: scale) else {
            throw CaptureError.failed
        }
        try data.write(to: url, options: .atomic)
    }

    func didSave(_ url: URL) {
        if Settings.shared.copyPathToClipboard {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(url.path, forType: .string)
        }
    }

    func printImage(_ image: CGImage, scale: CGFloat, window: NSWindow? = nil) {
        let size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let ns = NSImage(cgImage: image, size: size)
        let view = NSImageView(frame: NSRect(origin: .zero, size: size))
        view.image = ns
        view.imageScaling = .scaleProportionallyUpOrDown
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        info.orientation = size.width > size.height ? .landscape : .portrait
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.jobTitle = "Shotwerk"
        NSApp.activate()
        if let window {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    /// Schreibt das Bild als PNG in einen temporären Ordner (für „Öffnen mit“ und „Teilen“).
    func temporaryFile(_ image: CGImage, scale: CGFloat, title: String, date: Date) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Shotwerk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = (FileNamer.name(pattern: Settings.shared.filenamePattern, title: title, date: date, consumeCounter: false) as NSString).lastPathComponent
        let url = dir.appendingPathComponent(name).appendingPathExtension("png")
        guard let data = ImageEncoder.encode(image, format: .png, quality: 100, scale: scale) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
