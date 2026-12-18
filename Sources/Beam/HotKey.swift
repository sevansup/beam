import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var key: String

    /// Physical Win+Alt+P on a PC keyboard with Ctrl⇄Cmd swapped (Win acts as ⌃).
    /// Plain ⌃P is avoided because macOS text fields & shells use it for "previous line".
    static let `default` = Shortcut(keyCode: UInt32(kVK_ANSI_P),
                                    carbonModifiers: UInt32(controlKey | optionKey), key: "P")

    var flags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    static func carbon(from f: NSEvent.ModifierFlags) -> UInt32 {
        var c: UInt32 = 0
        if f.contains(.control) { c |= UInt32(controlKey) }
        if f.contains(.option) { c |= UInt32(optionKey) }
        if f.contains(.shift) { c |= UInt32(shiftKey) }
        if f.contains(.command) { c |= UInt32(cmdKey) }
        return c
    }

    /// Mac glyphs ("⌃⌥P") or the physical PC-keyboard names given Ctrl⇄Cmd swap ("Win + Alt + P").
    func parts(pcNames: Bool) -> [String] {
        let f = flags
        var p: [String] = []
        if pcNames {
            if f.contains(.command) { p.append("Ctrl") }
            if f.contains(.control) { p.append("Win") }
            if f.contains(.option) { p.append("Alt") }
            if f.contains(.shift) { p.append("Shift") }
        } else {
            if f.contains(.control) { p.append("⌃") }
            if f.contains(.option) { p.append("⌥") }
            if f.contains(.shift) { p.append("⇧") }
            if f.contains(.command) { p.append("⌘") }
        }
        p.append(key)
        return p
    }

    static func keyName(for event: NSEvent) -> String {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "Esc",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
            kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16",
        ]
        if let s = special[Int(event.keyCode)] { return s }
        return (event.charactersIgnoringModifiers ?? "?").uppercased()
    }

    static func isFunctionKey(_ code: UInt16) -> Bool {
        [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
         kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16].contains(Int(code))
    }
}

/// Global hotkey via Carbon — works without Accessibility permission.
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    var handler: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var installed = false

    @discardableResult
    func register(_ s: Shortcut) -> Bool {
        unregister()
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKeyCenter.shared.handler?() }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        let id = EventHotKeyID(signature: OSType(0x4245_414D), id: 1) // 'BEAM'
        let status = RegisterEventHotKey(s.keyCode, s.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref)
        return status == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
