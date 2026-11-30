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

/// Left cluster: the app menu -- Clear, Settings, Keyboard Shortcuts. U13:
/// the input preset, twist and panel style choices moved to Settings; they
/// were experiments' switches, not something to reach for mid-model.
struct TopBarLeading: View {
    @ObservedObject var model: AppModel
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                // Not mid-sketch: the draft would be lost.
                Button("Projects…", systemImage: "square.grid.2x2") { model.showProjects() }
                    .disabled(model.activeSketchIsPresent)
                Button("New Project", systemImage: "plus") { model.newProject() }
                    .disabled(model.activeSketchIsPresent)
                Divider()
                Button("Clear All…", role: .destructive, action: onClear)
                    .disabled(model.bodies.isEmpty && model.finishedSketches.isEmpty && !model.activeSketchIsPresent)
                Button("Settings…") { model.settingsOpen = true }
                Button("Keyboard Shortcuts…") { model.hotkeyEditorOpen = true }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Menu")
            .accessibilityIdentifier("chrome.menu")
            // The open project's name: tap for the project list.
            Button { model.showProjects() } label: {
                Text(model.projectName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    // 100 on a phone (HANDOFF 6.5.12): the top bar's middle is the sketch's.
                    .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .phone ? 100 : 140)
                    .padding(.trailing, 12)
                    .frame(height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.activeSketchIsPresent)
            .accessibilityLabel("Projects, \(model.projectName) open")
            .accessibilityIdentifier("chrome.projects")
        }
        .chromeCapsule()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.topLeading")
    }
}

/// Settings (U13): how pen and fingers divide the work, and where the tool
/// panel goes. `-openSettings` opens it at launch, for UI tests (a SwiftUI
/// `Menu` keeps XCUITest from ever seeing the app idle).
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Binding var panelStyle: PanelStyle
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Input", selection: $model.inputPresetSetting) {
                        Text("Automatic").tag(InputPresetSetting.automatic)
                        Text("Pencil draws, fingers navigate").tag(InputPresetSetting.touchAndPen)
                        Text("Fingers draw").tag(InputPresetSetting.fingerOnly)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Input")
                } footer: {
                    Text(model.inputPresetSetting == .automatic
                         ? (model.pencilSeen ? "An Apple Pencil has been used here, so it draws and fingers navigate."
                                             : "Fingers draw until an Apple Pencil is used, then the Pencil draws.")
                         : "Two fingers twist to orbit, whichever you pick.")
                }
                Section {
                    Picker("Units", selection: $model.lengthUnit) {
                        ForEach(LengthUnit.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Units")
                } footer: {
                    Text("Every length is shown and typed in this. Models are kept in millimetres.")
                }
                Section("Tool panel") {
                    Picker("Tool panel", selection: $panelStyle) {
                        ForEach(PanelStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
            chromeButton("arrow.uturn.backward", "Undo", enabled: model.undoAvailable) { model.undo() }
            chromeButton("arrow.uturn.forward", "Redo", enabled: model.redoAvailable) { model.redo() }
            Menu {
                Button("STEP") { onExport(model.exportSTEP) }
                Button("3MF (for printing)") { onExport(model.export3MF) }
                Button("STL") { onExport(model.exportSTL) }
                Button("OBJ") { onExport(model.exportOBJ) }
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

/// Centre: the units and grid step, or the open sketch's Cancel / Finish
/// (doc SS5: no separate "close sketch" step buried in a panel).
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
                // What draws (U13): the switch to the Pencil used to be silent.
                Image(systemName: model.inputPreset == .touchAndPen ? "applepencil" : "hand.point.up")
                    .font(.caption)
                    .foregroundStyle(.muted)
                    .accessibilityLabel(model.inputPreset == .touchAndPen ? "Pencil draws" : "Fingers draw")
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
            .overlay(alignment: .top) {
                // What the sketch is waiting for, under it (it was a whole
                // panel of its own, HANDOFF 6.5.1).
                if let hint = model.sketchHint {
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .fixedSize()
                        .offset(y: 40)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("sketch.hint")
                }
            }
        } else {
            // The grid's step beside the units (U13), so the grid reads as a scale.
            Text("\(LengthUnit.current.symbol) · grid \(Self.format(model.gridStep))")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.secondary.opacity(0.3)))
                .allowsHitTesting(false)
                .accessibilityLabel("Units: \(LengthUnit.current.title.lowercased()), grid \(Self.format(model.gridStep))")
                .accessibilityIdentifier("gridStep")
        }
    }

    /// The grid step in the app's unit: "10", "0.5", or "1/8" in inches.
    static func format(_ step: Double) -> String {
        let unit = LengthUnit.current
        let v = unit.fromMM(step)
        if unit == .inches, v < 1 {
            let d = Int((1 / v).rounded())
            return "1/\(d)"
        }
        return unit.format(step, decimals: v < 1 ? 1 : 0)
    }
}

// MARK: - Rail

/// The slim icon rail (doc SS3). U13: only what starts from nothing --
/// Sketch, the Create flyout (Box, Cylinder, Plane) and Measure. The Modify
/// and Arrange tools all act on a selection, so the Smart menu offers them
/// (and search and hotkeys reach them); two flyouts of mostly greyed-out
/// tools one tap deep were a second, worse route to the same place. In a
/// sketch the rail is a flat strip of the sketch tools, no flyout.
struct ToolRail: View {
    @ObservedObject var model: AppModel
    @Binding var openGroup: RailGroup?

    static let width: CGFloat = 48

    var body: some View {
        Group {
            if model.activeSketchIsPresent {
                sketchStrip
            } else {
                VStack(spacing: 4) {
                    button(icon: "pencil.and.outline", title: "Sketch", id: "rail.sketch", tool: .sketch,
                           active: model.isChoosingSurface) {
                        openGroup = nil
                        model.invoke(.sketch)
                    }
                    button(icon: "plus.square", title: "Create", id: "rail.create", active: openGroup == .create) {
                        openGroup = openGroup == .create ? nil : .create
                    }
                    button(icon: "ruler", title: "Measure", id: "rail.measure", tool: .measure, active: model.measureToolActive) {
                        openGroup = nil
                        model.invoke(.measure)
                    }
                }
                .padding(4)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.25)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.rail")
    }

    /// Select and every sketch tool, one tap each; scrolls on a short screen.
    private var sketchStrip: some View {
        let tools = ToolRegistry.tools(in: .sketch, context: .sketch).filter { AppModel.implementedTools.contains($0.id) }
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                button(icon: "cursorarrow", title: "Select", id: "tool.select", active: model.toolMode == .none) {
                    model.selectTool(.none)
                }
                ForEach(tools) { tool in
                    button(icon: tool.icon, title: tool.title, id: "tool.\(tool.id.rawValue)", tool: tool.id,
                           active: Self.isArmed(tool.id, model: model), enabled: model.canInvoke(tool.id)) {
                        model.invoke(tool.id)
                    }
                }
            }
            .padding(4)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    static func isArmed(_ id: ToolID, model: AppModel) -> Bool {
        guard let pen = model.interaction.drawTool else { return false }
        return pen.toolID == id
    }

    private func button(icon: String, title: String, id: String, tool: ToolID? = nil, active: Bool, enabled: Bool = true,
                        action: @escaping () -> Void) -> some View {
        Button { ToolHelpGate.run(action) } label: {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 40, height: 40)
                .foregroundStyle(active ? Color.white : Color.primary)
                .background(active ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
        .toolHelp(tool, hotkeys: model.hotkeyMap)
    }
}

/// The Create flyout, next to the rail.
struct RailFlyout: View {
    @ObservedObject var model: AppModel
    let group: RailGroup
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(group == .create ? "CREATE" : "SKETCH")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.muted)
                .padding(.horizontal, 8).padding(.top, 4)
            ForEach(ToolRegistry.tools(in: group, context: .model).filter { AppModel.implementedTools.contains($0.id) }) { tool in
                let enabled = model.canInvoke(tool.id)
                Button {
                    ToolHelpGate.run {
                        model.invoke(tool.id)
                        close()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: tool.icon).frame(width: 22)
                        Text(tool.title).font(.callout)
                        Spacer()
                    }
                    .padding(.horizontal, 8).frame(width: 164, height: 38)
                    .foregroundStyle(model.activeTool == tool.id ? Color.white : Color.primary)
                    .background(model.activeTool == tool.id ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.35)
                .accessibilityLabel(tool.title)
                .accessibilityIdentifier("tool.\(tool.id.rawValue)")
                .toolHelp(tool.id, hotkeys: model.hotkeyMap)
            }
        }
        .padding(6)
        .fixedSize()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.25)))
        .shadow(radius: 6)
    }
}

// MARK: - View controls (doc SS8)

struct ViewControls: View {
    @ObservedObject var model: AppModel
    @ObservedObject var camera: CameraControl

    /// One capsule (HANDOFF 6.5.4): the selection filter and section view,
    /// then Home and the Views list -- Perspective / Orthographic is the
    /// list's last item. They were two capsules stacked in the corner.
    var body: some View {
        HStack(spacing: 2) {
            SelectionFilterButton(model: model)
            chromeButton("square.split.diagonal", model.section == nil ? "Section" : "End section",
                         active: model.section != nil) { model.toggleSection() }
            Divider().frame(height: 22).padding(.horizontal, 2)
            chromeButton("house", "Home") { model.goHome() }
            Menu {
                ForEach(StandardView.allCases, id: \.self) { view in
                    Button(view.title) { model.showStandardView(view) }
                }
                Divider()
                Button(camera.isOrthographic ? "Perspective" : "Orthographic") {
                    model.setOrthographic(!camera.isOrthographic)
                }
            } label: {
                Image(systemName: "cube").frame(width: 40, height: 36).contentShape(Rectangle())
            }
            .accessibilityLabel("Views")
            .accessibilityValue(camera.isOrthographic ? "Orthographic" : "Perspective")
        }
        .font(.system(size: 16, weight: .medium))
        .chromeCapsule()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.viewControls")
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

// MARK: - Moving a panel

/// A panel the user can drag somewhere else (Adam: "it would be nice if I
/// could drag around the UI boxes that pop up"): `position(_:)` in place of
/// `.position`, plus a `PanelGrip` on the panel. Where it was dragged to is
/// kept (per panel, as an offset from where it would go by itself), and it
/// stays inside `bounds`. A double-tap on the grip puts it back.
struct MovablePanelPosition: ViewModifier {
    let base: CGPoint
    let size: CGSize
    let bounds: CGRect
    @AppStorage private var stored: String
    @State private var drag: CGSize = .zero

    init(key: String, base: CGPoint, size: CGSize, bounds: CGRect) {
        self.base = base
        self.size = size
        self.bounds = bounds
        _stored = AppStorage(wrappedValue: "", "panelOffset.\(key)")
    }

    static func offset(from stored: String) -> CGSize {
        let parts = stored.split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : .zero
    }

    private var centre: CGPoint {
        let o = Self.offset(from: stored)
        var x = base.x + o.width + drag.width, y = base.y + o.height + drag.height
        let hw = min(size.width / 2, bounds.width / 2), hh = min(size.height / 2, bounds.height / 2)
        x = min(max(x, bounds.minX + hw), bounds.maxX - hw)
        y = min(max(y, bounds.minY + hh), bounds.maxY - hh)
        return CGPoint(x: x, y: y)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.panelGrip, PanelGripActions(
                moved: { drag = $0 },
                ended: { translation in
                    // Keep what's on screen, clamped -- not what the finger overshot to.
                    drag = translation
                    let c = centre
                    stored = "\(Double(c.x - base.x)),\(Double(c.y - base.y))"
                    drag = .zero
                },
                reset: { stored = ""; drag = .zero }))
            .position(centre)
    }
}

struct PanelGripActions: @unchecked Sendable { // closures set on the main actor, called from views
    var moved: (CGSize) -> Void = { _ in }
    var ended: (CGSize) -> Void = { _ in }
    var reset: () -> Void = {}
}

private struct PanelGripKey: EnvironmentKey {
    static let defaultValue: PanelGripActions? = nil
}

extension EnvironmentValues {
    var panelGrip: PanelGripActions? {
        get { self[PanelGripKey.self] }
        set { self[PanelGripKey.self] = newValue }
    }
}

extension View {
    func movablePanel(_ key: String, at base: CGPoint, size: CGSize, in bounds: CGRect) -> some View {
        modifier(MovablePanelPosition(key: key, base: base, size: size, bounds: bounds))
    }
}

/// The handle that drags a movable panel: dots, a fingertip wide.
struct PanelGrip: View {
    @Environment(\.panelGrip) private var actions
    var vertical = false
    let id: String

    var body: some View {
        if let actions {
            Image(systemName: vertical ? "line.3.vertical" : "line.3.horizontal")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.muted)
                .frame(width: vertical ? 22 : 44, height: vertical ? 32 : 18)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { actions.moved($0.translation) }
                    .onEnded { actions.ended($0.translation) })
                .onTapGesture(count: 2) { actions.reset() }
                .accessibilityLabel("Move panel")
                .accessibilityHint("Drag to move; double-tap to put it back.")
                .accessibilityIdentifier(id)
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
    /// Where a dragged panel may go: the whole screen, inside the margins.
    var bounds: CGRect = .null
    /// The content's own height: the panel hugs it, up to a cap, and scrolls
    /// past that -- a fixed-height sheet left short panels mostly empty and
    /// cut long ones off (the surface chooser's plane buttons fell below the
    /// fold of a 150pt sheet).
    @State private var contentHeight: CGFloat = 120

    static let floatingWidth: CGFloat = 300

    /// What the panel is showing, coarsely -- a change resets its scroll.
    private var scrollIdentity: String {
        "\(String(describing: model.activeTool))|\(model.activeSketchIsPresent)|\(model.toolMode)|"
            + "\(model.selection.count)|\(String(describing: model.selectedTextID))|\(String(describing: model.editingStepID))"
    }

    private struct HeightKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    private struct WidthKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }
    @State private var contentWidth: CGFloat = 300
    /// The floating panel's content at its own width, unwrapped -- the panel
    /// hugs it (HANDOFF 6.5.3: always 300 wide, the measured content was
    /// stretched to fill it, so the measure only ever said 300).
    @State private var idealWidth: CGFloat = 300
    private struct IdealWidthKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }
    static let floatingMinWidth: CGFloat = 220
    private var floatingWidth: CGFloat { min(max(idealWidth, Self.floatingMinWidth), Self.floatingWidth) }

    var body: some View {
        if ToolPanelContent.isShowing(model) {
            let sheet = style == .bottomSheet
            let measured = ToolPanelContent(model: model)
                .environment(\.toolPanelIsSheet, sheet)
                .environment(\.inlineFieldLabels, true)
                .padding(sheet ? 10 : 12)
                .padding(.top, sheet ? 0 : 6) // room for the grip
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
            // A new subject starts scrolled to its beginning: the iPhone row
            // kept the offset it had scrolled to for a wide panel (a text
            // field with the keyboard up), so a short one that followed sat
            // off to the side and the panel looked empty (found in U13).
            .id(scrollIdentity)
            .onPreferenceChange(HeightKey.self) { contentHeight = $0 }
            .onPreferenceChange(WidthKey.self) { contentWidth = $0 }
            .background(alignment: .topLeading) {
                if !sheet {
                    ToolPanelContent(model: model)
                        .environment(\.toolPanelIsSheet, false)
                        .environment(\.inlineFieldLabels, true)
                        .padding(12)
                        .fixedSize()
                        .hidden()
                        .accessibilityHidden(true)
                        .background(GeometryReader { g in Color.clear.preference(key: IdealWidthKey.self, value: g.size.width) })
                }
            }
            .onPreferenceChange(IdealWidthKey.self) { idealWidth = $0 }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.25)))
            .overlay(alignment: sheet ? .leading : .top) {
                PanelGrip(vertical: sheet, id: "toolPanel.grip").padding(sheet ? .leading : .top, 0)
            }
            .shadow(radius: 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("toolPanel")
            let area = bounds.isNull ? free : bounds

            if sheet {
                // One short row along the bottom: iPhone landscape is short,
                // and a tall sheet covers the middle of the model, which is
                // exactly where the next tap goes.
                let height = min(contentHeight, 130)
                // The grip's 14 inside the free width: it pushed a wide row
                // under the view controls.
                let width = min(contentWidth, max(0, free.width - 14))
                panel
                    .padding(.leading, 14) // the grip's
                    .frame(width: width + 14, height: height)
                    .movablePanel("toolSheet", at: CGPoint(x: free.minX + (width + 14) / 2, y: free.maxY - height / 2),
                                  size: CGSize(width: width + 14, height: height), in: area)
            } else {
                let height = min(contentHeight, min(420, free.height))
                // Beside the work -- right of it if there's room, else left --
                // and never off the free canvas.
                let w = floatingWidth
                let a = anchor ?? CGPoint(x: free.maxX - w / 2, y: free.minY + height / 2)
                let right = a.x + 40 + w / 2
                let x = right + w / 2 <= free.maxX ? right : a.x - 40 - w / 2
                let cx = min(max(x, free.minX + w / 2), free.maxX - w / 2)
                let cy = min(max(a.y, free.minY + height / 2), free.maxY - height / 2)
                panel
                    .frame(width: w, height: height)
                    .movablePanel("toolPanel", at: CGPoint(x: cx, y: cy),
                                  size: CGSize(width: w, height: height), in: area)
            }
        }
    }
}

// MARK: - Status

/// A message with nowhere else to go -- a sketch closed by undo, a constraint
/// that wasn't applied (not while a sketch is open: its panel shows those) --
/// or a notice like the Pencil taking over drawing (U13, shown anywhere),
/// under the top bar until dismissed.
struct StatusToast: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let notice = model.notice {
            toast(notice, tint: .accentColor) { model.notice = nil }
        } else if !model.activeSketchIsPresent, let message = model.sketchErrorMessage {
            toast(message, tint: .orange) { model.sketchErrorMessage = nil }
        }
    }

    private func toast(_ text: String, tint: Color, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: dismiss) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .foregroundStyle(.muted)
                .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.6)))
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
