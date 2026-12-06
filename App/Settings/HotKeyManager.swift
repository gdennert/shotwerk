import AppKit
import Carbon.HIToolbox

/// Registriert systemweite Tastenkürzel über die Carbon-API (funktioniert ohne Bedienungshilfen-Freigabe).
@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var keys: [UInt32: HotKey] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var suspended = false

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hkID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            if status == noErr {
                let id = hkID.id
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { HotKeyManager.shared.fire(id) }
                }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }

    private func fire(_ id: UInt32) { handlers[id]?() }

    /// Setzt das Kürzel für eine ID. Gibt false zurück, wenn macOS es nicht registrieren konnte (schon belegt).
    @discardableResult
    func set(_ hotKey: HotKey?, id: UInt32, handler: @escaping () -> Void) -> Bool {
        unregister(id)
        handlers[id] = handler
        keys[id] = hotKey
        guard let hotKey, !suspended else { return true }
        return register(id: id, hotKey: hotKey)
    }

    @discardableResult
    private func register(id: UInt32, hotKey: HotKey) -> Bool {
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x4D53_6874), id: id) // 'MSht'
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.carbonModifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            refs[id] = ref
            return true
        }
        return false
    }

    private func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
    }

    /// Während ein neues Kürzel aufgenommen wird, dürfen die alten nicht auslösen.
    func suspend() {
        suspended = true
        for id in Array(refs.keys) { unregister(id) }
    }

    func resume() {
        suspended = false
        for (id, key) in keys { register(id: id, hotKey: key) }
    }
}
