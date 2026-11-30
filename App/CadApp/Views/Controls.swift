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
                    // In the iPhone row each option is as wide as its words
                    // (HANDOFF 6.5.6: the control was a fixed 210 pt, so
                    // Corner / Centre took as much row as three options).
                    .padding(.horizontal, isSheet ? 10 : 0)
                    .frame(minWidth: isSheet ? 44 : nil, maxWidth: isSheet ? nil : .infinity, minHeight: 32)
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
        .fixedSize(horizontal: isSheet, vertical: false)
    }
}

/// A compact drop-down: the current choice and a chevron; a tap opens a
/// short list beside it (Adam: "the menu that pops up for extrude or fillet is
/// huge and wastes space -- maybe a drop-down to pick extrude/cut or
/// fillet/chamfer"). A popover of plain buttons rather than a SwiftUI `Menu`:
/// a `Menu` keeps XCUITest from ever seeing the app idle (`Chrome.swift`),
/// so nothing in one could be tested. `actions` are one-tap commands after
/// the choices (Cut Through).
struct Dropdown<Value: Hashable>: View {
    struct Item: Identifiable {
        let value: Value
        let title: String
        var icon: String?
        var id: Value { value }
    }

    struct Action: Identifiable {
        let title: String
        var icon: String?
        let identifier: String
        let run: () -> Void
        var id: String { identifier }
    }

    /// What the control is for, for VoiceOver ("Result", "Direction").
    let label: String
    @Binding var selection: Value
    let items: [Item]
    var actions: [Action] = []
    /// Only the current item's icon on the button -- the list has the words.
    var iconOnly = false
    let identifier: String
    /// Shown on the button in place of the current choice ("Aa" for a font).
    var buttonTitle: String? = nil
    @State private var open = false

    var body: some View {
        let current = items.first { $0.value == selection }
        Button { open = true } label: {
            HStack(spacing: 4) {
                if let buttonTitle {
                    Text(buttonTitle).lineLimit(1)
                } else {
                    if let icon = current?.icon { Image(systemName: icon) }
                    if !iconOnly || current?.icon == nil { Text(current?.title ?? label).lineLimit(1) }
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.muted)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 9).frame(height: 34)
            .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(current?.title ?? "")
        .accessibilityIdentifier(identifier)
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 0) {
                // A long list (fonts) scrolls; a short one is just its rows.
                let list = ForEach(items) { item in
                    row(item.title, icon: item.icon, checked: item.value == selection,
                        identifier: "\(identifier).\(item.title)") {
                        selection = item.value
                        open = false
                    }
                }
                if items.count > 8 {
                    ScrollView { VStack(alignment: .leading, spacing: 0) { list } }.frame(maxHeight: 320)
                } else {
                    list
                }
                if !actions.isEmpty {
                    Divider().padding(.vertical, 4)
                    ForEach(actions) { action in
                        row(action.title, icon: action.icon, checked: false, identifier: action.identifier) {
                            open = false
                            action.run()
                        }
                    }
                }
            }
            .padding(6)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func row(_ title: String, icon: String?, checked: Bool, identifier: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.caption.weight(.bold)).opacity(checked ? 1 : 0)
                if let icon { Image(systemName: icon).frame(width: 18) }
                Text(title)
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .padding(.vertical, 8).padding(.horizontal, 8)
            .frame(minWidth: 170, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(checked ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Tool panel layout (ROADMAP.md Phase U2)

private struct InlineFieldLabelsKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ToolPanelIsSheetKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Number fields carry their label inside, before the value, rather than
    /// on a line of its own above (the tool panel: 16 pt a field saved).
    var inlineFieldLabels: Bool {
        get { self[InlineFieldLabelsKey.self] }
        set { self[InlineFieldLabelsKey.self] = newValue }
    }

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
            // A short hint as wide as it is; a long one wraps at 210 (it was
            // always 210, HANDOFF 6.5.6).
            .frame(maxWidth: isSheet ? 210 : nil, alignment: .leading)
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

// MARK: - Tool help on a long press (ROADMAP.md U13 round 3)

/// A long press on a tool button shows what the tool does and how to use it
/// (Adam: "if I click and hold a tool it should pop up what it does").
/// The press also swallows the tap its release would make, so holding a
/// tool to read about it doesn't start it.
@MainActor
enum ToolHelpGate {
    private static var suppressUntil = Date.distantPast

    static func noteLongPress() { suppressUntil = Date().addingTimeInterval(1.0) }

    /// Runs a tool button's action unless a long press just showed help.
    static func run(_ action: () -> Void) {
        guard Date() >= suppressUntil else { return }
        action()
    }
}

private struct ToolHelpModifier: ViewModifier {
    let tool: ToolID?
    let hotkeys: HotkeyMap
    @State private var showing = false

    func body(content: Content) -> some View {
        if let tool {
            content
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                    ToolHelpGate.noteLongPress()
                    showing = true
                })
                .popover(isPresented: $showing) {
                    ToolHelpView(tool: tool, key: ToolHotkeys.key(for: tool, map: hotkeys))
                        .presentationCompactAdaptation(.popover)
                }
                .accessibilityHint(ToolHelp.entry(for: tool).summary)
        } else {
            content
        }
    }
}

extension View {
    /// Long-press help for `tool` (nil: none).
    func toolHelp(_ tool: ToolID?, hotkeys: HotkeyMap = .defaults) -> some View {
        modifier(ToolHelpModifier(tool: tool, hotkeys: hotkeys))
    }
}

/// The help card: the tool's picture, name, what it does, and the steps.
struct ToolHelpView: View {
    let tool: ToolID
    let key: Character?
    @State private var appeared = false

    var body: some View {
        let spec = ToolRegistry.spec(tool)
        let help = ToolHelp.entry(for: tool)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: spec.icon)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 52, height: 52)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .symbolEffect(.bounce, value: appeared)
                VStack(alignment: .leading, spacing: 2) {
                    Text(spec.title).font(.headline)
                    if let key { Text("Key: \(String(key).uppercased())").font(.caption).foregroundStyle(.muted) }
                }
            }
            Text(help.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(help.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(index + 1).").font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(Color.accentColor)
                        Text(step).font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 280, alignment: .leading)
        .onAppear { appeared = true }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("toolHelp.\(tool.rawValue)")
    }
}
