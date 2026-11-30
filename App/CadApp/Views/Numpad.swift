import SwiftUI
import CadKernel

/// ROADMAP.md Phase U3: every number in the app is typed on a numpad. The
/// field shows its value; tapping it opens the pad beside it.
///
/// Round 3 (Adam: "the number entry has too much in it, I can barely see the
/// Set button ... no need for + - x and the units; units should be a global
/// setting"): digits, a point, a minus and delete -- no calculator, no unit
/// keys. A length (`unit` "mm") shows and is typed in the app's unit
/// (`LengthUnit.current`, Settings) and is always stored in millimetres.
struct NumericField: View {
    let title: String
    @Binding var value: Double
    /// "mm" for a length (shown in the app's unit), "°" for an angle, "" for
    /// a plain count.
    var unit = "mm"
    var onCommit: (() -> Void)?
    var showsTitle = true
    /// Shown in place of `title`, inline and compact -- "X" for "Width (X)"
    /// in a row of three (`AxisFields`). `title` stays its name for
    /// VoiceOver, the numpad and the tests.
    var shortTitle: String? = nil
    @State private var editing = false
    @AppStorage(LengthUnit.defaultsKey) private var unitSetting = LengthUnit.millimetres.rawValue
    @Environment(\.toolPanelIsSheet) private var isSheet
    @Environment(\.inlineFieldLabels) private var inlineLabel
    @Environment(\.isEnabled) private var isEnabled

    private var lengthUnit: LengthUnit? { unit == "mm" ? (LengthUnit(rawValue: unitSetting) ?? .millimetres) : nil }
    private var shown: Double { lengthUnit.map { $0.fromMM(value) } ?? value }
    private var shownUnit: String { lengthUnit?.symbol ?? unit }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsTitle && !inlineLabel && shortTitle == nil { Text(title).font(.caption).foregroundStyle(.muted) }
            Button { editing = true } label: {
                if let shortTitle { compactLabel(shortTitle) } else { fullLabel }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(NumpadView.format(shown))
            .accessibilityIdentifier("field.\(title)")
            .popover(isPresented: $editing) {
                NumpadView(title: title, initial: shown, unit: shownUnit) { typed in
                    value = lengthUnit.map { $0.toMM(typed) } ?? typed
                    onCommit?()
                }
                .presentationCompactAdaptation(.popover)
            }
        }
    }

    /// "X 40" in a small box: one of a row of three.
    private func compactLabel(_ short: String) -> some View {
        HStack(spacing: 4) {
            Text(short).font(.caption.weight(.semibold)).foregroundStyle(.muted)
            Text(NumpadView.format(shown)).font(.callout.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 7).frame(height: 32)
        .frame(width: 76)
        .background(Color(uiColor: .systemBackground).opacity(isEnabled ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(editing ? Color.accentColor : .secondary.opacity(0.35)))
    }

    private var fullLabel: some View {
                HStack(spacing: 6) {
                    if showsTitle && inlineLabel {
                        Text(title).font(.caption).foregroundStyle(.muted).lineLimit(1).fixedSize()
                    }
                    Text(NumpadView.format(shown))
                        .font(.body.monospacedDigit())
                        .frame(maxWidth: inlineLabel ? .infinity : nil, alignment: inlineLabel ? .trailing : .leading)
                    if !inlineLabel { Spacer(minLength: 4) }
                    Text(shownUnit).font(.caption2).foregroundStyle(.muted)
                }
                .padding(.horizontal, 8).frame(height: 34)
                .frame(width: isSheet && !inlineLabel ? 110 : nil)
                .frame(minWidth: isSheet && inlineLabel ? 130 : nil)
                .fixedSize(horizontal: isSheet && inlineLabel, vertical: false)
                .frame(maxWidth: isSheet ? nil : .infinity)
                .background(Color(uiColor: .systemBackground).opacity(isEnabled ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(editing ? Color.accentColor : .secondary.opacity(0.35)))
    }
}

/// Three sizes or positions in one row, labelled X, Y and Z, the unit once
/// at the end (HANDOFF 6.5.2: one row each made a box's panel ~230 pt tall).
struct AxisFields: View {
    /// The fields' full names ("Width (X)"): what VoiceOver, the numpad and
    /// the tests call them.
    let titles: [String]
    let values: Vector3
    var unit = "mm"
    let set: (Vector3) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { axis in
                NumericField(title: titles[axis], value: Binding(get: { values[axis] }, set: { new in
                    var v = values
                    v[axis] = new
                    set(v)
                }), unit: unit, shortTitle: ["X", "Y", "Z"][axis])
            }
            Text(unit == "mm" ? LengthUnit.current.symbol : unit).font(.caption2).foregroundStyle(.muted)
        }
    }
}

extension Vector3 {
    /// The x, y or z component, by 0, 1 or 2.
    subscript(axis: Int) -> Double {
        get { axis == 0 ? x : axis == 1 ? y : z }
        set { if axis == 0 { x = newValue } else if axis == 1 { y = newValue } else { z = newValue } }
    }
}

/// The pad itself: what's typed, digits, a point, a minus (it flips the
/// sign), delete, and Set. The first key replaces the shown value, as a
/// selected field would; after that keys append.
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
        var s = String(format: "%.4f", value)
        while s.contains("."), s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    private var value: Double? { Double(text) }

    private static let digits: [[String]] = [
        ["7", "8", "9"],
        ["4", "5", "6"],
        ["1", "2", "3"],
        ["−", "0", "."],
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.caption).foregroundStyle(.muted)
                Spacer()
                Text(unit).font(.caption).foregroundStyle(.muted)
            }
            Text(text.isEmpty ? " " : text)
                .font(.title3.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 8).frame(height: 36)
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityIdentifier("numpad.display")
            HStack(alignment: .top, spacing: 6) {
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(Self.digits, id: \.self) { row in
                        GridRow {
                            ForEach(row, id: \.self) { key in
                                Button { press(key) } label: {
                                    Text(key)
                                        .font(.body)
                                        .frame(width: 48, height: 40)
                                        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(key == "−" ? "Minus" : key)
                                .accessibilityIdentifier("key.\(Self.keyName(key))")
                            }
                        }
                    }
                }
                VStack(spacing: 6) {
                    Button { press("⌫") } label: {
                        Image(systemName: "delete.left")
                            .frame(width: 56, height: 40)
                            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete")
                    .accessibilityIdentifier("key.back")
                    Button { set() } label: {
                        Image(systemName: "checkmark")
                            .font(.title3.weight(.semibold))
                            .frame(width: 56, height: 3 * 40 + 2 * 6)
                            .foregroundStyle(.white)
                            .background(Color.accentColor.opacity(value == nil ? 0.4 : 1), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(value == nil)
                    .accessibilityLabel("Set")
                    .accessibilityIdentifier("numpad.set")
                }
            }
        }
        .padding(10)
        .frame(width: 228)
        // A hardware keyboard types into it too: digits, point, minus,
        // Delete, Return to set, Esc to cancel.
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .down) { key in typed(key) }
        .onAppear { focused = true; KeyboardState.shared.numpadsOpen += 1 }
        .onDisappear { KeyboardState.shared.numpadsOpen -= 1 }
    }

    private func set() {
        guard let value else { return }
        onDone(value)
        dismiss()
    }

    private func typed(_ key: KeyPress) -> KeyPress.Result {
        switch key.key {
        case .return: set(); return .handled
        case .escape: dismiss(); return .handled
        case .delete: press("⌫"); return .handled
        default: break
        }
        guard let ch = key.characters.first else { return .ignored }
        if ch.isNumber { press(String(ch)); return .handled }
        if ch == "." { press("."); return .handled }
        if ch == "-" { press("−"); return .handled }
        return .ignored
    }

    /// ASCII names for the symbol keys (XCUITest didn't find "key.−").
    static func keyName(_ key: String) -> String {
        ["−": "minus", "⌫": "back", ".": "point"][key] ?? key
    }

    private func press(_ key: String) {
        switch key {
        case "⌫":
            if replacing { text = "" } else if !text.isEmpty { text.removeLast() }
        case "−":
            // Flips the sign of what's there (or starts a negative number).
            if replacing { text = "" }
            text = text.hasPrefix("-") ? String(text.dropFirst()) : "-" + text
        case ".":
            if replacing { text = "" }
            if !text.contains(".") { text += text.isEmpty || text == "-" ? "0." : "." }
        default:
            if replacing { text = "" }
            text += key
        }
        replacing = false
    }
}
