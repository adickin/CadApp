import SwiftUI
import CadKernel

/// Hardware-keyboard keys (iPad with a keyboard), as invisible buttons with
/// keyboard shortcuts -- SwiftUI delivers those whatever has focus, and a
/// text field being typed into takes its keys first.
///
/// ROADMAP.md Phase U9 (⚠ prototype, UI design doc SS5: "typing a length
/// while a line is being placed"): digits typed while a line or circle is
/// being drawn set its length or radius.
struct KeyCommands: View {
    @ObservedObject var model: AppModel

    private static let strokeKeys: [(KeyEquivalent, String)] =
        (0...9).map { (KeyEquivalent(Character("\($0)")), "\($0)") } + [(".", "."), (.delete, "delete")]

    var body: some View {
        ZStack {
            ForEach(Self.strokeKeys, id: \.1) { key, name in
                // No title: these are keys, not something to find on screen.
                Button { model.typeDuringStroke(name) } label: { Color.clear }
                    .keyboardShortcut(key, modifiers: [])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
