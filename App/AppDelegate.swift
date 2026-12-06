import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        setupStatusItem()

        let s = Settings.shared
        Publishers.MergeMany(s.$hotKeyRegion, s.$hotKeyWindow, s.$hotKeyFullscreen, s.$hotKeyLastRegion)
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.applyHotKeys() }
            .store(in: &cancellables)
        applyHotKeys()

        if !UserDefaults.standard.bool(forKey: "didWelcome") {
            UserDefaults.standard.set(true, forKey: "didWelcome")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showWelcome() }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme == "macshot" {
                handleCommand(url)
            } else {
                EditorWindowController.openFile(url)
            }
        }
    }

    /// Steuerung per URL, z. B. aus Kurzbefehlen: macshot://bereich, fenster, vollbild, letzter, zwischenablage
    private func handleCommand(_ url: URL) {
        let cc = CaptureController.shared
        switch (url.host ?? "").lowercased() {
        case "bereich", "region": cc.captureRegion()
        case "fenster", "window": cc.captureWindow()
        case "vollbild", "fullscreen": cc.captureFullscreen()
        case "alle", "all": cc.captureFullscreen(.all)
        case "letzter", "last": cc.captureLastRegion()
        case "zwischenablage", "clipboard": EditorWindowController.openFromClipboard()
        case "einstellungen", "settings": openSettings()
        default: NSSound.beep()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for editor in EditorWindowController.openEditors {
            guard let w = editor.window else { continue }
            w.makeKeyAndOrderFront(nil)
            if !editor.windowShouldClose(w) { return .terminateCancel }
            editor.doc.isDirty = false
        }
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openSettings() }
        return true
    }

    // MARK: Tastenkürzel

    private func applyHotKeys() {
        let s = Settings.shared
        let m = HotKeyManager.shared
        var failed: [String] = []
        if !m.set(s.hotKeyRegion, id: 1, handler: { CaptureController.shared.captureRegion() }) { failed.append("Bereich") }
        if !m.set(s.hotKeyWindow, id: 2, handler: { CaptureController.shared.captureWindow() }) { failed.append("Fenster") }
        if !m.set(s.hotKeyFullscreen, id: 3, handler: { CaptureController.shared.captureFullscreen() }) { failed.append("Vollbild") }
        if !m.set(s.hotKeyLastRegion, id: 4, handler: { CaptureController.shared.captureLastRegion() }) { failed.append("Letzter Bereich") }
        if s.hotKeyConflicts != failed { s.hotKeyConflicts = failed }
    }

    // MARK: Statusmenü

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let img = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "MacShot")
        img?.isTemplate = true
        statusItem.button?.image = img
        statusItem.button?.toolTip = "MacShot"
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
    }

    private func item(_ title: String, _ hotKey: HotKey?, symbol: String, enabled: Bool = true,
                      _ action: @escaping () -> Void) -> NSMenuItem {
        let i = ClosureMenuItem(title, symbol: symbol, handler: action)
        if let hotKey, !hotKey.menuKeyEquivalent.isEmpty {
            i.keyEquivalent = hotKey.menuKeyEquivalent
            i.keyEquivalentModifierMask = hotKey.modifierFlags
        }
        i.isEnabled = enabled
        return i
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menu.removeAllItems()
        let s = Settings.shared
        let cc = CaptureController.shared

        menu.addItem(item("Bereich aufnehmen", s.hotKeyRegion, symbol: "rectangle.dashed") { cc.captureRegion(fromMenu: true) })
        menu.addItem(item("Letzten Bereich aufnehmen", s.hotKeyLastRegion, symbol: "arrow.counterclockwise",
                          enabled: cc.lastRegion != nil) { cc.captureLastRegion(fromMenu: true) })
        menu.addItem(item("Fenster aufnehmen", s.hotKeyWindow, symbol: "macwindow") { cc.captureWindow(fromMenu: true) })
        menu.addItem(item("Vollbild aufnehmen", s.hotKeyFullscreen, symbol: "display") { cc.captureFullscreen(fromMenu: true) })
        if NSScreen.screens.count > 1 {
            let sub = NSMenu()
            sub.addItem(ClosureMenuItem("Alle Bildschirme") { cc.captureFullscreen(.all, fromMenu: true) })
            sub.addItem(.separator())
            for screen in NSScreen.screens {
                guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { continue }
                sub.addItem(ClosureMenuItem(screen.localizedName) { cc.captureFullscreen(.display(id), fromMenu: true) })
            }
            let multi = NSMenuItem(title: "Bildschirm aufnehmen", action: nil, keyEquivalent: "")
            multi.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: nil)
            multi.submenu = sub
            menu.addItem(multi)
        }
        menu.addItem(.separator())
        menu.addItem(item("Bild aus Zwischenablage öffnen", nil, symbol: "doc.on.clipboard",
                          enabled: NSImage.canInit(with: .general)) { EditorWindowController.openFromClipboard() })
        menu.addItem(item("Bild aus Datei öffnen …", nil, symbol: "folder") { EditorWindowController.openFile() })
        menu.addItem(.separator())
        menu.addItem(quickSettingsItem())
        menu.addItem(item("Einstellungen …", nil, symbol: "gearshape") { [weak self] in self?.openSettings() })
        menu.addItem(item("Über MacShot", nil, symbol: "info.circle") { [weak self] in self?.showAbout() })
        menu.addItem(.separator())
        menu.addItem(item("MacShot beenden", nil, symbol: "power") { NSApp.terminate(nil) })
    }

    /// Wie Greenshots „Schnelleinstellungen“.
    private func quickSettingsItem() -> NSMenuItem {
        let s = Settings.shared
        let sub = NSMenu()
        sub.autoenablesItems = false
        let header = NSMenuItem(title: "Ziel", action: nil, keyEquivalent: "")
        header.isEnabled = false
        sub.addItem(header)
        for d in Destination.allCases {
            let i = ClosureMenuItem(d.title) {
                if s.destinations.contains(d) { s.destinations.remove(d) } else { s.destinations.insert(d) }
            }
            i.state = s.destinations.contains(d) ? .on : .off
            i.indentationLevel = 1
            sub.addItem(i)
        }
        sub.addItem(.separator())
        func toggle(_ title: String, _ kp: ReferenceWritableKeyPath<Settings, Bool>) {
            let i = ClosureMenuItem(title) { s[keyPath: kp].toggle() }
            i.state = s[keyPath: kp] ? .on : .off
            sub.addItem(i)
        }
        toggle("Mauszeiger mit aufnehmen", \.captureMousePointer)
        toggle("Fensterschatten mit aufnehmen", \.windowShadow)
        toggle("Lupe anzeigen", \.showMagnifier)
        toggle("Kamerageräusch abspielen", \.playSound)
        let item = NSMenuItem(title: "Schnelleinstellungen", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        item.submenu = sub
        return item
    }

    // MARK: Fenster

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "MacShot Einstellungen"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "MacShot",
            .credits: NSAttributedString(string: "Screenshot-Werkzeug für macOS nach dem Vorbild von Greenshot.",
                                         attributes: [.font: NSFont.systemFont(ofSize: 11)]),
        ])
    }

    private func showWelcome() {
        if !ScreenCapturer.hasPermission { CGRequestScreenCaptureAccess() }
        let s = Settings.shared
        NSApp.activate()
        let a = NSAlert()
        a.messageText = "MacShot läuft in der Menüleiste"
        a.informativeText = """
        Bereich: \(s.hotKeyRegion?.displayString ?? "–")
        Fenster: \(s.hotKeyWindow?.displayString ?? "–")
        Vollbild: \(s.hotKeyFullscreen?.displayString ?? "–")
        Letzter Bereich: \(s.hotKeyLastRegion?.displayString ?? "–")

        Die Kürzel lassen sich in den Einstellungen ändern. Für Aufnahmen braucht MacShot die Berechtigung „Bildschirm- & Systemaudioaufnahme“.
        """
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Einstellungen öffnen")
        if a.runModal() == .alertSecondButtonReturn { openSettings() }
    }

    @objc func captureRegionFromMenu(_ sender: Any?) { CaptureController.shared.captureRegion(fromMenu: true) }
    @objc func openImageFile(_ sender: Any?) { EditorWindowController.openFile() }
    @objc func openClipboardImage(_ sender: Any?) { EditorWindowController.openFromClipboard() }

    // MARK: Hauptmenü (sichtbar, solange ein Editor offen ist)

    private func buildMainMenu() {
        let main = NSMenu()

        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            item.submenu = m
            main.addItem(item)
            return m
        }
        func add(_ m: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                 _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            m.addItem(i)
        }

        let appMenu = submenu("MacShot")
        add(appMenu, "Über MacShot", #selector(showAbout), target: self)
        appMenu.addItem(.separator())
        add(appMenu, "Einstellungen …", #selector(openSettings), ",", target: self)
        appMenu.addItem(.separator())
        add(appMenu, "MacShot ausblenden", #selector(NSApplication.hide(_:)), "h")
        add(appMenu, "Andere ausblenden", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(appMenu, "Alle einblenden", #selector(NSApplication.unhideAllApplications(_:)))
        appMenu.addItem(.separator())
        add(appMenu, "MacShot beenden", #selector(NSApplication.terminate(_:)), "q")

        let file = submenu("Ablage")
        add(file, "Bereich aufnehmen", #selector(captureRegionFromMenu(_:)), target: self)
        add(file, "Bild öffnen …", #selector(openImageFile(_:)), "o", target: self)
        add(file, "Bild aus Zwischenablage öffnen", #selector(openClipboardImage(_:)), target: self)
        file.addItem(.separator())
        add(file, "Speichern", #selector(EditorWindowController.saveImage(_:)), "s")
        add(file, "Speichern unter …", #selector(EditorWindowController.saveImageAs(_:)), "s", [.command, .shift])
        add(file, "Bild in Zwischenablage kopieren", #selector(EditorWindowController.copyImage(_:)), "c", [.command, .shift])
        add(file, "Drucken …", #selector(EditorWindowController.printImage(_:)), "p")
        file.addItem(.separator())
        add(file, "Schließen", #selector(NSWindow.performClose(_:)), "w")

        let edit = submenu("Bearbeiten")
        add(edit, "Rückgängig", #selector(EditorWindowController.editorUndo(_:)), "z")
        add(edit, "Wiederholen", #selector(EditorWindowController.editorRedo(_:)), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Ausschneiden", #selector(NSText.cut(_:)), "x")
        add(edit, "Kopieren", #selector(NSText.copy(_:)), "c")
        add(edit, "Einfügen", #selector(NSText.paste(_:)), "v")
        add(edit, "Duplizieren", #selector(CanvasView.duplicate(_:)), "d")
        add(edit, "Löschen", #selector(NSText.delete(_:)))
        add(edit, "Alles auswählen", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        add(edit, "Bild einfügen …", #selector(EditorWindowController.insertImageFromFile(_:)), "i", [.command, .shift])

        let object = submenu("Objekt")
        add(object, "Nach vorne", #selector(EditorWindowController.bringForward(_:)), "]")
        add(object, "Nach hinten", #selector(EditorWindowController.sendBackward(_:)), "[")
        add(object, "Ganz nach vorne", #selector(EditorWindowController.bringToFront(_:)), "]", [.command, .shift])
        add(object, "Ganz nach hinten", #selector(EditorWindowController.sendToBack(_:)), "[", [.command, .shift])

        let effects = EditorWindowController.effectsMenu()
        let effectsItem = NSMenuItem(title: "Effekte", action: nil, keyEquivalent: "")
        effectsItem.submenu = effects
        main.addItem(effectsItem)

        let view = submenu("Darstellung")
        add(view, "Vergrößern", #selector(EditorWindowController.zoomIn(_:)), "+")
        add(view, "Verkleinern", #selector(EditorWindowController.zoomOut(_:)), "-")
        add(view, "Originalgröße", #selector(EditorWindowController.zoomActual(_:)), "0")
        add(view, "In Fenster einpassen", #selector(EditorWindowController.zoomFit(_:)), "9")

        let window = submenu("Fenster")
        add(window, "Im Dock ablegen", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Zoomen", #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator())
        add(window, "Alle nach vorne bringen", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }
}
