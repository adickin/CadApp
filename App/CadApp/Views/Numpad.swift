import SwiftUI
import CadKernel

/// ROADMAP.md Phase U3: every number in the app is typed on a numpad with a
/// built-in calculator (UI design doc SS3/SS7: "Tapping a field opens a numpad
/// with a built-in calculator"; "accept expressions such as 25+3.5 or 40/2").
/// The field shows its value; tapping it opens the pad beside it. Expressions
/// and units are `CadKernel.ExpressionEvaluator`'s. Replaces Phase 6h's
/// `NumberField` (system decimal pad, no arithmetic) and `DistancePopover`.
struct NumericField: View {
    let title: String
    @Binding var value: Double
    /// Shown after the value; "°" for an angle (whose numpad then doesn't
    /// convert length units).
    var unit = "mm"
    var onCommit: (() -> Void)?
    var showsTitle = true
    @State private var editing = false
    @Environment(\.toolPanelIsSheet) private var isSheet
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsTitle { Text(title).font(.caption).foregroundStyle(.secondary) }
            Button { editing = true } label: {
                HStack {
                    Text(NumpadView.format(value))
                        .font(.body.monospacedDigit())
                    Spacer(minLength: 4)
                    Text(unit).font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8).frame(height: 34)
                .frame(width: isSheet ? 110 : nil)
                .frame(maxWidth: isSheet ? nil : .infinity)
                .background(Color(uiColor: .systemBackground).opacity(isEnabled ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(editing ? Color.accentColor : .secondary.opacity(0.35)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(NumpadView.format(value))
            .accessibilityIdentifier("field.\(title)")
            .popover(isPresented: $editing) {
                NumpadView(title: title, initial: value, unit: unit) { newValue in
                    value = newValue
                    onCommit?()
                }
                .presentationCompactAdaptation(.popover)
            }
        }
    }
}

/// The pad itself: a running expression, its value (or why it has none),
/// digits, operators, brackets and units. The first key replaces the shown
/// value, as a selected field would; after that keys append.
struct NumpadView: View {
    let title: String
    let unit: String
    let onDone: (Double) -> Void
    @State private var text: String
    @State private var replacing = true
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    init(title: String, initial: Double, unit: String = "mm", onDone: @escaping (Double) -> Void) {
        self.title = title
        self.unit = unit
        self.onDone = onDone
        _text = State(initialValue: Self.format(initial))
    }

    /// Up to three decimals, no trailing zeros ("12", "12.5", "0.125").
    static func format(_ value: Double) -> String {
        guard value.isFinite else { return "--" }
        var s = String(format: "%.3f", value)
        while s.contains("."), s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    private var result: Result<Double, ExpressionEvaluator.Failure> {
        do { return .success(try ExpressionEvaluator.evaluate(text)) }
        catch let failure as ExpressionEvaluator.Failure { return .failure(failure) }
        catch { return .failure(.init(message: "\(error)")) }
    }

    private static let rows: [[String]] = [
        ["7", "8", "9", "÷"],
        ["4", "5", "6", "×"],
        ["1", "2", "3", "−"],
        ["0", ".", "⌫", "+"],
        ["(", ")", "cm", "in"],
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text.isEmpty ? " " : text)
                .font(.title3.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 8).frame(height: 36)
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityIdentifier("numpad.display")
            Group {
                switch result {
                case .success(let v): Text("= \(Self.format(v)) \(unit)").foregroundStyle(.secondary)
                case .failure(let f): Text(f.message).foregroundStyle(.orange)
                }
            }
            .font(.caption)
            .lineLimit(1)
            .accessibilityIdentifier("numpad.result")

            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(Self.rows, id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { key in
                            Button { press(key) } label: {
                                Text(key)
                                    .font(.body.weight(Self.isOperator(key) ? .semibold : .regular))
                                    .frame(width: 52, height: 40)
                                    .background(Self.isOperator(key) ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.14),
                                                in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(key == "⌫" ? "Delete" : key)
                            .accessibilityIdentifier("key.\(Self.keyName(key))")
                        }
                    }
                }
            }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button {
                    if case .success(let v) = result {
                        onDone(v)
                        dismiss()
                    }
                } label: {
                    Label("Set", systemImage: "checkmark").padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled({ if case .success = result { return false } else { return true } }())
                .accessibilityIdentifier("numpad.set")
            }
        }
        .padding(12)
        .frame(width: 252)
        // ROADMAP.md Phase U10: a hardware keyboard types into it too --
        // digits, operators, brackets, Delete, Return to set, Esc to cancel.
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .down) { key in typed(key) }
        .onAppear { focused = true; KeyboardState.shared.numpadsOpen += 1 }
        .onDisappear { KeyboardState.shared.numpadsOpen -= 1 }
    }

    private func typed(_ key: KeyPress) -> KeyPress.Result {
        switch key.key {
        case .return:
            if case .success(let v) = result { onDone(v); dismiss() }
            return .handled
        case .escape:
            dismiss()
            return .handled
        case .delete:
            press("⌫")
            return .handled
        default:
            break
        }
        let map: [Character: String] = ["*": "×", "x": "×", "/": "÷", "-": "−", "+": "+", "(": "(", ")": ")", ".": "."]
        guard let ch = key.characters.first else { return .ignored }
        if ch.isNumber { press(String(ch)); return .handled }
        if let key = map[ch] { press(key); return .handled }
        return .ignored
    }

    /// ASCII names for the symbol keys (XCUITest didn't find "key.−").
    static func keyName(_ key: String) -> String {
        ["÷": "divide", "×": "times", "−": "minus", "+": "plus", "⌫": "back", ".": "point"][key] ?? key
    }

    private static func isOperator(_ key: String) -> Bool { ["÷", "×", "−", "+"].contains(key) }

    private func press(_ key: String) {
        if key == "⌫" {
            if replacing { text = "" } else if !text.isEmpty { text.removeLast() }
            replacing = false
            return
        }
        // An operator right after the shown value continues from it (12 -> 12+);
        // anything else replaces it, as typing into a selected field would.
        if replacing, !Self.isOperator(key) { text = "" }
        replacing = false
        switch key {
        case "cm", "in": text += " \(key)"
        default: text += key
        }
    }
}
