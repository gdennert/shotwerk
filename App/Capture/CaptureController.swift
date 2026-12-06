import AppKit
import ScreenCaptureKit

/// Ergebnis einer Aufnahme.
struct CapturedImage {
    var image: CGImage
    /// Pixel pro Punkt (2 bei Retina).
    var scale: CGFloat
    var title: String
    var date = Date()
}

enum FullscreenTarget {
    case auto
    case all
    case display(CGDirectDisplayID)
}

/// Steuert die Aufnahmearten: Bereich, letzter Bereich, Fenster, Vollbild.
@MainActor
final class CaptureController {
    static let shared = CaptureController()

    private var overlay: CaptureOverlay?
    private var busy = false

    var lastRegion: CGRect? {
        get { UserDefaults.standard.string(forKey: "lastRegion").map { NSRectFromString($0) } }
        set { UserDefaults.standard.set(newValue.map { NSStringFromRect($0) }, forKey: "lastRegion") }
    }

    func captureRegion(fromMenu: Bool = false) {
        run(fromMenu) { prev in try await self.interactive(mode: .region, previousApp: prev) }
    }

    func captureWindow(fromMenu: Bool = false) {
        run(fromMenu) { prev in
            if Settings.shared.interactiveWindowCapture {
                try await self.interactive(mode: .window, previousApp: prev)
            } else {
                try await self.activeWindow(previousApp: prev)
            }
        }
    }

    func captureFullscreen(_ target: FullscreenTarget = .auto, fromMenu: Bool = false) {
        run(fromMenu) { prev in
            let snap = try await ScreenCapturer.snapshot()
            let region: CGRect
            switch target {
            case .all:
                region = snap.union
            case .display(let id):
                region = snap.displays.first { $0.displayID == id }?.frame ?? snap.union
            case .auto:
                region = Settings.shared.fullscreenMode == .allScreens
                    ? snap.union
                    : (snap.display(containing: NSEvent.mouseLocation)?.frame ?? snap.union)
            }
            guard let image = ScreenCapturer.compose(snap.displays, region: region) else { throw CaptureError.failed }
            self.deliver(CapturedImage(image: image, scale: snap.scale(for: region), title: snap.frontAppName), prev)
        }
    }

    func captureLastRegion(fromMenu: Bool = false) {
        guard let region = lastRegion else {
            captureRegion(fromMenu: fromMenu)
            return
        }
        run(fromMenu) { prev in
            let snap = try await ScreenCapturer.snapshot()
            let r = region.intersection(snap.union)
            guard !r.isNull, r.width >= 1, r.height >= 1,
                  let image = ScreenCapturer.compose(snap.displays, region: r) else { throw CaptureError.failed }
            self.deliver(CapturedImage(image: image, scale: snap.scale(for: r), title: snap.frontAppName), prev)
        }
    }

    // MARK: Ablauf

    private func run(_ fromMenu: Bool, _ body: @escaping (NSRunningApplication?) async throws -> Void) {
        guard !busy else { return }
        guard ensurePermission() else { return }
        busy = true
        let prev = NSWorkspace.shared.frontmostApplication
        Task { @MainActor in
            // Das Statusmenü braucht einen Moment zum Ausblenden, sonst landet es im Bild.
            if fromMenu { try? await Task.sleep(for: .milliseconds(250)) }
            do {
                try await body(prev)
            } catch {
                Alerts.error(String(localized: "Aufnahme fehlgeschlagen"), error.localizedDescription)
            }
            self.busy = false
        }
    }

    private func interactive(mode: CaptureOverlay.Mode, previousApp: NSRunningApplication?) async throws {
        let snap = try await ScreenCapturer.snapshot()
        let result = await withCheckedContinuation { (cont: CheckedContinuation<CaptureOverlay.Result, Never>) in
            let ov = CaptureOverlay(snapshot: snap, mode: mode)
            self.overlay = ov
            ov.run { result in
                self.overlay = nil
                cont.resume(returning: result)
            }
        }
        switch result {
        case .cancelled:
            previousApp?.activate()
        case .region(let r, let title):
            guard let image = ScreenCapturer.compose(snap.displays, region: r) else { throw CaptureError.failed }
            lastRegion = r
            deliver(CapturedImage(image: image, scale: snap.scale(for: r), title: title ?? snap.frontAppName), previousApp)
        case .window(let w):
            let (image, scale) = try await ScreenCapturer.captureWindow(w.window, shadow: Settings.shared.windowShadow)
            deliver(CapturedImage(image: image, scale: scale, title: w.title), previousApp)
        }
    }

    /// Wie Greenshots „Aktives Fenster aufnehmen": sofort, ohne Auswahl.
    private func activeWindow(previousApp: NSRunningApplication?) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let windows = ScreenCapturer.windows(from: content)
        let pid = previousApp?.processIdentifier
        guard let w = windows.first(where: { $0.window.owningApplication?.processID == pid }) ?? windows.first else {
            throw CaptureError.noWindow
        }
        let (image, scale) = try await ScreenCapturer.captureWindow(w.window, shadow: Settings.shared.windowShadow)
        deliver(CapturedImage(image: image, scale: scale, title: w.title), previousApp)
    }

    private func deliver(_ capture: CapturedImage, _ previousApp: NSRunningApplication?) {
        OutputManager.shared.deliver(capture, previousApp: previousApp)
    }

    // MARK: Berechtigung

    private func ensurePermission() -> Bool {
        if ScreenCapturer.hasPermission { return true }
        CGRequestScreenCaptureAccess()
        NSApp.activate()
        let a = NSAlert()
        a.messageText = String(localized: "Shotwerk braucht die Berechtigung zur Bildschirmaufnahme")
        a.informativeText = String(localized: "Erlaube Shotwerk unter Systemeinstellungen › Datenschutz & Sicherheit › Bildschirm- & Systemaudioaufnahme. Danach Shotwerk neu starten.")
        a.addButton(withTitle: String(localized: "Systemeinstellungen öffnen"))
        a.addButton(withTitle: String(localized: "Später"))
        if a.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        return false
    }
}
