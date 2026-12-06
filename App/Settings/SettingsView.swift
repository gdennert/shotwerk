import SwiftUI
import AppKit

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("Allgemein", systemImage: "gearshape") }
            CaptureTab().tabItem { Label("Aufnahme", systemImage: "camera.viewfinder") }
            OutputTab().tabItem { Label("Ausgabe", systemImage: "square.and.arrow.down") }
            DestinationsTab().tabItem { Label("Ziele", systemImage: "arrow.triangle.branch") }
        }
        .padding(.top, 8)
        // Die Formulare scrollen und haben keine eigene Höhe – ohne feste Größe wäre das Fenster leer.
        .frame(width: 580, height: 540)
    }
}

private struct GeneralTab: View {
    @ObservedObject var s = Settings.shared

    var body: some View {
        Form {
            Section("Tastenkürzel") {
                LabeledContent("Bereich aufnehmen") { HotKeyRecorder(hotKey: $s.hotKeyRegion) }
                LabeledContent("Fenster aufnehmen") { HotKeyRecorder(hotKey: $s.hotKeyWindow) }
                LabeledContent("Vollbild aufnehmen") { HotKeyRecorder(hotKey: $s.hotKeyFullscreen) }
                LabeledContent("Letzten Bereich aufnehmen") { HotKeyRecorder(hotKey: $s.hotKeyLastRegion) }
                if !s.hotKeyConflicts.isEmpty {
                    Label("Bereits von einem anderen Programm belegt: \(s.hotKeyConflicts.joined(separator: ", "))",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                let reserved = HotKey.systemReservedFunctionKeys()
                if !reserved.isEmpty {
                    Label("\(reserved.joined(separator: ", ")) \(reserved.count == 1 ? "ist" : "sind") von macOS belegt (meist Bildschirmhelligkeit) und \(reserved.count == 1 ? "kommt" : "kommen") bei MacShot nicht an. Freigeben unter Systemeinstellungen › Tastatur › Tastaturkurzbefehle… › Anzeigen.",
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("Tastaturkurzbefehle öffnen") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
                Text("Zum Ändern auf das Feld klicken und die neue Taste drücken (Esc bricht ab). F-Tasten wie F13, F14, F15 gehen auch ohne Zusatztaste – an einer PC-Tastatur entspricht „Druck“ meist F13.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("System") {
                Toggle("Bei der Anmeldung starten", isOn: $s.launchAtLogin)
            }
            Section("Editor") {
                Button("Werkzeugfarben auf Standard zurücksetzen") { Settings.shared.resetStyles() }
            }
        }
        .formStyle(.grouped)
    }
}

private struct CaptureTab: View {
    @ObservedObject var s = Settings.shared

    var body: some View {
        Form {
            Section("Aufnahme") {
                Toggle("Mauszeiger mit aufnehmen", isOn: $s.captureMousePointer)
                Toggle("Kamerageräusch abspielen", isOn: $s.playSound)
                Toggle("Lupe bei der Bereichsauswahl anzeigen", isOn: $s.showMagnifier)
            }
            Section("Fenster") {
                Toggle("Fensterschatten mit aufnehmen", isOn: $s.windowShadow)
                Toggle("Fenster interaktiv auswählen", isOn: $s.interactiveWindowCapture)
                Text("Aus: Das Kürzel nimmt sofort das aktive Fenster auf. An: Du wählst das Fenster per Klick.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Vollbild") {
                Picker("Vollbild-Aufnahme", selection: $s.fullscreenMode) {
                    ForEach(FullscreenMode.allCases) { Text($0.title).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct OutputTab: View {
    @ObservedObject var s = Settings.shared

    var body: some View {
        Form {
            Section("Speicherort") {
                LabeledContent("Ordner") {
                    HStack {
                        Text((s.outputFolder as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle)
                        Button("Wählen…") { chooseFolder() }
                    }
                }
                TextField("Dateiname", text: $s.filenamePattern)
                Text("Beispiel: \(FileNamer.preview(pattern: s.filenamePattern)).\(s.imageFormat.ext)")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Platzhalter: ${YYYY} ${YY} ${MM} ${DD} ${hh} ${mm} ${ss} ${title} ${user} ${NUM} – „/“ legt Unterordner an.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Format") {
                Picker("Bildformat", selection: $s.imageFormat) {
                    ForEach(ImageFormat.allCases) { Text($0.label).tag($0) }
                }
                if s.imageFormat == .jpg || s.imageFormat == .heic {
                    LabeledContent("Qualität: \(Int(s.jpegQuality)) %") {
                        Slider(value: $s.jpegQuality, in: 10...100, step: 5)
                    }
                }
            }
            Section("Verhalten") {
                Toggle("Dateipfad nach dem Speichern in die Zwischenablage kopieren", isOn: $s.copyPathToClipboard)
                Toggle("Beim Schließen des Editors fragen, ob gespeichert werden soll", isOn: $s.askToSaveOnClose)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = s.outputFolderURL
        panel.prompt = "Auswählen"
        if panel.runModal() == .OK, let url = panel.url {
            s.outputFolder = (url.path as NSString).abbreviatingWithTildeInPath
        }
    }
}

private struct DestinationsTab: View {
    @ObservedObject var s = Settings.shared

    var body: some View {
        Form {
            Section {
                ForEach(Destination.allCases) { dest in
                    Toggle(isOn: Binding(
                        get: { s.destinations.contains(dest) },
                        set: { on in
                            if on { s.destinations.insert(dest) } else { s.destinations.remove(dest) }
                        })) {
                        Label(dest.title, systemImage: dest.symbol)
                    }
                }
            } header: {
                Text("Nach der Aufnahme")
            } footer: {
                Text("„Ziel auswählen“ zeigt nach jeder Aufnahme ein Menü mit allen Zielen und hat Vorrang vor den anderen. Ist nichts gewählt, öffnet sich der Editor.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Feld zum Aufnehmen eines globalen Tastenkürzels.
struct HotKeyRecorder: View {
    @Binding var hotKey: HotKey?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                Text(recording ? "Kürzel drücken…" : (hotKey?.displayString ?? "Keins"))
                    .frame(minWidth: 120)
            }
            if hotKey != nil && !recording {
                Button { hotKey = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help("Kürzel entfernen")
            }
        }
        .onDisappear { stop() }
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        recording = true
        HotKeyManager.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc
                stop()
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods.isEmpty && !HotKey.isFunctionKey(event.keyCode) {
                NSSound.beep()
                return nil
            }
            hotKey = HotKey(keyCode: UInt32(event.keyCode),
                            carbonModifiers: HotKey.carbonFlags(from: mods),
                            keyLabel: HotKey.label(forKeyCode: event.keyCode))
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording {
            recording = false
            HotKeyManager.shared.resume()
        }
    }
}
