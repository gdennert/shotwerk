import AppKit
import Combine
import ServiceManagement
import UniformTypeIdentifiers

/// Was nach einer Aufnahme mit dem Bild passiert (wie Greenshots „Ziele").
enum Destination: String, CaseIterable, Identifiable, Codable {
    case picker, editor, clipboard, file, fileAs, printer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .picker: return String(localized: "Ziel auswählen (Menü)")
        case .editor: return String(localized: "Im Bildeditor öffnen")
        case .clipboard: return String(localized: "In Zwischenablage kopieren")
        case .file: return String(localized: "Direkt speichern")
        case .fileAs: return String(localized: "Speichern unter…")
        case .printer: return String(localized: "Drucken…")
        }
    }

    var symbol: String {
        switch self {
        case .picker: return "list.bullet"
        case .editor: return "pencil.and.outline"
        case .clipboard: return "doc.on.clipboard"
        case .file: return "square.and.arrow.down"
        case .fileAs: return "square.and.arrow.down.on.square"
        case .printer: return "printer"
        }
    }
}

enum ImageFormat: String, CaseIterable, Identifiable, Codable {
    case png, jpg, tiff, heic

    var id: String { rawValue }
    var ext: String { rawValue }

    var label: String {
        switch self {
        case .png: return "PNG"
        case .jpg: return "JPEG"
        case .tiff: return "TIFF"
        case .heic: return "HEIC"
        }
    }

    var utType: UTType {
        switch self {
        case .png: return .png
        case .jpg: return .jpeg
        case .tiff: return .tiff
        case .heic: return .heic
        }
    }

    init?(ext: String) {
        switch ext.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpg
        case "tif", "tiff": self = .tiff
        case "heic": self = .heic
        default: return nil
        }
    }
}

enum FullscreenMode: String, CaseIterable, Identifiable {
    case mouseScreen, allScreens
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mouseScreen: return String(localized: "Bildschirm mit Mauszeiger")
        case .allScreens: return String(localized: "Alle Bildschirme")
        }
    }
}

@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()

    private let d = UserDefaults.standard

    // MARK: Tastenkürzel
    @Published var hotKeyRegion: HotKey? { didSet { storeHotKey(hotKeyRegion, "hotKeyRegion") } }
    @Published var hotKeyWindow: HotKey? { didSet { storeHotKey(hotKeyWindow, "hotKeyWindow") } }
    @Published var hotKeyFullscreen: HotKey? { didSet { storeHotKey(hotKeyFullscreen, "hotKeyFullscreen") } }
    @Published var hotKeyLastRegion: HotKey? { didSet { storeHotKey(hotKeyLastRegion, "hotKeyLastRegion") } }
    /// Namen der Kürzel, die macOS nicht registrieren konnte.
    @Published var hotKeyConflicts: [String] = []

    // MARK: Ziele & Ausgabe
    @Published var destinations: Set<Destination> { didSet { d.set(destinations.map(\.rawValue), forKey: "destinations") } }
    @Published var outputFolder: String { didSet { d.set(outputFolder, forKey: "outputFolder") } }
    @Published var filenamePattern: String { didSet { d.set(filenamePattern, forKey: "filenamePattern") } }
    @Published var imageFormat: ImageFormat { didSet { d.set(imageFormat.rawValue, forKey: "imageFormat") } }
    @Published var jpegQuality: Double { didSet { d.set(jpegQuality, forKey: "jpegQuality") } }
    @Published var copyPathToClipboard: Bool { didSet { d.set(copyPathToClipboard, forKey: "copyPathToClipboard") } }
    @Published var askToSaveOnClose: Bool { didSet { d.set(askToSaveOnClose, forKey: "askToSaveOnClose") } }

    // MARK: Aufnahme
    @Published var captureMousePointer: Bool { didSet { d.set(captureMousePointer, forKey: "captureMousePointer") } }
    @Published var windowShadow: Bool { didSet { d.set(windowShadow, forKey: "windowShadow") } }
    @Published var interactiveWindowCapture: Bool { didSet { d.set(interactiveWindowCapture, forKey: "interactiveWindowCapture") } }
    @Published var fullscreenMode: FullscreenMode { didSet { d.set(fullscreenMode.rawValue, forKey: "fullscreenMode") } }
    @Published var playSound: Bool { didSet { d.set(playSound, forKey: "playSound") } }
    @Published var showMagnifier: Bool { didSet { d.set(showMagnifier, forKey: "showMagnifier") } }

    // MARK: System
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Shotwerk: Anmeldeobjekt konnte nicht geändert werden: \(error)")
            }
        }
    }

    private var styles: [String: ElementStyle]

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "outputFolder": "~/Desktop",
            "filenamePattern": "${YYYY}-${MM}-${DD} ${hh}_${mm}_${ss}-${title}",
            "imageFormat": ImageFormat.png.rawValue,
            "jpegQuality": 85.0,
            "copyPathToClipboard": false,
            "askToSaveOnClose": true,
            "captureMousePointer": false,
            "windowShadow": true,
            "interactiveWindowCapture": false,
            "fullscreenMode": FullscreenMode.mouseScreen.rawValue,
            "playSound": true,
            "showMagnifier": true,
            "destinations": [Destination.picker.rawValue],
        ])

        hotKeyRegion = Self.loadHotKey(d, "hotKeyRegion", default: .defaultRegion)
        hotKeyWindow = Self.loadHotKey(d, "hotKeyWindow", default: .defaultWindow)
        hotKeyFullscreen = Self.loadHotKey(d, "hotKeyFullscreen", default: .defaultFullscreen)
        hotKeyLastRegion = Self.loadHotKey(d, "hotKeyLastRegion", default: .defaultLastRegion)

        destinations = Set((d.stringArray(forKey: "destinations") ?? []).compactMap(Destination.init(rawValue:)))
        outputFolder = d.string(forKey: "outputFolder") ?? "~/Desktop"
        filenamePattern = d.string(forKey: "filenamePattern") ?? ""
        imageFormat = ImageFormat(rawValue: d.string(forKey: "imageFormat") ?? "") ?? .png
        jpegQuality = d.double(forKey: "jpegQuality")
        copyPathToClipboard = d.bool(forKey: "copyPathToClipboard")
        askToSaveOnClose = d.bool(forKey: "askToSaveOnClose")
        captureMousePointer = d.bool(forKey: "captureMousePointer")
        windowShadow = d.bool(forKey: "windowShadow")
        interactiveWindowCapture = d.bool(forKey: "interactiveWindowCapture")
        fullscreenMode = FullscreenMode(rawValue: d.string(forKey: "fullscreenMode") ?? "") ?? .mouseScreen
        playSound = d.bool(forKey: "playSound")
        showMagnifier = d.bool(forKey: "showMagnifier")
        launchAtLogin = SMAppService.mainApp.status == .enabled

        if let data = d.data(forKey: "toolStyles"),
           let decoded = try? JSONDecoder().decode([String: ElementStyle].self, from: data) {
            styles = decoded
        } else {
            styles = [:]
        }
    }

    var outputFolderURL: URL {
        URL(fileURLWithPath: (outputFolder as NSString).expandingTildeInPath, isDirectory: true)
    }

    // MARK: Werkzeug-Stile (jedes Werkzeug merkt sich seine Farben, wie in Greenshot)

    func style(for kind: ElementKind) -> ElementStyle {
        styles[kind.rawValue] ?? ElementStyle.defaults(for: kind)
    }

    func setStyle(_ style: ElementStyle, for kind: ElementKind) {
        styles[kind.rawValue] = style
        if let data = try? JSONEncoder().encode(styles) { d.set(data, forKey: "toolStyles") }
    }

    func resetStyles() {
        styles = [:]
        d.removeObject(forKey: "toolStyles")
    }

    /// Fortlaufender Zähler für ${NUM} im Dateinamen.
    func nextCounter() -> Int {
        let n = d.integer(forKey: "fileCounter") + 1
        d.set(n, forKey: "fileCounter")
        return n
    }

    // MARK: Hilfen

    private func storeHotKey(_ key: HotKey?, _ name: String) {
        if let key, let data = try? JSONEncoder().encode(key) {
            d.set(data, forKey: name)
        } else {
            d.set(Data(), forKey: name) // leer = bewusst deaktiviert
        }
    }

    private static func loadHotKey(_ d: UserDefaults, _ name: String, default def: HotKey) -> HotKey? {
        guard let data = d.data(forKey: name) else { return def }
        if data.isEmpty { return nil }
        return (try? JSONDecoder().decode(HotKey.self, from: data)) ?? def
    }
}
