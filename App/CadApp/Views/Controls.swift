import SwiftUI
import CadKernel

/// ROADMAP.md Phase 5d: tapping back into the 3D view (to orbit, pick, or
/// draw) didn't dismiss a numeric field's keyboard -- `MetalView` is a raw
/// `UIViewRepresentable` capturing its own touches, so SwiftUI's usual
/// "tap outside a text field" dismissal never got a chance to fire. Called
/// from `onPick`/`onSketchTouchBegan` (`ContentView.body`), which together
/// cover every kind of touch-down into the 3D view.
@MainActor
func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

struct IdentifiableURL: Identifiable {
    let url: URL
    var id: URL { url }
}

/// ROADMAP.md Phase 6h: a numeric field with an explicit way to confirm. The
/// decimal pad has no Return key, so while the field is focused a check
/// button appears beside it; tapping it (or tapping away, which blurs the
/// field) commits and dismisses the keypad.
struct NumberField: View {
    let title: String
    @Binding var value: Double
    var onCommit: (() -> Void)?
    var showsTitle = true
    @FocusState private var focused: Bool
    @Environment(\.toolPanelIsSheet) private var isSheet

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsTitle { Text(title).font(.caption).foregroundStyle(.secondary) }
            HStack(spacing: 6) {
                // Typed numeric input per cad-app-design.md SS7.5: "never make
                // the user drag to hit 18.00mm."
                TextField(title, value: $value, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: isSheet ? 110 : nil)
                    .keyboardType(.decimalPad)
                    .focused($focused)
                    .onSubmit { confirm() }
                if focused {
                    Button(action: confirm) {
                        Image(systemName: "checkmark.circle.fill").font(.title2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Confirm")
                }
            }
        }
        .onChange(of: focused) { was, now in
            // Next runloop turn: the field writes its parsed text into
            // `value` as editing ends, and the commit must see that value.
            if was && !now { DispatchQueue.main.async { onCommit?() } }
        }
    }

    private func confirm() {
        focused = false // the blur commits
    }
}

/// A small popover with one number to type and confirm -- used by the
/// extrude arrow's readout (Phase 6h), and reusable by any on-canvas value.
struct DistancePopover: View {
    let title: String
    let onApply: (Double) -> Void
    @State private var value: Double
    @Environment(\.dismiss) private var dismiss

    init(title: String, initial: Double, onApply: @escaping (Double) -> Void) {
        self.title = title
        self.onApply = onApply
        _value = State(initialValue: initial)
    }

    var body: some View {
        HStack(spacing: 8) {
            NumberField(title: title, value: $value, showsTitle: false)
                .frame(width: 110)
            Button("Set") {
                onApply(value)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .presentationCompactAdaptation(.popover)
    }
}

/// Tools as a wrapping row of small buttons -- the stand-in for U3's Smart
/// menu in the inspector.
struct FlowButtons: View {
    let tools: [ToolSpec]
    let action: (ToolID) -> Void
    @Environment(\.toolPanelIsSheet) private var isSheet

    var body: some View {
        if isSheet {
            HStack(spacing: 6) {
                ForEach(tools) { tool in
                    Button { action(tool.id) } label: {
                        Label(tool.title, systemImage: tool.icon).font(.caption).lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                }
            }
        } else {
            grid
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(tools) { tool in
                Button { action(tool.id) } label: {
                    Label(tool.title, systemImage: tool.icon)
                        .font(.caption)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }
}

/// A segmented control built from plain Buttons.
///
/// Every SwiftUI `Picker(.segmented)` in the app ignored taps and drags on
/// device and in the simulator -- the selection bubble moved and then snapped
/// back to the first segment (Adam's reports: Combine Union/Subtract, edge
/// mode, extrude direction, then the panel tabs). Plain Buttons in the same
/// panels worked, and swapping a segment's content or removing the tab
/// `onChange` handlers did not help, so the root cause of the Picker failure
/// is not established; this sidesteps it.
struct SegmentedButtons<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        var title: String?
        var icon: String?
        var accessibilityLabel: String?
        var id: Value { value }
    }

    @Binding var selection: Value
    let options: [Option]
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.toolPanelIsSheet) private var isSheet

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let selected = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Group {
                        if let icon = option.icon {
                            Image(systemName: icon)
                        } else {
                            Text(option.title ?? "").lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.accessibilityLabel ?? option.title ?? "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 9))
        .opacity(isEnabled ? 1 : 0.4)
        .frame(width: isSheet ? 210 : nil)
    }
}

// MARK: - Tool panel layout (ROADMAP.md Phase U2)

private struct ToolPanelIsSheetKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The tool panel is the iPhone bottom sheet: one short row.
    var toolPanelIsSheet: Bool {
        get { self[ToolPanelIsSheetKey.self] }
        set { self[ToolPanelIsSheetKey.self] = newValue }
    }
}

private struct PanelText: ViewModifier {
    @Environment(\.toolPanelIsSheet) private var isSheet
    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: isSheet ? 210 : nil, alignment: .leading)
    }
}

extension View {
    /// Wrapping help text: full width in a column, a fixed column in a row.
    func panelText() -> some View { modifier(PanelText()) }
}
