import AppKit
import Carbon.HIToolbox

struct ShortcutBinding: Codable, Equatable {
    let keyCode: Int
    let modifiers: Int
    let display: String

    static let standard = ShortcutBinding(keyCode: kVK_Space, modifiers: optionKey, display: "⌥空格")

    init(keyCode: Int, modifiers: Int, display: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.display = display
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags
        let code = Int(event.keyCode)
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8,
                            kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15,
                            kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        let keyboardModifiers: [(NSEvent.ModifierFlags, Int, String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
            (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")
        ]
        let selected = keyboardModifiers.filter { flags.contains($0.0) }
        let function = functionKeys.firstIndex(of: code).map { "F\($0 + 1)" }
        guard !selected.isEmpty || function != nil else { return nil }
        let named = [kVK_Space: "空格", kVK_Return: "回车", kVK_Tab: "Tab", kVK_Escape: "Esc",
                     kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                     kVK_Delete: "⌫", kVK_ForwardDelete: "⌦"]
        let key = function ?? named[code] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
        guard !key.isEmpty else { return nil }
        self.init(keyCode: code, modifiers: selected.reduce(0) { $0 | $1.1 },
                  display: selected.map(\.2).joined() + key)
    }
}
