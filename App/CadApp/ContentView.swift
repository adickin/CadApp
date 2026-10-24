import SwiftUI
import CadKernel

struct ContentView: View {
    @StateObject private var model = AppModel()
    @StateObject private var labelOverlay = SketchLabelOverlay()
    @State private var shareURL: URL?
    @State private var exportError: String?
    /// ROADMAP.md Phase 5h: lets a dimension label's drag gesture convert
    /// its own screen position to a sketch-plane point, same unprojection
    /// raw touches already use -- filled in by `MetalView.updateUIView`.
    /// `@State` here only to keep one instance across body re-evaluations;
    /// see `SketchPlaneUnprojector` for why it isn't a `@State` closure.
    @State private var unprojector = SketchPlaneUnprojector()
    @State private var inspector: InspectorTool = .none
    @State private var inspectorTab: InspectorTab = .tool
    @State private var confirmingClear = false
    /// Either side panel can be slid away to give the model the whole screen.
    @AppStorage("railVisible") private var railVisible = true
    @AppStorage("inspectorVisible") private var inspectorVisible = true
    @StateObject private var handleOverlay = ExtrudeHandleOverlay()
    @StateObject private var moveOverlay = MoveHandleOverlay()
    @StateObject private var measureOverlay = MeasureLabelOverlay()
    @Environment(\.scenePhase) private var scenePhase

    /// Which non-sketch tool the right-hand inspector is showing parameters
    /// for. Picked from the left rail; while a sketch is open the sketch
    /// inspector takes over regardless.
    private static let railWidth: CGFloat = 112
    private static let inspectorWidth: CGFloat = 250

    /// ROADMAP.md Phase 6h: the right panel shows one page at a time.
    private enum InspectorTab: String, CaseIterable, Identifiable {
        case tool, features, extrusions, info
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .tool: return "slider.horizontal.3"
            case .features: return "list.bullet"
            case .extrusions: return "arrow.up.to.line"
            case .info: return "info.circle"
            }
        }
        var title: String {
            switch self {
            case .tool: return "Tool"
            case .features: return "Features"
            case .extrusions: return "Extrusions"
            case .info: return "Info"
            }
        }
    }

    private enum InspectorTool: Equatable {
        case none, box, cylinder, filletChamfer, combine, move, measure
    }

    var body: some View {
        HStack(spacing: 0) {
            if railVisible {
                toolRail
                    .transition(.move(edge: .leading))
            }

            MetalView(
                mesh: model.mesh,
                edges: model.edges,
                sketchPolylines: model.sketchPolylines,
                sketchDimensionLabels: model.sketchDimensionLabels,
                sketchDimensionLines: model.sketchDimensionLines,
                sketchSelectedRegionOutline: model.selectedRegionOutline ?? model.selectedEntityOutline,
                sketchSnapHighlight: model.sketchSnapHighlight,
                activeSketchPointPositions: model.activeSketchPointPositions,
                activeDimensionLinePositions: model.activeDimensionLinePositions,
                toolMode: model.toolMode,
                sketchDatum: model.sketchDatum,
                onPick: { hideKeyboard(); model.handlePick($0) },
                onCameraDistanceChanged: { model.updateAdaptiveTessellation(cameraDistance: $0) },
                onSketchTouchBegan: { hideKeyboard(); model.sketchTouchBegan($0, grabbedTarget: $1) },
                onSketchTouchMoved: { model.sketchTouchMoved($0) },
                onSketchTouchEnded: { model.sketchTouchEnded($0) },
                onSketchTouchCancelled: { model.sketchTouchCancelled() },
                onSketchTapped: { model.sketchTapped($0) },
                onSketchScaleChanged: { model.sketchPlaneUnitsPerPoint = $0 },
                selectionHitTest: { model.isPointOnSketchSelection($0, radius: $1) },
                onLabelsProjected: { labelOverlay.labels = $0 },
                extrudeHandle: model.extrudeHandleGeometry,
                onHandleProjected: { handleOverlay.handle = $0 },
                measurementLines: model.measurementLines,
                measureLabels: model.measurementLabels,
                onMeasureLabelsProjected: { measureOverlay.labels = $0 },
                moveHandles: model.moveHandleGeometries,
                onMoveHandlesProjected: { moveOverlay.handles = $0 },
                unprojector: unprojector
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
                ForEach(labelOverlay.labels) { label in
                    SketchDimensionLabelButton(label: label, model: model, unprojector: unprojector)
                        // ROADMAP.md Phase 6l: with a draw tool armed, a
                        // stroke that starts on a label must draw, not
                        // select the label's entity.
                        .allowsHitTesting(model.toolMode == .none)
                }

                ExtrudeHandleLayer(overlay: handleOverlay, model: model, unprojector: unprojector)
                MoveHandleLayer(overlay: moveOverlay, model: model)
                MeasureLabelLayer(overlay: measureOverlay, model: model)
            }

            // ROADMAP.md Phase 5i -- **must stay below `.overlay`**, not
            // above it (where it sat through Phase 5h). `Renderer.project`
            // returns points in the `MTKView`'s own bounds, so the overlay
            // that positions labels with them has to be laid out in exactly
            // that rectangle. Applied *above* the overlay, `ignoresSafeArea`
            // expanded only the Metal view, leaving the overlay in the
            // un-expanded safe-area rectangle -- so every label and the
            // extrude pill drew shifted by the safe-area inset. Measured on
            // the iPhone 16 Pro simulator in landscape: `MTKView` at
            // (0, 0, 512, 402) in window coordinates, the overlay laid out
            // at (62, 0, 450, 381) -- a 62pt rightward shift of every label,
            // matching the offset visible in Adam's screenshot, and smaller
            // on a device with smaller insets (why it read as "worse on the
            // phone"). Applied here, both expand together and share one
            // rectangle -- re-measured as identical.
            .ignoresSafeArea()

            if inspectorVisible {
                inspectorPanel
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: railVisible)
        .animation(.easeInOut(duration: 0.22), value: inspectorVisible)
        // Units are millimetres only in v1 (`Document.units`); say so.
        .overlay(alignment: .top) {
            Text("mm")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.secondary.opacity(0.3)))
                .padding(.top, 4)
                .allowsHitTesting(false)
                .accessibilityLabel("Units: millimetres")
        }
        // The slide tabs live on the safe-area-respecting container, not on
        // the Metal view: that view extends under the camera cutout, which
        // swallowed the tab once the rail was collapsed. Padded in by the
        // open panel's own width so each tab rides its panel's edge.
        .overlay(alignment: .leading) {
            PanelTab(isOpen: railVisible, side: .leading) { railVisible.toggle() }
                .padding(.leading, railVisible ? Self.railWidth : 0)
                .animation(.easeInOut(duration: 0.22), value: railVisible)
        }
        .overlay(alignment: .trailing) {
            PanelTab(isOpen: inspectorVisible, side: .trailing) { inspectorVisible.toggle() }
                .padding(.trailing, inspectorVisible ? Self.inspectorWidth : 0)
                .animation(.easeInOut(duration: 0.22), value: inspectorVisible)
        }
        // An unfinished sketch doesn't survive leaving the app -- finished
        // profiles and the document are already autosaved, only the draft
        // goes, so coming back never shows half-drawn strokes.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.discardUnfinishedSketch() }
        }
        .confirmationDialog("Clear everything?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear All", role: .destructive) { model.clearDocument() }
        } message: {
            Text("Removes every feature, body and sketch. Undo brings it back.")
        }
        .sheet(item: Binding(
            get: { shareURL.map { IdentifiableURL(url: $0) } },
            set: { shareURL = $0?.url }
        )) { wrapped in
            ShareSheet(url: wrapped.url)
        }
    }

    // MARK: - Left tool rail

    /// Every tool lives here, always visible. A tool that can't be used right
    /// now is ghosted rather than hidden, so the rail never rearranges
    /// itself and the user can see what exists and what it's waiting on.
    private var toolRail: some View {
        let sketching = model.activeSketchIsPresent
        let hasBody = !model.bodies.isEmpty
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                railGroup("Sketch") {
                    RailButton(icon: "pencil.and.outline", title: "Sketch", enabled: !sketching,
                               active: model.isChoosingSurface) {
                        inspector = .none
                        model.startSketchFlow()
                    }
                }
                railGroup("Draw") {
                    RailButton(icon: "cursorarrow", title: "Select", enabled: sketching,
                               active: sketching && model.toolMode == .none) { model.selectTool(.none) }
                    RailButton(icon: "line.diagonal", title: "Line", enabled: sketching,
                               active: model.toolMode == .line) { model.selectTool(.line) }
                    RailButton(icon: "rectangle", title: "Rect", enabled: sketching,
                               active: model.toolMode == .rectangle) { model.selectTool(.rectangle) }
                    RailButton(icon: "circle", title: "Circle", enabled: sketching,
                               active: model.toolMode == .circle) { model.selectTool(.circle) }
                    RailButton(icon: "arrow.left.and.right", title: "Dimension", enabled: sketching,
                               active: sketching && model.pointDimensionMode) { model.togglePointDimensionMode() }
                    RailButton(icon: "minus.circle", title: "Delete",
                               enabled: sketching && model.hasSketchSelection) { model.deleteSketchSelection() }
                }
                railGroup("Solid") {
                    RailButton(icon: "arrow.up.to.line", title: "Extrude", enabled: sketching,
                               active: sketching && model.sketchOpMode == .extrude) { model.sketchOpMode = .extrude }
                    RailButton(icon: "arrow.triangle.2.circlepath", title: "Revolve", enabled: sketching,
                               active: sketching && model.sketchOpMode == .revolve) { model.sketchOpMode = .revolve }
                    RailButton(icon: "cube", title: "Box", enabled: !sketching,
                               active: inspector == .box) { inspector = .box }
                    RailButton(icon: "cylinder", title: "Cylinder", enabled: !sketching,
                               active: inspector == .cylinder) { inspector = .cylinder }
                }
                railGroup("Modify") {
                    RailButton(icon: "rectangle.roundedtop", title: "Fillet", enabled: !sketching && hasBody,
                               active: inspector == .filletChamfer && model.filletChamferKind == .fillet) {
                        model.filletChamferKind = .fillet
                        inspector = .filletChamfer
                    }
                    RailButton(icon: "triangle", title: "Chamfer", enabled: !sketching && hasBody,
                               active: inspector == .filletChamfer && model.filletChamferKind == .chamfer) {
                        model.filletChamferKind = .chamfer
                        inspector = .filletChamfer
                    }
                    RailButton(icon: "arrow.up.and.down.and.arrow.left.and.right", title: "Move",
                               enabled: !sketching && hasBody,
                               active: inspector == .move) { inspector = inspector == .move ? .none : .move }
                    RailButton(icon: "ruler", title: "Measure",
                               enabled: !sketching && hasBody,
                               active: inspector == .measure) { inspector = inspector == .measure ? .none : .measure }
                    RailButton(icon: "plus.square.on.square", title: "Combine",
                               enabled: !sketching && model.bodies.count >= 2,
                               active: inspector == .combine) { inspector = .combine }
                }
                railGroup("Document") {
                    RailButton(icon: "arrow.uturn.backward", title: "Undo", enabled: model.canUndo) { model.undo() }
                    RailButton(icon: "arrow.uturn.forward", title: "Redo", enabled: model.canRedo) { model.redo() }
                    RailButton(icon: "trash", title: "Clear",
                               enabled: hasBody || !model.finishedSketches.isEmpty || sketching) {
                        confirmingClear = true
                    }
                    RailButton(icon: "square.and.arrow.up", title: "STEP", enabled: hasBody) { export(model.exportSTEP) }
                    RailButton(icon: "square.and.arrow.up", title: "STL", enabled: hasBody) { export(model.exportSTL) }
                }
            }
            .padding(8)
        }
        .frame(width: Self.railWidth)
        .background(.regularMaterial)
    }

    private func railGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                content()
            }
        }
    }

    // MARK: - Right inspector

    /// Parameters and status for whatever is in use, plus the feature
    /// timeline. Tools themselves are on the left rail; nothing here is a
    /// tool picker.
    private var inspectorPanel: some View {
        VStack(spacing: 0) {
            SegmentedButtons(
                selection: $inspectorTab,
                options: InspectorTab.allCases.map { .init(value: $0, icon: $0.icon, accessibilityLabel: $0.title) })
            .padding([.horizontal, .top], 10)
            .padding(.bottom, 6)

            Text(inspectorTab.title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch inspectorTab {
                    case .tool: toolPage
                    case .features: featuresSection
                    case .extrusions:
                        extrudeEditor
                        if model.extrusions.isEmpty {
                            Text("No extrusions yet.").font(.caption).foregroundStyle(.secondary)
                        } else {
                            extrusionsSection
                        }
                    case .info: infoPage
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: Self.inspectorWidth)
        .background(.regularMaterial)
        // Picking a tool, starting a sketch, or selecting an extrusion
        // brings the page that shows it to the front.
        .onChange(of: inspector) { _, tool in
            model.moveToolActive = (tool == .move)
            model.measureToolActive = (tool == .measure)
            if tool != .none { inspectorTab = .tool }
        }
        .onChange(of: model.activeSketchIsPresent) { _, _ in inspectorTab = .tool }
        .onChange(of: model.isChoosingSurface) { _, choosing in if choosing { inspectorTab = .tool } }
        .onChange(of: model.selectedExtrudeID) { _, id in if id != nil { inspectorTab = .extrusions } }
    }

    @ViewBuilder
    private var toolPage: some View {
        if model.activeSketchIsPresent {
            sketchInspector
        } else if model.isChoosingSurface {
            surfaceChooser
        } else {
            switch inspector {
            case .none: idleInspector
            case .box: boxInspector
            case .cylinder: cylinderInspector
            case .filletChamfer: filletChamferSection
            case .combine: combineSection
            case .move: moveInspector
            case .measure: measureInspector
            }
        }
    }

    @ViewBuilder
    private var measureInspector: some View {
        Text("Measure").font(.headline)
        Text(model.measureMessage ?? "Tap a flat face or an edge.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 12) {
            Label("Between bodies -- tap to edit", systemImage: "circle.fill").foregroundStyle(.orange)
            Label("Same body -- fixed", systemImage: "circle.fill").foregroundStyle(.teal)
        }
        .font(.caption2)
        .labelStyle(.titleAndIcon)
        .fixedSize(horizontal: false, vertical: true)

        if !model.measurementRows.isEmpty {
            Divider()
            ForEach(model.measurementRows) { row in
                HStack {
                    Image(systemName: row.editable ? "circle.fill" : "lock.fill")
                        .foregroundStyle(row.editable ? Color.orange : Color.teal)
                        .font(.caption)
                    Text(String(format: "%.2f mm", row.value)).font(.caption.monospacedDigit())
                    Spacer()
                    Button(role: .destructive) { model.deleteMeasurement(row.id) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    @ViewBuilder
    private var moveInspector: some View {
        Text("Move").font(.headline)
        if let target = model.moveTargetDescription {
            Text("\(target) selected. Drag an arrow in the view, or type an exact offset (mm).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let offset = model.moveOffset
            NumberField(title: "X", value: Binding(get: { offset.x }, set: {
                model.setMoveOffset(Vector3(x: $0, y: offset.y, z: offset.z)) }))
            NumberField(title: "Y", value: Binding(get: { offset.y }, set: {
                model.setMoveOffset(Vector3(x: offset.x, y: $0, z: offset.z)) }))
            NumberField(title: "Z", value: Binding(get: { offset.z }, set: {
                model.setMoveOffset(Vector3(x: offset.x, y: offset.y, z: $0)) }))
            Button("Reset position") { model.setMoveOffset(.zero) }
                .buttonStyle(.bordered)
        } else {
            Text("Tap a body to select it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var infoPage: some View {
        Text("Selection").font(.headline)
        Text(model.selectionLabel ?? "(none)")
            .font(.caption)
            .foregroundStyle(model.selectionLabel == nil ? .secondary : .primary)

        if !model.finishedSketches.isEmpty {
            Divider()
            profilesSection
        }

        if let exportError {
            Text(exportError)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    // MARK: - Extrusion editing (ROADMAP.md Phase 6e)

    /// Distance and direction of the selected extrusion. The same value the
    /// drag arrow in the view changes -- typed here when it has to be exact.
    @ViewBuilder
    private var extrudeEditor: some View {
        if let step = model.selectedExtrude, case .extrude(_, _, _, let direction) = step.operation {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Extrusion").font(.headline)
                    Spacer()
                    Button("Done") { model.selectExtrude(nil) }.font(.caption)
                }
                HStack(alignment: .bottom) {
                    labeledField("Distance", value: $model.extrudeEditDistance) {
                        model.applyExtrudeDistance(model.extrudeEditDistance)
                    }
                    Button("Set") { model.applyExtrudeDistance(model.extrudeEditDistance) }
                }
                SegmentedButtons(
                    selection: Binding(get: { direction }, set: { model.setSelectedExtrudeDirection($0) }),
                    options: [
                        .init(value: .positive, title: model.selectedExtrudeIsOnFace ? "Out" : "Up"),
                        .init(value: .negative, title: model.selectedExtrudeIsOnFace ? "Into" : "Down"),
                        .init(value: .symmetric, title: "Both"),
                    ])
                Text("Or drag the arrow in the view.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    /// Every extrusion, including the cutter/joiner a Join or Cut hid inside
    /// its boolean. Tap one to select it and edit its distance.
    @ViewBuilder
    private var extrusionsSection: some View {
        Text("Extrusions").font(.headline)
        ForEach(model.extrusions) { row in
            let selected = model.selectedExtrudeID == row.id
            Button {
                model.selectExtrude(selected ? nil : row.id)
            } label: {
                HStack {
                    Image(systemName: "arrow.up.to.line")
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Self.label(for: row.step.operation)).font(.caption)
                        Text(row.role).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selected { Image(systemName: "checkmark") }
                }
                .padding(6)
                .background(selected ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
    }

    /// Step one of a sketch: pick the surface. Nothing is drawn on until one
    /// is chosen.
    @ViewBuilder
    private var surfaceChooser: some View {
        Text("Choose a surface").font(.headline)
        Text("Tap a flat face of the model, or pick a plane.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        if model.selectedFace != nil {
            Label("Face selected", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
        } else if let problem = model.faceSelectionProblem {
            Text(problem)
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        Button("Draw on Selected Face") { model.beginSketchOnSelectedFace() }
            .buttonStyle(.borderedProminent)
            .disabled(model.selectedFace == nil)

        Divider()
        Text("Planes").font(.caption).foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 6) {
            Button("Top (XY)") { model.beginSketchOnPlane(BuiltInDatum.worldXY) }
            Button("Front (XZ)") { model.beginSketchOnPlane(BuiltInDatum.worldXZ) }
            Button("Right (YZ)") { model.beginSketchOnPlane(BuiltInDatum.worldYZ) }
        }
        .buttonStyle(.bordered)

        Button("Cancel", role: .cancel) { model.cancelChoosingSurface() }
            .buttonStyle(.borderless)
            .font(.caption)
    }

    @ViewBuilder
    private var idleInspector: some View {
        Text("Tools").font(.headline)
        if let problem = model.faceSelectionProblem {
            Text(problem)
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(model.selectedFace != nil
                 ? "Face selected -- tap Sketch to draw on it."
                 : model.bodies.isEmpty
                 ? "Add a Box or Cylinder, or tap Sketch."
                 : "Tap a flat face then Sketch to draw on it, or pick a tool on the left.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let sketchErrorMessage = model.sketchErrorMessage {
            Text(sketchErrorMessage)
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var boxInspector: some View {
        Text("Box").font(.headline)
        labeledField("Width (X)", value: $model.newBoxSize.x)
        labeledField("Depth (Y)", value: $model.newBoxSize.y)
        labeledField("Height (Z)", value: $model.newBoxSize.z)
        Button("Add Box") { model.addPrimitive(.box) }
            .buttonStyle(.borderedProminent)
    }

    @ViewBuilder
    private var cylinderInspector: some View {
        Text("Cylinder").font(.headline)
        labeledField("Radius", value: $model.newCylinderRadius)
        labeledField("Height", value: $model.newCylinderHeight)
        Button("Add Cylinder") { model.addPrimitive(.cylinder) }
            .buttonStyle(.borderedProminent)
    }

    // MARK: - Features (ROADMAP.md Phase 5: the appendable feature timeline)

    /// Every body (ROADMAP.md Phase U6) with its own steps under it. Each
    /// step can be taken out (`Document.removeStep` rewires what built on
    /// it); a body can be hidden or deleted whole.
    @ViewBuilder
    private var featuresSection: some View {
        Text("Bodies").font(.headline)

        if model.bodies.isEmpty {
            Text("No bodies yet -- pick Box or Cylinder on the left.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        ForEach(model.bodyRows) { row in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(row.body.name).font(.caption.weight(.semibold))
                    Spacer()
                    Button {
                        model.setHidden(!row.body.isHidden, body: row.body)
                    } label: {
                        Image(systemName: row.body.isHidden ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(row.body.isHidden ? "Show \(row.body.name)" : "Hide \(row.body.name)")
                    Button(role: .destructive) { model.deleteBody(row.body) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Delete \(row.body.name)")
                }
                ForEach(row.steps) { step in
                    stepRow(step)
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func stepRow(_ step: FeatureStep) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(Self.label(for: step.operation))
                    .font(.caption)
                    .padding(.leading, 8)
                Spacer()
                if isSketchBased(step.operation) {
                    Button { model.editSketchFeature(step) } label: { Image(systemName: "pencil") }
                        .buttonStyle(.borderless)
                }
                Button(role: .destructive) { model.removeStep(step.nodeID) } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove step")
            }

            if let error = model.evaluationErrors[step.nodeID] {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)

                if case .fillet = step.operation {
                    Button("Try chamfer instead") { model.convertToChamfer(step.nodeID) }
                        .font(.caption2)
                }
            }

            if let diagnostic = model.evaluationDiagnostics[step.nodeID] {
                Text(diagnostic)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static func extrudeButtonTitle(for result: ExtrudeResult) -> String {
        switch result {
        case .newBody: return "Extrude Selected Face"
        case .join: return "Extrude and Join"
        case .cut: return "Cut with Selected Face"
        }
    }

    private func isSketchBased(_ operation: CadKernel.Operation) -> Bool {
        switch operation {
        case .extrude, .revolve: return true
        default: return false
        }
    }

    private static func label(for operation: CadKernel.Operation) -> String {
        switch operation {
        case .box(_, let size, _):
            return "Box \(Int(size.x))\u{00D7}\(Int(size.y))\u{00D7}\(Int(size.z))"
        case .cylinder(_, _, let radius, let height):
            return "Cylinder r=\(radius) h=\(height)"
        case .extrude(_, let region, let distance, _):
            return region == nil ? "Extrude \(distance)" : "Extrude face, \(distance)"
        case .revolve(_, _, _, let angle):
            return "Revolve \(angle)\u{00B0}"
        case .boolean(let op, _, _):
            return "Boolean \(op)"
        case .fillet(_, let radius):
            return "Fillet r=\(radius)"
        case .chamfer(_, let distance, _):
            return "Chamfer d=\(distance)"
        case .transform:
            return "Transform"
        }
    }

    // MARK: - Sketch (ROADMAP.md Phase 4, extended Phase 5: dimensioning + re-edit)

    @ViewBuilder
    private var sketchInspector: some View {
        Text(model.isEditingExistingSketch ? "Editing Sketch" : "Sketch").font(.headline)

        Text(Self.toolHint(model.toolMode))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        if let selection = model.sketchSelectionDescription {
            HStack {
                Text("Selected: \(selection)")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button(role: .destructive) { model.deleteSketchSelection() } label: {
                    Label("Delete", systemImage: "minus.circle")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }

        if model.pointDimensionMode {
            Text(model.dimensionFirstPoint == nil
                 ? "Dimension: tap a point, then a second point."
                 : "Now tap the second point.")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
        }

        if model.selectedPointDimension != nil {
            HStack(alignment: .bottom) {
                labeledField("Distance", value: $model.dimensionValue) { model.commitPointDimension() }
                Button("Set") { model.commitPointDimension() }
            }
            Button(role: .destructive) { model.deleteSelectedPointDimension() } label: {
                Label("Delete dimension", systemImage: "minus.circle").font(.caption)
            }
            .buttonStyle(.bordered)
        }

        if let selected = model.selectedSketchEntity {
            HStack(alignment: .bottom) {
                labeledField("Dimension", value: $model.dimensionValue) { model.commitDimension() }
                Button("Set") { model.commitDimension() }
            }
            .id(selected)
        }

        extrudeRevolveTool

        // The extrude/revolve choice only reappears here when re-editing
        // an already-committed feature (`editSketchFeature`) -- that
        // feature already made this choice, so re-finishing it re-applies
        // the same one. A brand-new sketch (or `editProfile`'s re-edit of
        // an unattached profile) just finishes as a plain profile; what
        // to do with it, if anything, is a separate, independent choice
        // made afterward in "Profiles" below (ROADMAP.md Phase 5b).
        if model.isEditingExistingSketch {
            SegmentedButtons(
                selection: $model.sketchOpMode,
                options: [.init(value: .extrude, title: "Extrude"), .init(value: .revolve, title: "Revolve")])

            if model.sketchOpMode == .extrude {
                labeledField("Extrude distance", value: $model.extrudeDistance)
            } else {
                labeledField("Revolve angle", value: $model.revolveAngle)
            }
        }

        HStack {
            Button(model.isEditingExistingSketch ? "Update" : "Finish Sketch") { model.finishSketch() }
                .buttonStyle(.borderedProminent)
            Button("Cancel", role: .destructive) { model.cancelSketch() }
                .buttonStyle(.bordered)
        }

        if let sketchErrorMessage = model.sketchErrorMessage {
            Text(sketchErrorMessage)
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private static func toolHint(_ mode: ToolMode) -> String {
        switch mode {
        case .none: return "Select: tap a line or shape to select it, then drag it to move or tap Delete. Drag a corner to reshape."
        case .line: return "Line: drag from start to end. Ends snap to nearby points."
        case .rectangle: return "Rect: drag from one corner to the opposite. Corners snap to nearby points."
        case .circle: return "Circle: drag from the center outward. The center snaps to nearby points."
        }
    }

    // MARK: - Extrude/Revolve tool (ROADMAP.md Phase 6a)

    /// The sketch's extrude/revolve tool, living in the sidebar rather than
    /// as a pill floating in the 3D view (which is where Phase 5c put it,
    /// and where it competed with the geometry it was sitting on top of).
    ///
    /// Ghosted until a region is actually selected: a sketch can hold
    /// several disjoint closed regions, each extrudable to its own depth, so
    /// "extrude" has no meaning until the user has said *which face*. The
    /// hint below the button says which of the two reasons it's disabled --
    /// nothing selected yet, or this sketch has no closed region at all --
    /// since a permanently greyed-out button with no explanation is the
    /// thing that makes an app feel broken.
    @ViewBuilder
    private var extrudeRevolveTool: some View {
        if !model.isEditingExistingSketch {
            Divider()

            if model.sketchOpMode == .extrude {
                labeledField("Extrude distance", value: $model.extrudeDistance)
                    .disabled(!model.canExtrudeSelectedRegion)

                // ROADMAP.md Phase 6b. Both pickers are shown for any sketch,
                // not just a face-seated one -- the same choices are just as
                // meaningful on a datum plane -- but the labels name the
                // face's own normal when there is one, since "positive" is
                // meaningless and "out of the face" is not.
                SegmentedButtons(
                    selection: $model.extrudeDirection,
                    options: [
                        .init(value: .positive, title: model.isSketchingOnAFace ? "Out" : "Up"),
                        .init(value: .negative, title: model.isSketchingOnAFace ? "Into" : "Down"),
                        .init(value: .symmetric, title: "Both"),
                    ])
                .disabled(!model.canExtrudeSelectedRegion)

                SegmentedButtons(
                    selection: $model.extrudeResult,
                    options: [
                        .init(value: .newBody, title: "New Body"),
                        .init(value: .join, title: "Join"),
                        .init(value: .cut, title: "Cut"),
                    ])
                .disabled(!model.canExtrudeSelectedRegion || model.bodies.isEmpty)

                Button(Self.extrudeButtonTitle(for: model.extrudeResult)) { model.extrudeSelectedRegion() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canExtrudeSelectedRegion)
            } else {
                labeledField("Revolve angle", value: $model.revolveAngle)
                    .disabled(!model.canExtrudeSelectedRegion)
                Button("Revolve Selected Face") { model.revolveSelectedRegion() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canExtrudeSelectedRegion)
            }

            if !model.canExtrudeSelectedRegion {
                Text(model.regionCount == 0
                     ? "No closed region yet -- a face needs a closed loop."
                     : "Tap inside a face to select it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.sketchOpMode == .extrude, model.extrudeResult == .cut,
                      model.extrudeDirection == .positive {
                // Easy to do by accident after overriding the direction, and
                // it silently produces a boolean that removes nothing.
                Text("Cutting outward from the face won't remove any material.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.regionCount > 1 {
                Text("\(model.regionCount) faces -- extrude them one at a time, each to its own depth.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Profiles: finished sketches not yet extruded/revolved (Phase 5b, trimmed Phase 5c)

    /// Secondary/fallback path for revisiting a profile finished earlier --
    /// the primary way to extrude/revolve one is now the in-viewport
    /// tap-the-area popup (ROADMAP.md Phase 5c), reached from here via Edit
    /// (`editProfile` reopens it as the active sketch, landing in Select,
    /// which immediately shows that popup again if it's still a valid
    /// closed loop). No Extrude/Revolve buttons here any more -- this list
    /// is management (see it, edit it, discard it) only.
    @ViewBuilder
    private var profilesSection: some View {
        Text("Profiles").font(.headline)

        ForEach(model.finishedSketches) { profile in
            HStack {
                Text("\(profile.entityCount) entities")
                    .font(.caption)
                Spacer()
                Button {
                    model.editProfile(profile.sketchID)
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                Button(role: .destructive) {
                    model.deleteProfile(profile.sketchID)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
        }
    }

    // MARK: - Combine two bodies (ROADMAP.md Phase U6)

    /// Pick a target and a tool body and how to combine them. U3's Smart
    /// menu offers the same on a two-body selection.
    @ViewBuilder
    private var combineSection: some View {
        Text("Combine Bodies").font(.headline)

        SegmentedButtons(
            selection: $booleanOp,
            options: [
                .init(value: .union, title: "Union"),
                .init(value: .subtract, title: "Subtract"),
                .init(value: .intersect, title: "Intersect"),
            ])

        let bodies = model.bodies
        let target = bodies.first { $0.base == combineTarget } ?? bodies.first
        let tool = bodies.first { $0.base == combineTool && $0.base != target?.base } ?? bodies.first { $0.base != target?.base }
        Text("Target").font(.caption).foregroundStyle(.secondary)
        bodyPicker(selection: target?.base) { combineTarget = $0 }
        Text(booleanOp == .subtract ? "Cut away" : "Tool").font(.caption).foregroundStyle(.secondary)
        bodyPicker(selection: tool?.base, excluding: target?.base) { combineTool = $0 }

        Button("Combine") {
            if let target, let tool { model.combine(booleanOp, target: target, tool: tool) }
        }
        .buttonStyle(.borderedProminent)
        .disabled(target == nil || tool == nil)
        .accessibilityIdentifier("combineApply")
    }

    private func bodyPicker(selection: NodeID?, excluding: NodeID? = nil, onPick: @escaping (NodeID) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(model.bodies.filter { $0.base != excluding }) { body in
                Button { onPick(body.base) } label: {
                    HStack {
                        Text(body.name).font(.caption)
                        Spacer()
                        if body.base == selection { Image(systemName: "checkmark") }
                    }
                    .padding(6)
                    .background(body.base == selection ? Color.accentColor.opacity(0.15) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Fillet/Chamfer (Phase 5)

    @ViewBuilder
    private var filletChamferSection: some View {
        Text(model.filletChamferKind == .fillet ? "Fillet" : "Chamfer").font(.headline)
        Text(model.filletTarget.map { "On \($0.name)" } ?? "Tap a body's edge or face to pick the body.")
            .font(.caption)
            .foregroundStyle(.secondary)

        labeledField(model.filletChamferKind == .fillet ? "Radius" : "Distance", value: $model.filletChamferValue)

        SegmentedButtons(
            selection: $model.edgeSelectionMode,
            options: [.init(value: .all, title: "All edges"), .init(value: .tapToSelect, title: "Tap to select")])

        if model.edgeSelectionMode == .tapToSelect {
            Text(model.pickedEdgePoints.isEmpty ? "Tap an edge in the viewport"
                 : model.pickedEdgePoints.count == 1 ? "1 edge selected" : "\(model.pickedEdgePoints.count) edges selected")
                .font(.caption)
                .foregroundStyle(model.pickedEdgePoints.isEmpty ? .secondary : .primary)
        }

        Button("Apply") { model.applyFilletOrChamfer() }
            .disabled(model.filletTarget == nil || (model.edgeSelectionMode == .tapToSelect && model.pickedEdgePoints.isEmpty))
    }

    @State private var booleanOp: BooleanOp = .subtract
    @State private var combineTarget: NodeID?
    @State private var combineTool: NodeID?

    /// `onCommit` runs when the user confirms (check button, or tapping away).
    private func labeledField(_ title: String, value: Binding<Double>, onCommit: (() -> Void)? = nil) -> some View {
        NumberField(title: title, value: value, onCommit: onCommit)
    }

    private func export(_ makeURL: () throws -> URL) {
        do {
            shareURL = try makeURL()
            exportError = nil
        } catch {
            exportError = "\(error)"
        }
    }
}

/// ROADMAP.md Phase 5d: tapping back into the 3D view (to orbit, pick, or
/// draw) didn't dismiss a numeric field's keyboard -- `MetalView` is a raw
/// `UIViewRepresentable` capturing its own touches, so SwiftUI's usual
/// "tap outside a text field" dismissal never got a chance to fire. Called
/// from `onPick`/`onSketchTouchBegan` (`ContentView.body`), which together
/// cover every kind of touch-down into the 3D view.
@MainActor
private func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

private struct IdentifiableURL: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Holds the latest screen-projected sketch dimension labels
/// (`Renderer.onLabelsProjected`, forwarded through `MetalView`) for the
/// SwiftUI `.overlay` in `ContentView.body` -- a separate `ObservableObject`
/// rather than `AppModel` state, since it's re-published every rendered
/// frame while sketching (camera tracking) and has no business being part
/// of `AppModel`'s own document/undo state.
private final class SketchLabelOverlay: ObservableObject {
    @Published var labels: [Renderer.ProjectedLabel] = []
}

/// A single dimension label -- tap to select it for numeric editing
/// (unchanged Phase 5b behavior), or drag it to reposition (ROADMAP.md
/// Phase 5h, fixed 5i). `@State private var dragAnchor` needs its own view
/// instance per label (SwiftUI gives each `ForEach` row one), which is why
/// this is a dedicated `View` rather than inlined in `ContentView.body`.
private struct SketchDimensionLabelButton: View {
    let label: Renderer.ProjectedLabel
    let model: AppModel
    let unprojector: SketchPlaneUnprojector

    /// Where this label sat when the current drag started -- `nil` when no
    /// drag is in flight, which is also how a tap is told from a drag.
    /// Load-bearing, see `currentSketchPoint`.
    @State private var dragAnchor: CGPoint?

    /// How far the finger must travel before this stops being a tap.
    private static let dragThreshold: CGFloat = 4

    var body: some View {
        Text(label.text)
            .font(.caption2)
            .foregroundStyle(.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            // Opaque, not `.thinMaterial`: the pill has to *break* the
            // dimension line it sits on for `|<---28.8--->|` to read as one
            // annotation rather than a number scribbled over a line
            // (ROADMAP.md Phase 5i). A translucent pill let the line show
            // straight through the digits.
            .background(.background, in: Capsule())
            .overlay(Capsule().strokeBorder(.tint.opacity(dragAnchor == nil ? 0.5 : 1),
                                            lineWidth: dragAnchor == nil ? 1 : 2))
            .contentShape(Capsule())
            .accessibilityAddTraits(.isButton)
            .position(label.screenPosition)
            // ROADMAP.md Phase 5j: one gesture doing both tap and drag,
            // rather than Phase 5h's `Button` + `simultaneousGesture` pair.
            // A `Button`'s own gesture and a simultaneous drag competing for
            // the same touch is exactly the kind of thing that works or
            // doesn't depending on SwiftUI version and enclosing style, and
            // this label is small enough that losing the race is invisible;
            // discriminating tap-from-drag by distance here is boring and
            // deterministic instead. `.global`, *not* the default `.local`:
            // this view moves during its own drag (the label follows the
            // dimension it's repositioning), and a `.local` translation is
            // measured in the moving view's own space, so it cancels itself
            // out as fast as the label tracks the finger. A global
            // translation is immune to that -- and since global and view
            // space differ only by a fixed offset, a delta in one is the
            // same delta in the other.
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if dragAnchor == nil {
                            let travelled = hypot(value.translation.width, value.translation.height)
                            guard travelled > Self.dragThreshold else { return } // still a tap
                            dragAnchor = label.screenPosition
                            model.beginDimensionDrag(for: label.id)
                        }
                        guard let local = currentSketchPoint(for: value) else { return }
                        model.sketchTouchMoved(local)
                    }
                    .onEnded { value in
                        guard dragAnchor != nil else {
                            model.selectSketchEntity(label.id) // never moved: a tap
                            return
                        }
                        if let local = currentSketchPoint(for: value) {
                            model.sketchTouchEnded(local)
                        } else {
                            model.sketchTouchCancelled()
                        }
                        dragAnchor = nil
                    }
            )
    }

    /// The drag's current screen position, in the same view-coordinate space
    /// `label.screenPosition` (and so the unprojection) expects -- the *anchor*
    /// (this label's position when the drag began) plus the gesture's
    /// translation. Anchoring is what stops the drag running away: adding
    /// the cumulative translation to `label.screenPosition` instead, as
    /// Phase 5h did, fed the label's own live movement back in every frame,
    /// so each frame re-applied the whole translation from a position that
    /// had already moved by it and the dimension shot off the screen.
    private func currentSketchPoint(for value: DragGesture.Value) -> Point2? {
        guard let dragAnchor else { return nil }
        let current = CGPoint(
            x: dragAnchor.x + value.translation.width,
            y: dragAnchor.y + value.translation.height)
        return unprojector.unproject?(current)
    }
}

/// Holds the latest projected extrude arrow -- like `SketchLabelOverlay`,
/// kept out of `AppModel` since it republishes as the camera moves.
private final class ExtrudeHandleOverlay: ObservableObject {
    @Published var handle: Renderer.ProjectedHandle?
}

private struct ExtrudeHandleLayer: View {
    @ObservedObject var overlay: ExtrudeHandleOverlay
    let model: AppModel
    let unprojector: SketchPlaneUnprojector

    var body: some View {
        if let handle = overlay.handle, model.selectedExtrude != nil {
            ExtrudeHandleView(handle: handle, model: model, unprojector: unprojector)
        }
    }
}

/// The arrow at the far end of the selected extrusion. Drag along the arrow
/// to lengthen or shorten it. Finger travel is converted to millimetres with
/// the arrow's own on-screen scale, frozen at the start of the drag so the
/// arrow moving under the finger can't feed back into the conversion (the
/// bug that made the dimension-label drag run away in Phase 5h).
///
/// A tap that doesn't drag goes through to the canvas under the arrow
/// (ROADMAP.md Phase 6l). The arrow sits on or beside the end face it
/// drives -- looking down the extrusion axis, squarely on top of it -- and
/// that's the face you'd tap next to sketch on it.
private struct ExtrudeHandleView: View {
    let handle: Renderer.ProjectedHandle
    let model: AppModel
    let unprojector: SketchPlaneUnprojector

    private struct DragStart {
        let distance: Double
        let direction: CGVector
        let pointsPerMM: CGFloat
        let symmetric: Bool
    }
    @State private var dragStart: DragStart?
    @State private var editingDistance = false

    /// How far past the end face's centre the arrow sits -- far enough that
    /// the 44pt circle clears the centre itself (it used to start 8pt from it).
    private static let standoff: CGFloat = 50
    /// How far the finger must travel before this stops being a tap.
    private static let dragThreshold: CGFloat = 4

    var body: some View {
        let angle = Angle(radians: Double(atan2(handle.screenDirection.dy, handle.screenDirection.dx)) + .pi / 2)
        let position = CGPoint(
            x: handle.screenPosition.x + handle.screenDirection.dx * Self.standoff,
            y: handle.screenPosition.y + handle.screenDirection.dy * Self.standoff)

        ZStack {
            Circle().fill(Color.accentColor)
            Image(systemName: "arrow.up")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(angle)
        }
        .frame(width: 44, height: 44)
        .accessibilityIdentifier("extrudeArrow")
        .overlay(Circle().strokeBorder(.white.opacity(dragStart == nil ? 0.6 : 1), lineWidth: dragStart == nil ? 1 : 3))
        .shadow(radius: 3)
        .overlay(alignment: .bottom) {
            // Tap the number to type an exact distance (Phase 6h).
            Button { editingDistance = true } label: {
                Text(String(format: "%.1f", model.extrudeEditDistance))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.background, in: Capsule())
                    .overlay(Capsule().strokeBorder(.tint.opacity(0.6)))
            }
            .buttonStyle(.plain)
            .offset(y: 28)
            .popover(isPresented: $editingDistance) {
                DistancePopover(title: "Distance (mm)", initial: model.extrudeEditDistance) {
                    model.applyExtrudeDistance($0)
                }
            }
        }
        .position(position)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if dragStart == nil {
                        guard hypot(value.translation.width, value.translation.height) > Self.dragThreshold,
                              let step = model.selectedExtrude, case .extrude(_, _, let distance, let direction) = step.operation else { return }
                        dragStart = DragStart(
                            distance: distance, direction: handle.screenDirection,
                            pointsPerMM: max(handle.pointsPerMM, 0.2), symmetric: direction == .symmetric)
                        model.beginExtrudeHandleDrag()
                    }
                    guard let start = dragStart else { return }
                    let along = value.translation.width * start.direction.dx + value.translation.height * start.direction.dy
                    // A symmetric extrusion's far end only travels half the change.
                    let mm = Double(along / start.pointsPerMM) * (start.symmetric ? 2 : 1)
                    model.updateExtrudeHandleDrag(distance: ((start.distance + mm) * 10).rounded() / 10)
                }
                .onEnded { _ in
                    guard dragStart != nil else {
                        unprojector.tap?(position) // never moved: a tap on what's underneath
                        return
                    }
                    model.endExtrudeHandleDrag()
                    dragStart = nil
                }
        )
    }
}

/// Holds the Move tool's projected axis arrows (kept out of `AppModel` for the
/// same reason as `ExtrudeHandleOverlay`).
private final class MoveHandleOverlay: ObservableObject {
    @Published var handles: [Renderer.ProjectedMoveHandle] = []
}

private struct MoveHandleLayer: View {
    @ObservedObject var overlay: MoveHandleOverlay
    let model: AppModel

    var body: some View {
        if model.moveToolActive, model.moveTarget != nil {
            ForEach(overlay.handles) { handle in
                MoveHandleView(handle: handle, model: model)
            }
        }
    }
}

/// One axis arrow of the Move tool: drag along it to slide the body; tap the
/// readout to type an exact offset. Same frozen-scale drag as
/// `ExtrudeHandleView`.
private struct MoveHandleView: View {
    let handle: Renderer.ProjectedMoveHandle
    let model: AppModel

    private struct DragStart {
        let value: Double
        let direction: CGVector
        let pointsPerMM: CGFloat
    }
    @State private var dragStart: DragStart?
    @State private var editing = false

    private static let standoff: CGFloat = 30
    private static let names = ["X", "Y", "Z"]
    private static let colors: [Color] = [.red, .green, .blue]

    private var value: Double {
        let o = model.moveOffset
        return [o.x, o.y, o.z][handle.axis]
    }

    var body: some View {
        let color = Self.colors[handle.axis]
        let angle = Angle(radians: Double(atan2(handle.screenDirection.dy, handle.screenDirection.dx)) + .pi / 2)
        let position = CGPoint(
            x: handle.screenPosition.x + handle.screenDirection.dx * Self.standoff,
            y: handle.screenPosition.y + handle.screenDirection.dy * Self.standoff)

        ZStack {
            Circle().fill(color)
            Image(systemName: "arrow.up")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(angle)
        }
        .frame(width: 40, height: 40)
        .overlay(Circle().strokeBorder(.white.opacity(dragStart == nil ? 0.6 : 1), lineWidth: dragStart == nil ? 1 : 3))
        .shadow(radius: 3)
        .overlay(alignment: .bottom) {
            Button { editing = true } label: {
                Text("\(Self.names[handle.axis]) \(String(format: "%.1f", value))")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.background, in: Capsule())
                    .overlay(Capsule().strokeBorder(color.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .offset(y: 28)
            .popover(isPresented: $editing) {
                DistancePopover(title: "\(Self.names[handle.axis]) offset (mm)", initial: value) {
                    var o = model.moveOffset
                    switch handle.axis {
                    case 0: o.x = $0
                    case 1: o.y = $0
                    default: o.z = $0
                    }
                    model.setMoveOffset(o)
                }
            }
        }
        .position(position)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { drag in
                    if dragStart == nil {
                        dragStart = DragStart(value: value, direction: handle.screenDirection,
                                              pointsPerMM: max(handle.pointsPerMM, 0.2))
                        model.beginMoveDrag()
                    }
                    guard let start = dragStart else { return }
                    let along = drag.translation.width * start.direction.dx + drag.translation.height * start.direction.dy
                    let mm = Double(along / start.pointsPerMM)
                    model.updateMoveDrag(axis: handle.axis, value: ((start.value + mm) * 10).rounded() / 10)
                }
                .onEnded { _ in
                    guard dragStart != nil else { return }
                    model.endMoveDrag()
                    dragStart = nil
                }
        )
    }
}

private final class MeasureLabelOverlay: ObservableObject {
    @Published var labels: [Renderer.ProjectedMeasureLabel] = []
}

private struct MeasureLabelLayer: View {
    @ObservedObject var overlay: MeasureLabelOverlay
    let model: AppModel

    var body: some View {
        ForEach(overlay.labels) { label in
            MeasureLabelView(label: label, model: model)
        }
    }
}

/// A 3D measurement's value. Orange (between bodies): tap to type a new
/// distance, which moves the second body. Teal with a lock (same body): fixed.
private struct MeasureLabelView: View {
    let label: Renderer.ProjectedMeasureLabel
    let model: AppModel
    @State private var editing = false

    var body: some View {
        let color: Color = label.editable ? .orange : .teal
        Button {
            if label.editable { editing = true }
        } label: {
            HStack(spacing: 3) {
                if !label.editable { Image(systemName: "lock.fill").font(.system(size: 8)) }
                Text(label.text).font(.caption.monospacedDigit().weight(.semibold))
            }
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.background, in: Capsule())
            .overlay(Capsule().strokeBorder(color, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .position(label.screenPosition)
        .popover(isPresented: $editing) {
            DistancePopover(title: "Distance (mm)", initial: Double(label.text) ?? 0) {
                model.setMeasurement(label.id, to: $0)
            }
        }
    }
}

/// The small tab on a viewport edge that slides a side panel in or out.
private struct PanelTab: View {
    let isOpen: Bool
    let side: Edge
    let toggle: () -> Void

    var body: some View {
        // Chevron points the way the panel will move: toward its own edge to
        // hide, away from it to show.
        let pointsLeft = (side == .leading) == isOpen
        Button(action: toggle) {
            Image(systemName: pointsLeft ? "chevron.left" : "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .frame(width: 22, height: 64)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.secondary.opacity(0.3)))
        }
        .buttonStyle(.plain)
        .padding(side == .leading ? .leading : .trailing, 2)
        .accessibilityLabel(isOpen ? "Hide panel" : "Show panel")
    }
}

/// One tool on the left rail: icon over a short label, ghosted when it can't
/// be used right now, filled when it's the active one.
private struct RailButton: View {
    let icon: String
    let title: String
    var enabled: Bool = true
    var active: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .frame(height: 22)
                Text(title)
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(active ? Color.white : Color.primary)
            .background(active ? Color.accentColor : Color.secondary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
    }
}

#Preview {
    ContentView()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsTitle { Text(title).font(.caption).foregroundStyle(.secondary) }
            HStack(spacing: 6) {
                // Typed numeric input per cad-app-design.md SS7.5: "never make
                // the user drag to hit 18.00mm."
                TextField(title, value: $value, format: .number)
                    .textFieldStyle(.roundedBorder)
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
    }
}
