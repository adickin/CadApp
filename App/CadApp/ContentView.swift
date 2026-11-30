import SwiftUI
import CadKernel

/// ROADMAP.md Phase U2: the canvas fills the screen and everything else floats
/// over it in small clusters (UI design doc SS3) -- top bar, slim rail with
/// flyouts, view controls, the tool panel, the Outliner/History sidebar. Before
/// U2 a 112pt rail and a 250pt inspector sat beside the canvas, leaving it
/// ~57% of an iPhone 14 Pro's landscape screen.
struct ContentView: View {
    @StateObject private var model: AppModel

    /// `model`: the app tests host the real view around a model of their own.
    init(model: AppModel? = nil) {
        _model = StateObject(wrappedValue: model ?? AppModel())
    }
    /// The overlays the renderer re-projects as the camera moves. Held, not
    /// observed (U13): as `@StateObject`s here, each of their per-frame
    /// updates re-ran this whole view -- the chrome, and `MetalView`'s
    /// update -- 60 times a second while anything was on the canvas. Only
    /// the layer that draws each one observes it now.
    @State private var overlays = Overlays()
    private var labelOverlay: SketchLabelOverlay { overlays.label }
    private var handleOverlay: DragHandleOverlay { overlays.handle }
    private var moveOverlay: MoveHandleOverlay { overlays.move }
    private var ringOverlay: RotateRingOverlay { overlays.ring }
    private var measureOverlay: MeasureLabelOverlay { overlays.measure }
    private var anchorOverlay: SelectionAnchorOverlay { overlays.anchor }
    private var pivotOverlay: PivotOverlay { overlays.pivot }
    private var glyphOverlay: GlyphOverlay { overlays.glyph }
    private var boxOverlay: BoxSelectOverlay { overlays.box }
    /// ROADMAP.md Phase 5h: lets a dimension label's drag gesture convert
    /// its own screen position to a sketch-plane point, same unprojection
    /// raw touches already use -- filled in by `MetalView.updateUIView`.
    /// `@State` here only to keep one instance across body re-evaluations;
    /// see `SketchPlaneUnprojector` for why it isn't a `@State` closure.
    @State private var unprojector = SketchPlaneUnprojector()
    @State private var shareURL: URL?
    /// The file an export just wrote into Exports (Files), for its alert.
    @State private var savedExport: URL?
    @State private var exportError: String?
    @State private var confirmingClear = false
    @State private var confirmingDiscardSketch = false
    @State private var openRailGroup: RailGroup?
    @State private var sidebarPage: Sidebar.SidebarPage = .outliner
    /// Where the work was on screen when the tool panel last opened -- the
    /// floating panel is placed beside it once, not chased every frame.
    @State private var panelAnchor: CGPoint?
    @AppStorage("sidebarOpen") private var sidebarOpen = false
    /// Bumped on rotation: which side the notch is on decides the margins.
    @State private var orientationTick = 0
    /// How far the trailing corner clusters stay in from the screen's edge
    /// when the trailing margin is given up: the rounded corner intrudes
    /// ~26 pt at the top bar's height on an iPhone 14 Pro.
    private static let cornerClearance: CGFloat = 22

    /// Whether the trailing side of a landscape iPhone has no notch (the
    /// interface is landscape-right: the notch is on the leading side).
    private var trailingIsClear: Bool {
        _ = orientationTick
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return false }
        return scene.interfaceOrientation == .landscapeRight
    }
    @AppStorage("panelStyle") private var panelStyle: PanelStyle = .automatic
    @Environment(\.scenePhase) private var scenePhase

    private static let margin: CGFloat = 8
    private static let topBarHeight: CGFloat = 36
    /// 280 was a third of a landscape iPhone (HANDOFF 6.5.9).
    private static var sidebarWidth: CGFloat { UIDevice.current.userInterfaceIdiom == .phone ? 240 : 280 }
    /// The view controls' capsule: filter, section, Home, Views (HANDOFF 6.5.4).
    private static let viewControlsWidth: CGFloat = 190

    var body: some View {
        ZStack {
            KeyCommands(model: model)
            canvas
            GeometryReader { geo in
                chrome(in: geo.size, cornerInset: trailingIsClear ? Self.cornerClearance : 0)
            }
            // Round 3 (Adam: "the right side UI can be pushed to the right
            // more"): iOS keeps the notch's margin on both sides of a
            // landscape iPhone; on the side without it the chrome comes out
            // to the edge, the corner clusters held clear of the rounded corners.
            .ignoresSafeArea(.container, edges: trailingIsClear ? .trailing : [])
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                orientationTick &+= 1
            }
        }
        // An unfinished sketch doesn't survive leaving the app -- finished
        // profiles and the document are already autosaved, only the draft
        // goes, so coming back never shows half-drawn strokes.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                model.discardUnfinishedSketch()
                model.flushAutosave()
            }
        }
        .onChange(of: panelKey) { _, _ in
            panelAnchor = anchorOverlay.point
            // On iPhone the sidebar takes a third of the width and squeezes
            // the tool panel's row (Adam, U13: "adding a box should hide the
            // menu on the right so we can see all the params"). A panel
            // opening puts it away; the sidebar button brings it back.
            // Only for a tool or a sketch: a History step's settings open
            // *from* the sidebar, which mustn't vanish from under the finger.
            if panelStyle.resolved == .bottomSheet, model.activeTool != nil || model.activeSketchIsPresent, sidebarOpen {
                withAnimation(.easeInOut(duration: 0.2)) { sidebarOpen = false }
            }
        }
        .onChange(of: model.activeSketchIsPresent) { _, _ in openRailGroup = nil }
        .confirmationDialog("Clear everything?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear All", role: .destructive) { model.clearDocument() }
        } message: {
            Text("Removes every body, sketch and plane. Undo brings it back.")
        }
        .confirmationDialog("Discard this sketch?", isPresented: $confirmingDiscardSketch, titleVisibility: .visible) {
            Button("Discard Sketch", role: .destructive) { model.cancelSketch() }
        } message: {
            Text("What you've drawn since opening it is lost.")
        }
        .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .sheet(item: Binding(
            get: { shareURL.map { IdentifiableURL(url: $0) } },
            set: { shareURL = $0?.url }
        )) { wrapped in
            ShareSheet(url: wrapped.url)
        }
        .alert("Saved to Exports", isPresented: Binding(get: { savedExport != nil }, set: { if !$0 { savedExport = nil } })) {
            Button("Share…") { shareURL = savedExport; savedExport = nil }
            Button("OK", role: .cancel) { savedExport = nil }
        } message: {
            Text("\(savedExport?.lastPathComponent ?? "") is in the Files app: \(ProjectsView.filesLocation) › Exports.")
        }
        .fullScreenCover(isPresented: $model.projectsOpen) { ProjectsView(model: model) }
    }

    /// Changes whenever the tool panel's subject changes.
    private var panelKey: String {
        "\(String(describing: model.activeTool))|\(model.activeSketchIsPresent)|\(String(describing: model.selectedExtrudeID))"
    }

    // MARK: - Canvas

    private var canvas: some View {
        MetalView(
            mesh: model.mesh,
            edges: model.edges,
            sketchPolylines: model.sketchPolylines,
            sketchTextPolylines: model.sketchTextPolylines,
            sketchPreviewPolylines: model.sketchPreviewPolylines,
            sketchDimensionLabels: model.sketchDimensionLabels,
            sketchDimensionLines: model.sketchDimensionLines,
            sketchSelectionOutlines: model.sketchSelectionOutlines,
            sketchSnapHighlight: model.sketchSnapHighlight,
            activeSketchPointPositions: model.activeSketchPointPositions,
            activeDimensionLinePositions: model.activeDimensionLinePositions,
            toolMode: model.toolMode,
            sketchDatum: model.sketchDatum,
            inputPreset: model.inputPreset,
            geometryRevision: model.meshRevision,
            onGridStepChanged: { model.gridStep = $0 },
            selectionHighlight: model.selectionHighlight,
            onTap: { hideKeyboard(); openRailGroup = nil; model.handleTap($0) },
            onPencilSeen: { model.notePencilSeen() },
            onPencilHold: { model.pencilHeld($0, at: $1) },
            onPencilDoubleTap: { model.pencilDoubleTapped() },
            onCameraDistanceChanged: { model.updateAdaptiveTessellation(cameraDistance: $0) },
            onSketchTouchBegan: { hideKeyboard(); openRailGroup = nil; model.sketchTouchBegan($0, grabbedTarget: $1) },
            onSketchTouchMoved: { model.sketchTouchMoved($0) },
            onSketchTouchEnded: { model.sketchTouchEnded($0) },
            onSketchTouchCancelled: { model.sketchTouchCancelled() },
            sketchHoverOutline: { model.sketchHoverOutline(at: $0) },
            onSketchScaleChanged: { model.sketchPlaneUnitsPerPoint = $0 },
            onSketchMetricChanged: { model.sketchScreenMetric = $0 },
            onSketchViewMetricChanged: { model.sketchViewMetric = $0 },
            selectionHitTest: { model.isPointOnSketchSelection($0, radius: $1) },
            onLabelsProjected: { labelOverlay.labels = $0 },
            dragHandles: model.dragHandles,
            onHandlesProjected: { handleOverlay.handles = $0 },
            rotateRings: model.rotateRingGeometries,
            onRingsProjected: { ringOverlay.rings = $0 },
            gizmoLines: model.gizmoLines,
            sectionPlane: model.sectionClip,
            sectionCaps: model.sectionCaps,
            sectionOnly: model.section?.sectionOnly ?? false,
            measurementLines: model.measurementLines,
            measureLabels: model.measurementLabels,
            onMeasureLabelsProjected: { measureOverlay.labels = $0 },
            moveHandles: model.moveHandleGeometries,
            onMoveHandlesProjected: { moveOverlay.handles = $0 },
            constructionPlanes: model.constructionPlaneOutlines.map { ($0.outline, $0.selected) },
            selectionAnchor: model.selectionAnchor,
            pivotPoint: model.moveToolActive && !model.pickingMovePivot ? model.movePivotWorld.map { model.f($0) } : nil,
            onPivotProjected: { pivotOverlay.point = $0 },
            onSelectionAnchorProjected: { anchorOverlay.point = $0 },
            sketchGlyphs: model.sketchGlyphs,
            onGlyphsProjected: { glyphOverlay.glyphs = $0 },
            unprojector: unprojector,
            onBoxChanged: { boxOverlay.rect = $0 },
            boxCandidates: { model.boxSelectCandidates },
            onBoxSelect: { model.applyBoxSelection($0) },
            cameraControl: model.camera
        )
        .overlay(alignment: .topLeading) {
            // ROADMAP.md Phase 5b: every sketch entity's current
            // length/radius, always visible and directly tappable --
            // replaces "precise, unmarked 3mm geometric tap" as the
            // primary way to discover/edit a dimension. Phase 5h: also
            // draggable (a line dimension only -- see `AppModel
            // .updateDimensionPlacement`'s own guard), since the raw-touch
            // grab-the-line path from Phase 5g left the label itself
            // undraggable (it's a SwiftUI view sitting on top of
            // `MetalView` and never receives a raw touch at all).
            SketchLabelLayer(overlay: labelOverlay, model: model, unprojector: unprojector)

            GlyphLayer(overlay: glyphOverlay, model: model)
            DragHandleLayer(overlay: handleOverlay, model: model, unprojector: unprojector)
                .environment(\.canvasChromeInsets, EdgeInsets(
                    // Top bar, plus the Smart menu under it with the iPhone sheet.
                    top: panelStyle.resolved == .bottomSheet ? 110 : 60, leading: 130,
                    // The iPhone tool sheet's row along the bottom, when up.
                    bottom: panelStyle.resolved == .bottomSheet && ToolPanelContent.isShowing(model) ? 170 : 60,
                    trailing: sidebarOpen ? 360 : 80))
            MoveHandleLayer(overlay: moveOverlay, model: model, unprojector: unprojector)
            RotateRingLayer(overlay: ringOverlay, model: model, unprojector: unprojector)
            PivotKnobLayer(overlay: pivotOverlay, model: model, unprojector: unprojector)
            MeasureLabelLayer(overlay: measureOverlay, model: model)
            BoxSelectLayer(overlay: boxOverlay)
        }
        // ROADMAP.md Phase 5i -- **must stay below `.overlay`**, not
        // above it. `Renderer.project` returns points in the `MTKView`'s own
        // bounds, so the overlay that positions labels with them has to be
        // laid out in exactly that rectangle. Applied *above* the overlay,
        // `ignoresSafeArea` expanded only the Metal view, leaving the overlay
        // in the un-expanded safe-area rectangle -- so every label and the
        // extrude pill drew shifted by the safe-area inset (62pt on the
        // iPhone 16 Pro simulator in landscape). Applied here, both expand
        // together and share one rectangle.
        .ignoresSafeArea()
    }

    // MARK: - Chrome

    @ViewBuilder
    private func chrome(in size: CGSize, cornerInset: CGFloat) -> some View {
        let m = Self.margin
        let top = m + Self.topBarHeight + m
        let sidebarSpace = sidebarOpen ? Self.sidebarWidth + m : 0
        let free = CGRect(x: m + ToolRail.width + m, y: top,
                          width: max(0, size.width - (m + ToolRail.width + m) - sidebarSpace - m),
                          height: max(0, size.height - top - m))
        let style = panelStyle.resolved
        // The bottom sheet shares the bottom edge with the view controls.
        let panelArea = style == .bottomSheet
            ? CGRect(x: free.minX, y: free.minY, width: max(0, free.width - Self.viewControlsWidth - m), height: free.height)
            : free

        ZStack(alignment: .topLeading) {
            // Top bar.
            HStack(alignment: .top) {
                TopBarLeading(model: model) { confirmingClear = true }
                Spacer(minLength: 8)
                TopBarTrailing(model: model, sidebarOpen: $sidebarOpen) { export($0) }
                    .padding(.trailing, cornerInset)
            }
            .padding(.horizontal, m)
            .padding(.top, m)
            .frame(width: size.width, alignment: .top)

            TopBarCenter(model: model) {
                if model.activeSketchHasContent { confirmingDiscardSketch = true } else { model.cancelSketch() }
            }
            .frame(width: size.width)
            .padding(.top, m)

            StatusToast(model: model)
                .frame(width: size.width)
                .padding(.top, top)

            // Rail, vertically centred on the leading edge, and its flyout.
            HStack(alignment: .center, spacing: m) {
                ToolRail(model: model, openGroup: $openRailGroup)
                if let group = openRailGroup {
                    RailFlyout(model: model, group: group) { openRailGroup = nil }
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            .padding(.leading, m)
            // Below the top bar (HANDOFF 6.5.8): centred in the whole height,
            // the sketch strip ran up over the top bar's ≡ menu.
            .frame(height: max(0, size.height - top - m))
            .offset(y: top)
            .animation(.easeOut(duration: 0.15), value: openRailGroup)

            // Sidebar.
            if sidebarOpen {
                Sidebar(model: model, page: $sidebarPage)
                    .frame(width: Self.sidebarWidth, height: max(0, size.height - top - m))
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.25)))
                    .offset(x: size.width - Self.sidebarWidth - m, y: top)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            // View controls, bottom-trailing (left of the sidebar when open),
            // with the section controls above them while a section is on.
            // The filter and section buttons (U10/U11) sit in their own small
            // capsule above, keeping the bottom row as narrow as before: wider,
            // it squeezed the iPhone tool sheet and the Smart menu.
            VStack(alignment: .trailing, spacing: m) {
                SectionControls(model: model)
                ViewControls(model: model, camera: model.camera)
            }
            .frame(width: size.width - sidebarSpace - m - (sidebarOpen ? 0 : cornerInset), height: size.height - m,
                   alignment: .bottomTrailing)

            let screen = CGRect(origin: .zero, size: size).insetBy(dx: m, dy: m)
            ToolPanelContainer(model: model, style: style, anchor: panelAnchor, free: panelArea, bounds: screen)

            // ROADMAP.md Phase U3: the Smart menu, on an edge of the canvas
            // (see `SmartMenu.atTop`), clear of the view controls.
            SmartMenu(model: model,
                      free: CGRect(x: free.minX, y: free.minY, width: max(0, free.width - Self.viewControlsWidth - m), height: free.height),
                      atTop: style == .bottomSheet, bounds: screen)

            // ROADMAP.md Phase U10: command search, over everything.
            if model.commandSearchOpen {
                Color.black.opacity(0.15)
                    .ignoresSafeArea()
                    .onTapGesture { model.commandSearchOpen = false }
                CommandSearchView(model: model)
                    .frame(width: size.width)
                    .padding(.top, top)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .sheet(isPresented: $model.hotkeyEditorOpen) { HotkeyEditorView(model: model) }
        .sheet(isPresented: $model.settingsOpen) { SettingsView(model: model, panelStyle: $panelStyle) }
    }

    private func export(_ makeURL: () throws -> URL) {
        do {
            savedExport = try makeURL()
        } catch {
            exportError = "\(error)"
        }
    }
}

/// The canvas overlays' models, in one box `ContentView` holds without
/// observing (see `ContentView.overlays`).
final class Overlays {
    let label = SketchLabelOverlay()
    let handle = DragHandleOverlay()
    let move = MoveHandleOverlay()
    let ring = RotateRingOverlay()
    let measure = MeasureLabelOverlay()
    let anchor = SelectionAnchorOverlay()
    let pivot = PivotOverlay()
    let glyph = GlyphOverlay()
    let box = BoxSelectOverlay()
}

/// The sketch's dimension labels: the only view that redraws when they move.
struct SketchLabelLayer: View {
    @ObservedObject var overlay: SketchLabelOverlay
    @ObservedObject var model: AppModel
    let unprojector: SketchPlaneUnprojector

    var body: some View {
        ForEach(overlay.labels) { label in
            SketchDimensionLabelButton(label: label, model: model, unprojector: unprojector)
                // ROADMAP.md Phase 6l: with a draw tool armed, a stroke that
                // starts on a label must draw, not select the label's entity.
                .allowsHitTesting(model.toolMode == .none && label.emphasized)
                // A faint label (a size nobody set, on something not
                // selected) lets a tap through to the canvas, which picks the
                // nearest line: a label covering the end of the next side
                // over picked the wrong side (Adam: "some edges, when
                // selected, select a different edge").
        }
    }
}

/// The projected selection anchor (`Renderer.onSelectionAnchorProjected`),
/// kept out of `AppModel` since it changes as the camera moves.
final class SelectionAnchorOverlay: ObservableObject {
    @Published var point: CGPoint?
}

/// The projected Move pivot (`Renderer.onPivotProjected`, U12).
final class PivotOverlay: ObservableObject {
    @Published var point: CGPoint?
}

#Preview {
    ContentView()
}
