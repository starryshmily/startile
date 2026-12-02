import AppKit

@MainActor
enum PasswordPrompt {
    struct Field {
        var label: String
        var secure: Bool
        var value = ""

        static func secret(_ label: String) -> Field { Field(label: label, secure: true) }
    }

    static func ask(_ title: String, message: String = "", fields: [Field], action: String,
                    recovery: Bool = false) -> (button: NSApplication.ModalResponse, values: [String]) {
        let width: CGFloat = 320
        let row: CGFloat = 47
        let pane = NSView(frame: CGRect(x: 0, y: 0, width: width, height: row * CGFloat(fields.count)))
        var inputs: [NSTextField] = []
        for (index, field) in fields.enumerated() {
            let y = CGFloat(fields.count - index - 1) * row
            let label = NSTextField(labelWithString: field.label)
            label.lineBreakMode = .byTruncatingTail
            label.toolTip = field.label
            label.frame = CGRect(x: 0, y: y + 26, width: width, height: 17)
            let input: NSTextField = field.secure ? NSSecureTextField() : NSTextField()
            input.frame = CGRect(x: 0, y: y, width: width, height: 24)
            input.stringValue = field.value
            input.setAccessibilityLabel(field.label)
            pane.addSubview(label)
            pane.addSubview(input)
            inputs.last?.nextKeyView = input
            inputs.append(input)
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.accessoryView = pane
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "取消")
        if recovery { alert.addButton(withTitle: "忘记密码…") }
        alert.window.initialFirstResponder = inputs.first
        let response = alert.runModal()
        return (response, inputs.map(\.stringValue))
    }

    static func notice(_ title: String, message: String = "") {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
