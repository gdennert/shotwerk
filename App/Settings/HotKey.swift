import AppKit
import Carbon.HIToolbox

/// Ein globales Tastenkürzel (Carbon-Codes, damit es systemweit registriert werden kann).
struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var keyLabel: String

    static let defaultRegion = HotKey(keyCode: UInt32(kVK_ANSI_4), carbonModifiers: UInt32(optionKey | shiftKey), keyLabel: "4")
    static let defaultWindow = HotKey(keyCode: UInt32(kVK_ANSI_5), carbonModifiers: UInt32(optionKey | shiftKey), keyLabel: "5")
    static let defaultFullscreen = HotKey(keyCode: UInt32(kVK_ANSI_3), carbonModifiers: UInt32(optionKey | shiftKey), keyLabel: "3")
    static let defaultLastRegion = HotKey(keyCode: UInt32(kVK_ANSI_6), carbonModifiers: UInt32(optionKey | shiftKey), keyLabel: "6")

    var displayString: String {
        var s = ""
        if carbonModifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        // Die Leertaste wurde evtl. mit einer anderen Sprache gespeichert.
        return s + (keyCode == UInt32(kVK_Space) ? Self.label(forKeyCode: UInt16(kVK_Space)) : keyLabel)
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    /// Tastenäquivalent für die Anzeige in Menüs (nur zur Anzeige).
    var menuKeyEquivalent: String {
        if let f = Self.functionKeys[Int(keyCode)] {
            return String(Character(UnicodeScalar(NSF1FunctionKey + f - 1)!))
        }
        return keyLabel.count == 1 ? keyLabel.lowercased() : ""
    }

    static func carbonFlags(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        return m
    }

    /// Tastencode → F-Tasten-Nummer
    static let functionKeys: [Int: Int] = [
        kVK_F1: 1, kVK_F2: 2, kVK_F3: 3, kVK_F4: 4, kVK_F5: 5, kVK_F6: 6, kVK_F7: 7, kVK_F8: 8,
        kVK_F9: 9, kVK_F10: 10, kVK_F11: 11, kVK_F12: 12, kVK_F13: 13, kVK_F14: 14, kVK_F15: 15,
        kVK_F16: 16, kVK_F17: 17, kVK_F18: 18, kVK_F19: 19, kVK_F20: 20,
    ]

    static func isFunctionKey(_ keyCode: UInt16) -> Bool { functionKeys[Int(keyCode)] != nil }

    /// F-Tasten, die macOS selbst als Kurzbefehl (ohne Zusatztaste) belegt – z. B. F14/F15 für die Helligkeit.
    /// Solche Tasten erreichen keine App und lassen sich deshalb nicht aufnehmen.
    static func systemReservedFunctionKeys() -> [String] {
        guard let all = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString,
                                                  "com.apple.symbolichotkeys" as CFString) as? [String: Any] else { return [] }
        var keys = Set<Int>()
        for case let entry as [String: Any] in all.values {
            guard (entry["enabled"] as? NSNumber)?.boolValue == true,
                  let value = entry["value"] as? [String: Any],
                  let params = value["parameters"] as? [NSNumber], params.count >= 3,
                  params[2].intValue == 0, // ohne Zusatztaste
                  let f = functionKeys[params[1].intValue], f >= 13 else { continue }
            keys.insert(f)
        }
        return keys.sorted().map { "F\($0)" }
    }

    static func label(forKeyCode keyCode: UInt16) -> String {
        if let f = functionKeys[Int(keyCode)] { return "F\(f)" }
        switch Int(keyCode) {
        case kVK_Space: return String(localized: "Leertaste")
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        default: return character(forKeyCode: keyCode) ?? "#\(keyCode)"
        }
    }

    /// Zeichen der Taste ohne Modifier im aktuellen Tastaturlayout.
    private static func character(forKeyCode keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeyState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, 4, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length).uppercased()
        }
    }
}
