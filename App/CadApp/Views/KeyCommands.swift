import SwiftUI
import CadKernel

/// Whether a numpad is open (ROADMAP.md Phase U10): it takes typed keys then,
/// so the app-wide shortcuts stand aside.
@MainActor
final class KeyboardState: ObservableObject {
    static let shared = KeyboardState()
    @Published var numpadsOpen = 0
}

/// Hardware-keyboard keys (iPad with a keyboard), as invisible buttons with
/// keyboard shortcuts -- SwiftUI delivers those whatever has focus, and a
/// text field being typed into takes its keys first.
///
/// ROADMAP.md Phase U10 (UI design doc SS4/SS12): a single key per tool
/// (`ToolHotkeys`), X or Cmd-K for command search, Esc to put the pen down or
/// end the tool, Delete for the selection. Phase U9 (⚠): digits typed while
/// a line or circle is being drawn set its length or radius.
struct KeyCommands: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var keyboard = KeyboardState.shared

    private static let digitKeys: [(KeyEquivalent, String)] =
        (0...9).map { (KeyEquivalent(Character("\($0)")), "\($0)") } + [(".", ".")]

    /// Every letter some tool uses, in either context, plus X -- from the
    /// user's own keys (U12), so a remapped letter works at once.
    private var letters: [Character] { Array(model.hotkeyMap.allKeys.union(ToolHotkeys.reserved)).sorted() }

    var body: some View {
        // Search's own field and an open numpad take the keys meanwhile.
        let standAside = keyboard.numpadsOpen > 0 || model.commandSearchOpen || model.hotkeyEditorOpen
        ZStack {
            ForEach(Self.digitKeys, id: \.1) { key, name in
                // No title: these are keys, not something to find on screen.
                Button { model.typeDuringStroke(name) } label: { Color.clear }
                    .keyboardShortcut(key, modifiers: [])
                    .disabled(standAside)
            }
            ForEach(letters, id: \.self) { letter in
                Button { model.hotkey(letter) } label: { Color.clear }
                    .keyboardShortcut(KeyEquivalent(letter), modifiers: [])
                    .disabled(standAside)
            }
            Button { model.deleteKey() } label: { Color.clear }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(standAside)
            Button { model.returnKey() } label: { Color.clear }
                .keyboardShortcut(.return, modifiers: [])
                .disabled(standAside)
            Button { model.commandSearchOpen = true } label: { Color.clear }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(standAside)
            // Esc works with search open too (it closes it). Not confirmed:
            // the simulator's synthesized Esc reaches neither this nor the
            // search field's own handler (ROADMAP.md U10, still open).
            Button { model.escapeKey() } label: { Color.clear }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(keyboard.numpadsOpen > 0)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Command search (ROADMAP.md Phase U10; UI design doc SS4: "command search
/// (X)"): every tool for where the user is -- model or sketch -- by name,
/// with its key; tools the selection doesn't fit are ghosted. Return runs the
/// first one that can run.
struct CommandSearchView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let results = CommandSearch.results(for: query, context: model.toolContext)
            .filter { AppModel.implementedTools.contains($0.id) }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search tools", text: $query)
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit {
                        if let first = results.first(where: { model.canInvoke($0.id) }) { run(first.id) }
                    }
                    .accessibilityIdentifier("search.field")
                    .onKeyPress(.escape) {
                        model.commandSearchOpen = false
                        return .handled
                    }
                Button("Close") { model.commandSearchOpen = false }.font(.caption)
            }
            .padding(10)
            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 9))
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(results) { tool in
                        let enabled = model.canInvoke(tool.id)
                        Button { run(tool.id) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: tool.icon).frame(width: 22)
                                Text(tool.title).font(.callout)
                                Spacer()
                                if let key = ToolHotkeys.key(for: tool.id, map: model.hotkeyMap) {
                                    Text(String(key).uppercased())
                                        .font(.caption.monospaced())
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                                }
                            }
                            .padding(.horizontal, 8).frame(height: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!enabled)
                        .opacity(enabled ? 1 : 0.35)
                        .accessibilityLabel(tool.title)
                        .accessibilityIdentifier("search.\(tool.id.rawValue)")
                    }
                }
            }
            .frame(maxHeight: 260)
        }
        .padding(10)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.25)))
        .shadow(radius: 10)
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commandSearch")
    }

    private func run(_ tool: ToolID) {
        model.commandSearchOpen = false
        model.invoke(tool)
    }
}

/// Selection filters (ROADMAP.md Phase U10): faces / edges / bodies.
struct SelectionFilterButton: View {
    @ObservedObject var model: AppModel
    @State private var open = false

    var body: some View {
        let filter = model.selectionFilter
        chromeButton(filter.isAll ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill",
                     "Selection filter", active: !filter.isAll) { open = true }
            .popover(isPresented: $open) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Taps pick").font(.caption).foregroundStyle(.secondary)
                    toggle("Faces", "square", filter.faces) { model.setFilter(faces: !filter.faces) }
                    toggle("Edges", "line.diagonal", filter.edges) { model.setFilter(edges: !filter.edges) }
                    toggle("Bodies", "cube", filter.bodies) { model.setFilter(bodies: !filter.bodies) }
                }
                .padding(12)
                .frame(width: 180)
                .presentationCompactAdaptation(.popover)
            }
    }

    private func toggle(_ title: String, _ icon: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon).frame(width: 20)
                Text(title)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
            }
            .padding(.horizontal, 6).frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "on" : "off")
        .accessibilityIdentifier("filter.\(title.lowercased())")
    }
}

/// The box being dragged out (ROADMAP.md Phase U10 ⚠), kept out of `AppModel`
/// since it changes with every touch sample.
final class BoxSelectOverlay: ObservableObject {
    @Published var rect: CGRect?
}

struct BoxSelectLayer: View {
    @ObservedObject var overlay: BoxSelectOverlay

    var body: some View {
        if let rect = overlay.rect {
            Rectangle()
                .fill(Color.accentColor.opacity(0.12))
                .overlay(Rectangle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
        }
    }
}

/// Keyboard shortcuts (ROADMAP.md Phase U12; UI design doc SS12: hotkeys
/// "remappable later"): every tool with its key, model and sketch apart. Tap
/// a tool, then type a letter; a letter another tool had swaps with it.
struct HotkeyEditorView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: ToolID?
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                section("Model", context: .model)
                section("Sketch", context: .sketch)
                Section {
                    Text("X always opens command search. Keys only act when the tool can run.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Keyboard Shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset All") { model.hotkeyMap = .defaults; editing = nil }
                        .disabled(model.hotkeyMap == .defaults)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func section(_ title: String, context: ToolContext) -> some View {
        Section(title) {
            ForEach(ToolRegistry.all.filter { $0.context == context && AppModel.implementedTools.contains($0.id) }) { tool in
                row(tool)
            }
        }
    }

    @ViewBuilder
    private func row(_ tool: ToolSpec) -> some View {
        HStack(spacing: 10) {
            Image(systemName: tool.icon).frame(width: 22)
            Text(tool.title)
            Spacer()
            if editing == tool.id {
                TextField("Letter", text: $typed)
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .frame(width: 64)
                    .onChange(of: typed) { _, new in
                        guard let c = new.last else { return }
                        model.hotkeyMap.assign(c, to: tool.id)
                        editing = nil
                        typed = ""
                    }
                    .onAppear { focused = true }
                    .accessibilityIdentifier("hotkey.field")
                Button("None") { model.hotkeyMap.assign(nil, to: tool.id); editing = nil }
                    .font(.caption)
            } else {
                Button {
                    typed = ""
                    editing = tool.id
                } label: {
                    Text(model.hotkeyMap.key(for: tool.id).map { String($0).uppercased() } ?? "—")
                        .font(.callout.monospaced())
                        .frame(minWidth: 28)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(tool.title) key")
                .accessibilityIdentifier("hotkey.\(tool.id.rawValue)")
            }
        }
    }
}
