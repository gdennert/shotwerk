import AppKit
import ScreenCaptureKit

/// Eingefrorenes Bild eines Bildschirms.
struct DisplayShot {
    let displayID: CGDirectDisplayID
    /// Rahmen in globalen AppKit-Koordinaten (Punkte, Ursprung unten links).
    let frame: CGRect
    let scale: CGFloat
    let image: CGImage
}

/// Ein Fenster, das in der Auswahl angeboten wird.
struct WindowCandidate {
    let window: SCWindow
    /// Rahmen in globalen AppKit-Koordinaten.
    let frame: CGRect
    let title: String
    let appName: String
}

/// Zustand des Desktops zum Zeitpunkt der Aufnahme.
struct DesktopSnapshot {
    let displays: [DisplayShot]
    /// Fenster von vorne nach hinten.
    let windows: [WindowCandidate]
    let frontAppName: String

    var union: CGRect { displays.reduce(CGRect.null) { $0.union($1.frame) } }

    func scale(for region: CGRect) -> CGFloat {
        displays.filter { $0.frame.intersects(region) }.map(\.scale).max() ?? 2
    }

    func display(containing p: CGPoint) -> DisplayShot? {
        displays.first { $0.frame.contains(p) } ?? displays.first
    }
}

enum CaptureError: LocalizedError {
    case noDisplay
    case noWindow
    case failed

    var errorDescription: String? {
        switch self {
        case .noDisplay: return String(localized: "Es wurde kein Bildschirm gefunden.")
        case .noWindow: return String(localized: "Es wurde kein passendes Fenster gefunden.")
        case .failed: return String(localized: "Das Bild konnte nicht erstellt werden.")
        }
    }
}

@MainActor
enum ScreenCapturer {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Höhe des Hauptbildschirms – Bezug für die Umrechnung CG (oben links) ↔ AppKit (unten links).
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func toAppKit(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    static func toCG(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: primaryHeight - p.y) }

    static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }

    /// Nimmt alle Bildschirme auf und sammelt die sichtbaren Fenster.
    static func snapshot() async throws -> DesktopSnapshot {
        let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? String(localized: "Bildschirm")
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var shots: [DisplayShot] = []
        for display in content.displays {
            guard let screen = screen(for: display.displayID) else { continue }
            let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            let config = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            config.width = Int((filter.contentRect.width * scale).rounded())
            config.height = Int((filter.contentRect.height * scale).rounded())
            config.showsCursor = Settings.shared.captureMousePointer
            config.captureResolution = .best
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            shots.append(DisplayShot(displayID: display.displayID, frame: screen.frame, scale: scale, image: image))
        }
        guard !shots.isEmpty else { throw CaptureError.noDisplay }
        return DesktopSnapshot(displays: shots, windows: windows(from: content), frontAppName: frontApp)
    }

    /// Normale Fenster (Ebene 0), sortiert von vorne nach hinten.
    static func windows(from content: SCShareableContent) -> [WindowCandidate] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var rank: [CGWindowID: Int] = [:]
        for (i, entry) in info.enumerated() {
            if let n = entry[kCGWindowNumber as String] as? NSNumber { rank[n.uint32Value] = i }
        }
        return content.windows
            .filter { $0.isOnScreen && $0.windowLayer == 0 && $0.frame.width > 20 && $0.frame.height > 20 && rank[$0.windowID] != nil }
            .sorted { rank[$0.windowID]! < rank[$1.windowID]! }
            .map { w in
                let app = w.owningApplication?.applicationName ?? ""
                let title = (w.title?.isEmpty == false) ? w.title! : (app.isEmpty ? String(localized: "Fenster") : app)
                return WindowCandidate(window: w, frame: toAppKit(w.frame), title: title, appName: app)
            }
    }

    /// Nimmt ein einzelnes Fenster auf – auch wenn es von anderen verdeckt ist.
    static func captureWindow(_ window: SCWindow, shadow: Bool) async throws -> (CGImage, CGFloat) {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.ignoreShadowsSingleWindow = !shadow
        config.showsCursor = false
        config.captureResolution = .best
        config.shouldBeOpaque = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (image, scale)
    }

    /// Setzt einen Bereich (globale AppKit-Koordinaten) aus den eingefrorenen Bildschirmbildern zusammen.
    static func compose(_ shots: [DisplayShot], region: CGRect) -> CGImage? {
        let parts = shots.filter { $0.frame.intersects(region) }
        guard let first = parts.first else { return nil }

        // Häufigster Fall: Bereich liegt auf einem Bildschirm → pixelgenau ausschneiden.
        if parts.count == 1, first.frame.contains(region) {
            let s = first.scale
            let crop = CGRect(x: (region.minX - first.frame.minX) * s,
                              y: (first.frame.maxY - region.maxY) * s,
                              width: region.width * s,
                              height: region.height * s).integral
            return first.image.cropping(to: crop)
        }

        let scale = parts.map(\.scale).max() ?? 1
        let w = Int((region.width * scale).rounded()), h = Int((region.height * scale).rounded())
        guard w > 0, h > 0,
              let ctx = Renderer.makeContext(width: w, height: h, colorSpace: first.image.colorSpace) else { return nil }
        ctx.interpolationQuality = .high
        for p in parts {
            let r = CGRect(x: (p.frame.minX - region.minX) * scale,
                           y: (p.frame.minY - region.minY) * scale,
                           width: p.frame.width * scale,
                           height: p.frame.height * scale)
            ctx.draw(p.image, in: r)
        }
        return ctx.makeImage()
    }
}
