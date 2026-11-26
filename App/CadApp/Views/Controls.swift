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

extension ShapeStyle where Self == Color {
    /// Muted text and icons on the app's frosted chrome (U13). SwiftUI's
    /// `.secondary` drawn straight onto these materials came out invisible
    /// -- every grey hint in the tool panel was laid out but never seen
    /// (found by screenshot; the UI tests, reading the accessibility tree,
    /// saw it fine). The primary colour, faded, can't vanish that way.
    static var muted: Color { Color.primary.opacity(0.65) }
}
