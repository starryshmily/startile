import SwiftUI

struct SettingHelpLabel: View {
    let title: String
    let help: String

    @State private var hovering = false
    @State private var showsHoverHelp = false
    @State private var showsPinnedHelp = false

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
            Button {
                showsPinnedHelp.toggle()
                showsHoverHelp = false
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 19, height: 21)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                hovering = inside
                if !inside { showsHoverHelp = false }
            }
            .task(id: hovering) {
                guard hovering, !showsPinnedHelp else { return }
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled, hovering { showsHoverHelp = true }
            }
            .popover(isPresented: Binding(
                get: { showsHoverHelp || showsPinnedHelp },
                set: { if !$0 { showsHoverHelp = false; showsPinnedHelp = false } }
            ), arrowEdge: .bottom) { helpText }
            .accessibilityLabel("\(title)帮助")
            .accessibilityHint(help)
        }
    }

    private var helpText: some View {
        Text(help)
            .font(.callout)
            .frame(maxWidth: 250, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
    }
}

struct GlassSettingsSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        GlassSwitchControl(isOn: configuration.$isOn)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
            }
    }
}

private struct GlassSwitchControl: View {
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragOffset: CGFloat?

    private let travel: CGFloat = 9

    var body: some View {
        let resting = isOn ? travel : -travel
        let thumb = min(travel, max(-travel, resting + (dragOffset ?? 0)))
        let dragging = dragOffset != nil
        let active = dragging ? thumb >= 0 : isOn

        Button {
            isOn.toggle()
        } label: {
            ZStack {
                Capsule().fill(active ? Color.green : Color.primary.opacity(0.22))
                    .frame(width: 44, height: 21)
                Capsule().fill(.white)
                    .opacity(dragging ? 0 : 1)
                    .frame(width: 21, height: 17)
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .offset(x: thumb)
                if dragging {
                    Color.clear
                        .frame(width: 29, height: 24)
                        .glassEffect(.clear, in: .capsule)
                        .overlay { Capsule().strokeBorder(.white.opacity(0.55)) }
                        .offset(x: thumb)
                }
            }
            .frame(width: 44, height: 26)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8), value: isOn)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: dragging)
        }
        .buttonStyle(.plain)
        .highPriorityGesture(DragGesture(minimumDistance: 3)
            .updating($dragOffset) { value, offset, _ in
                if isEnabled { offset = value.translation.width }
            }
            .onEnded { value in
                guard isEnabled, abs(value.translation.width) >= abs(value.translation.height) else { return }
                isOn = resting + value.translation.width >= 0
            })
        .opacity(isEnabled ? 1 : 0.5)
    }
}

struct SettingResetButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 25, height: 25)
                .background(.quaternary, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .help("恢复「\(title)」默认值")
        .accessibilityLabel("恢复「\(title)」默认值")
    }
}

struct SettingNumber: View {
    let title: String
    @Binding var value: Int
    let bounds: ClosedRange<Int>
    let unit: String
    let detail: String
    let fineAdjustment: Bool
    let reset: () -> Void

    @State private var draft: String?
    @State private var invalidInput = false
    @FocusState private var editingValue: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                SettingHelpLabel(title: title, help: tooltip)
                Spacer(minLength: 8)
                numericValue
                if fineAdjustment {
                    Stepper(value: Binding(get: { value }, set: apply), in: bounds, step: 1) { EmptyView() }
                        .labelsHidden()
                        .fixedSize()
                        .help("每次微调 1 \(unit)，可以按住连调")
                        .accessibilityLabel("微调\(title)")
                }
                SettingResetButton(title: title) {
                    editingValue = false
                    draft = nil
                    invalidInput = false
                    reset()
                }
            }
            slider
                .accessibilityLabel(title)
                .accessibilityValue(formatted(value))
            if invalidInput {
                Text("输入无效，请输入 \(bounds.lowerBound)–\(bounds.upperBound) 范围内的整数。")
                    .font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var slider: some View {
        let position = Binding(get: { Double(value) }, set: { apply(Int($0.rounded())) })
        let range = Double(bounds.lowerBound)...Double(bounds.upperBound)
        if bounds.count <= 9 {
            Slider(value: position, in: range, step: 1)
        } else {
            Slider(value: position, in: range)
        }
    }

    private var tooltip: String {
        "\(detail)\n可调范围：\(bounds.lowerBound)–\(bounds.upperBound) \(unit)。双击右侧数值可直接输入，按回车确认。"
    }

    @ViewBuilder
    private var numericValue: some View {
        if draft != nil {
            HStack(spacing: 3) {
                TextField("", text: Binding(get: { draft ?? "" }, set: {
                    draft = $0
                    invalidInput = false
                }))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 59)
                .focused($editingValue)
                .accessibilityLabel("\(title)数值")
                .onSubmit { accept() }
                .onExitCommand { draft = nil; invalidInput = false }
                .task {
                    await Task.yield()
                    if draft != nil { editingValue = true }
                }
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }
        } else {
            Text(formatted(value))
                .monospacedDigit()
                .frame(minWidth: 62, minHeight: 23, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { beginEditing() }
                .accessibilityAction(named: Text("直接输入")) { beginEditing() }
                .help("双击输入数值")
        }
    }

    private func beginEditing() {
        draft = String(value)
        invalidInput = false
    }

    private func accept() {
        guard let draft, let result = Self.validated(draft, in: bounds) else {
            invalidInput = true
            return
        }
        apply(result)
    }

    private func apply(_ result: Int) {
        value = result
        draft = nil
        invalidInput = false
    }

    private func formatted(_ value: Int) -> String {
        unit == "%" ? "\(value)%" : "\(value) \(unit)"
    }

    static func validated(_ text: String, in bounds: ClosedRange<Int>) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), bounds.contains(value) else { return nil }
        return value
    }
}
