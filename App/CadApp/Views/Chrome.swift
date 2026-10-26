import SwiftUI
import CadKernel

/// ROADMAP.md Phase U2: everything drawn over the canvas that isn't the
/// model -- top bar, rail, view controls, the tool panel's container. All of
/// it floats in small clusters rather than full-width bars, so the canvas
/// keeps the room (UI design doc SS3: "It always gets the most room";
/// SS12: canvas >= 85% of the screen, measured by `LayoutUITests`).

/// Where the active tool's panel goes (ROADMAP.md deviation 2): floating near
/// the work on iPad, a short bottom sheet on iPhone where a floating card would
/// cover the model. Overridable in the menu so both can be tried on a device.
enum PanelStyle: String, CaseIterable, Identifiable {
    case automatic, floating, bottomSheet
    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .floating: return "Floating"
        case .bottomSheet: return "Bottom sheet"
        }
    }

    @MainActor var resolved: PanelStyle {
        guard self == .automatic else { return self }
        return UIDevice.current.userInterfaceIdiom == .pad ? .floating : .bottomSheet
    }
}

// MARK: - Top bar

/// Left cluster: the app menu. Clear, input preset, panel style live here.
struct TopBarLeading: View {
    @ObservedObject var model: AppModel
    @Binding var panelStyle: PanelStyle
    let onClear: () -> Void

    var body: some View {
        Menu {
            Button("Clear All…", role: .destructive, action: onClear)
                .disabled(model.bodies.isEmpty && model.finishedSketches.isEmpty && !model.activeSketchIsPresent)
            Button("Keyboard Shortcuts…") { model.hotkeyEditorOpen = true }
            // Plain buttons with a checkmark rather than Pickers: a Picker
            // nested in a Menu didn't reliably dismiss it under XCUITest.
            Section("Input") {
                choice("Automatic", model.inputPresetSetting == .automatic) { model.inputPresetSetting = .automatic }
                choice("Touch + Pen", model.inputPresetSetting == .touchAndPen) { model.inputPresetSetting = .touchAndPen }
                choice("Finger only", model.inputPresetSetting == .fingerOnly) { model.inputPresetSetting = .fingerOnly }
                choice("Two-finger twist orbits", model.twistOrbits) { model.twistOrbits.toggle() }
            }
            Section("Tool panel") {
                ForEach(PanelStyle.allCases) { style in
                    choice(style.title, panelStyle == style) { panelStyle = style }
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 40, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Menu")
        .accessibilityIdentifier("chrome.menu")
        .chromeCapsule()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.topLeading")
    }

    private func choice(_ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if on { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}

/// Right cluster: undo/redo always visible (doc SS12), Export, sidebar.
struct TopBarTrailing: View {
    @ObservedObject var model: AppModel
    @Binding var sidebarOpen: Bool
    let onExport: (@escaping () throws -> URL) -> Void

    var body: some View {
        HStack(spacing: 2) {
            chromeButton("magnifyingglass", "Search tools") { model.commandSearchOpen = true }
            chromeButton("arrow.uturn.backward", "Undo", enabled: model.canUndo) { model.undo() }
            chromeButton("arrow.uturn.forward", "Redo", enabled: model.canRedo) { model.redo() }
            Menu {
                Button("STEP") { onExport(model.exportSTEP) }
                Button("STL") { onExport(model.exportSTL) }
            } label: {
                Image(systemName: "square.and.arrow.up").frame(width: 40, height: 36).contentShape(Rectangle())
            }
            .disabled(model.bodies.isEmpty)
            .accessibilityLabel("Export")
            chromeButton("sidebar.right", sidebarOpen ? "Hide sidebar" : "Show sidebar", active: sidebarOpen) {
                withAnimation(.easeInOut(duration: 0.2)) { sidebarOpen.toggle() }
            }
        }
        .font(.system(size: 16, weight: .medium))
        .chromeCapsule()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.topTrailing")
    }
}

/// Centre: the units badge, or the open sketch's Finish/Cancel (doc SS5: no
/// separate "close sketch" step buried in a panel).
struct TopBarCenter: View {
    @ObservedObject var model: AppModel
    let onCancelSketch: () -> Void

    var body: some View {
        if model.activeSketchIsPresent {
            HStack(spacing: 6) {
                Button(action: onCancelSketch) {
                    Image(systemName: "xmark").frame(width: 36, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel("Cancel Sketch")
                Text(model.isEditingExistingSketch ? "Editing Sketch" : "Sketch")
                    .font(.caption.weight(.semibold))
                Button { model.finishSketch() } label: {
                    Label(model.isEditingExistingSketch ? "Update" : "Finish", systemImage: "checkmark")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel(model.isEditingExistingSketch ? "Update" : "Finish Sketch")
            }
            .padding(.horizontal, 4)
            .chromeCapsule()
        } else {
            Text("mm")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.secondary.opacity(0.3)))
                .allowsHitTesting(false)
                .accessibilityLabel("Units: millimetres")
        }
    }
}

// MARK: - Rail

/// The slim icon rail: four groups, each opening a flyout (doc SS3/SS6).
/// Listing comes from `ToolRegistry`, so the rail and (U3) the Smart menu
/// reach the same tools.
struct ToolRail: View {
    @ObservedObject var model: AppModel
    @Binding var openGroup: RailGroup?

    static let width: CGFloat = 48

    var body: some View {
        VStack(spacing: 4) {
            ForEach(RailGroup.allCases, id: \.self) { group in
                let enabled = !RailFlyout.tools(for: group, model: model).isEmpty
                Button {
                    openGroup = openGroup == group ? nil : group
                } label: {
                    Image(systemName: Self.icon(group, model: model))
                        .font(.system(size: 19, weight: .medium))
                        .frame(width: 40, height: 40)
                        .foregroundStyle(openGroup == group ? Color.white : Color.primary)
                        .background(openGroup == group ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.3)
                .accessibilityLabel(Self.title(group))
                .accessibilityIdentifier("rail.\(group.rawValue)")
            }
        }
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.25)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.rail")
    }

    static func title(_ group: RailGroup) -> String {
        switch group {
        case .sketch: return "Sketch"
        case .create: return "Create"
        case .modify: return "Modify"
        case .arrange: return "Arrange"
        }
    }

    /// While sketching, the Sketch group shows the armed pen.
    static func icon(_ group: RailGroup, model: AppModel) -> String {
        switch group {
        case .sketch:
            if model.activeSketchIsPresent, let pen = model.interaction.drawTool {
                return ToolRegistry.spec(pen.toolID).icon
            }
            return "pencil.and.outline"
        case .create: return "plus.square"
        case .modify: return "hammer"
        case .arrange: return "arrow.up.and.down.and.arrow.left.and.right"
        }
    }
}

/// One group's tools, next to the rail.
struct RailFlyout: View {
    @ObservedObject var model: AppModel
    let group: RailGroup
    let close: () -> Void

    static func tools(for group: RailGroup, model: AppModel) -> [ToolSpec] {
        ToolRegistry.tools(in: group, context: model.toolContext).filter { AppModel.implementedTools.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ToolRail.title(group).uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.top, 4)
            let tools = Self.tools(for: group, model: model)
            let showsSelect = group == .sketch && model.activeSketchIsPresent
            // A long list (the sketch tools, U9) goes in two columns: one
            // column ran off the bottom of a landscape phone.
            let columns = tools.count + (showsSelect ? 1 : 0) > 7 ? 2 : 1
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(164), spacing: 2), count: columns), alignment: .leading, spacing: 2) {
                if showsSelect {
                    row(icon: "cursorarrow", title: "Select", id: "select", enabled: true, active: model.toolMode == .none) {
                        model.selectTool(.none)
                    }
                }
                ForEach(tools) { tool in
                    row(icon: tool.icon, title: tool.title, id: tool.id.rawValue,
                        enabled: model.canInvoke(tool.id), active: isActive(tool.id)) {
                        model.invoke(tool.id)
                    }
                }
            }
        }
        .padding(6)
        .fixedSize()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.25)))
        .shadow(radius: 6)
    }

    private func isActive(_ id: ToolID) -> Bool {
        if let pen = SketchDrawTool(id) { return model.interaction.drawTool == pen }
        if id == .extrude || id == .revolve {
            return model.activeSketchIsPresent && (id == .extrude) == (model.sketchOpMode == .extrude)
        }
        return model.activeTool == id
    }

    private func row(icon: String, title: String, id: String, enabled: Bool, active: Bool,
                     action: @escaping () -> Void) -> some View {
        Button {
            action()
            close()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 22)
                Text(title).font(.callout)
                Spacer()
            }
            .padding(.horizontal, 8).frame(height: 38)
            .foregroundStyle(active ? Color.white : Color.primary)
            .background(active ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(title)
        .accessibilityIdentifier("tool.\(id)")
    }
}

// MARK: - View controls (doc SS8)

struct ViewControls: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: CameraControl

    var body: some View {
        HStack(spacing: 2) {
            chromeButton("house", "Home") { model.goHome() }
            Menu {
                ForEach(StandardView.allCases, id: \.self) { view in
                    Button(view.title) { model.showStandardView(view) }
                }
            } label: {
                Image(systemName: "cube").frame(width: 40, height: 36).contentShape(Rectangle())
            }
            .accessibilityLabel("Views")
            Button { model.setOrthographic(!camera.isOrthographic) } label: {
                Text(camera.isOrthographic ? "Ortho" : "Persp")
                    .font(.caption.weight(.semibold))
                    .frame(width: 48, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(camera.isOrthographic ? "Orthographic" : "Perspective")
        }
        .font(.system(size: 16, weight: .medium))
        .chromeCapsule()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.viewControls")
    }
}

/// Selection filter (U10) and section view (U11), above the view controls.
struct ViewOptions: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 2) {
            SelectionFilterButton(model: model)
            chromeButton("square.split.diagonal", model.section == nil ? "Section" : "End section",
                         active: model.section != nil) { model.toggleSection() }
        }
        .font(.system(size: 16, weight: .medium))
        .chromeCapsule()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.viewOptions")
    }
}

/// While a section is on: which axis it cuts across and which side it keeps
/// (ROADMAP.md Phase U11). Its offset is the arrow on the plane.
struct SectionControls: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let section = model.section {
            HStack(spacing: 2) {
                Text("Section").font(.caption.weight(.semibold)).padding(.leading, 10)
                ForEach(0..<3, id: \.self) { axis in
                    Button { model.setSectionAxis(axis) } label: {
                        Text(["X", "Y", "Z"][axis]).font(.caption.weight(.semibold)).frame(width: 30, height: 32)
                            .foregroundStyle(section.axis == axis ? Color.white : Color.primary)
                            .background(section.axis == axis ? Color.accentColor : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Section \(["X", "Y", "Z"][axis])")
                }
                chromeButton("arrow.left.arrow.right", "Flip section") { model.flipSection() }
                // U12 (UI design doc SS8): only the cut, bodies hidden.
                chromeButton(section.sectionOnly ? "square.fill.on.square" : "square.on.square.dashed",
                             section.sectionOnly ? "Show bodies" : "Section only", active: section.sectionOnly) {
                    model.section?.sectionOnly.toggle()
                }
            }
            .padding(.horizontal, 2)
            .chromeCapsule()
        }
    }
}

// MARK: - Tool panel container (deviation 2)

struct ToolPanelContainer: View {
    @ObservedObject var model: AppModel
    let style: PanelStyle
    /// Where the work is on screen when the panel opened, if known.
    let anchor: CGPoint?
    /// The free area of the canvas (inside the chrome).
    let free: CGRect
    /// The content's own height: the panel hugs it, up to a cap, and scrolls
    /// past that -- a fixed-height sheet left short panels mostly empty and
    /// cut long ones off (the surface chooser's plane buttons fell below the
    /// fold of a 150pt sheet).
    @State private var contentHeight: CGFloat = 120

    static let floatingWidth: CGFloat = 300

    private struct HeightKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    private struct WidthKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }
    @State private var contentWidth: CGFloat = 300

    var body: some View {
        if ToolPanelContent.isShowing(model) {
            let sheet = style == .bottomSheet
            let measured = ToolPanelContent(model: model)
                .environment(\.toolPanelIsSheet, sheet)
                .padding(sheet ? 10 : 12)
                .frame(maxWidth: sheet ? nil : .infinity, alignment: .leading)
                .background(GeometryReader { g in
                    Color.clear
                        .preference(key: HeightKey.self, value: g.size.height)
                        .preference(key: WidthKey.self, value: g.size.width)
                })
            let panel = Group {
                if sheet {
                    ScrollView(.horizontal, showsIndicators: false) { measured }
                } else {
                    ScrollView { measured }
                }
            }
            .onPreferenceChange(HeightKey.self) { contentHeight = $0 }
            .onPreferenceChange(WidthKey.self) { contentWidth = $0 }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.25)))
            .shadow(radius: 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("toolPanel")

            if sheet {
                // One short row along the bottom: iPhone landscape is short,
                // and a tall sheet covers the middle of the model, which is
                // exactly where the next tap goes.
                let height = min(contentHeight, 130)
                let width = min(contentWidth, free.width)
                panel
                    .frame(width: width, height: height)
                    .position(x: free.minX + width / 2, y: free.maxY - height / 2)
            } else {
                let height = min(contentHeight, min(420, free.height))
                // Beside the work -- right of it if there's room, else left --
                // and never off the free canvas.
                let a = anchor ?? CGPoint(x: free.maxX - Self.floatingWidth / 2, y: free.minY + height / 2)
                let right = a.x + 40 + Self.floatingWidth / 2
                let x = right + Self.floatingWidth / 2 <= free.maxX ? right : a.x - 40 - Self.floatingWidth / 2
                let cx = min(max(x, free.minX + Self.floatingWidth / 2), free.maxX - Self.floatingWidth / 2)
                let cy = min(max(a.y, free.minY + height / 2), free.maxY - height / 2)
                panel
                    .frame(width: Self.floatingWidth, height: height)
                    .position(x: cx, y: cy)
            }
        }
    }
}

// MARK: - Status

/// A message with nowhere else to go -- a sketch closed by undo, a constraint
/// that wasn't applied -- under the top bar until dismissed. (While a sketch
/// is open its panel shows these instead.)
struct StatusToast: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if !model.activeSketchIsPresent, let message = model.sketchErrorMessage {
            HStack(spacing: 8) {
                Text(message)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Button { model.sketchErrorMessage = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Dismiss")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: 420)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.orange.opacity(0.6)))
        }
    }
}

// MARK: - Shared chrome styling

extension View {
    func chromeCapsule() -> some View {
        background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.secondary.opacity(0.25)))
    }
}

@MainActor
func chromeButton(_ icon: String, _ label: String, enabled: Bool = true, active: Bool = false,
                  action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: icon)
            .frame(width: 40, height: 36)
            .foregroundStyle(active ? Color.accentColor : Color.primary)
            // A plain button hit-tests only the glyph's drawn pixels; an
            // outline glyph like `sidebar.right` is hollow in the middle, so
            // a tap on its centre missed. The whole cell is the target.
            .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .opacity(enabled ? 1 : 0.35)
    .accessibilityLabel(label)
}
