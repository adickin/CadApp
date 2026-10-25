import SwiftUI
import CadKernel

/// What the active tool needs to show: its parameters and its Done (ROADMAP.md
/// Phase U2 -- the tool panel, floating near the work on iPad and a bottom
/// sheet on iPhone, see `ToolPanelContainer`). Before U2 this was the "Tool"
/// page of a fixed 250pt inspector beside the canvas.
struct ToolPanelContent: View {
    @ObservedObject var model: AppModel
    /// In the iPhone bottom sheet the panel is one short row, read left to
    /// right; floating, it's a column.
    @Environment(\.toolPanelIsSheet) private var isSheet

    /// Whether anything would show -- the container hides itself otherwise.
    static func isShowing(_ model: AppModel) -> Bool {
        model.activeSketchIsPresent || model.activeTool != nil || model.selectedExtrude != nil
    }

    var body: some View {
        let layout = isSheet
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 14))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        layout {
            if model.activeSketchIsPresent {
                sketchInspector
            } else {
                switch model.activeTool {
                case .sketch?: surfaceChooser
                case .box?: boxInspector
                case .cylinder?: cylinderInspector
                case .plane?: planeInspector
                case .fillet?, .chamfer?: filletChamferSection
                case .move?: moveInspector
                case .measure?: measureInspector
                case .pushPull?: pushPullInspector
                default:
                    if model.selectedExtrude != nil { extrudeEditor }
                }
            }
        }
    }

    /// A modal tool's title with a Done button that ends it.
    @ViewBuilder
    private func toolHeader(_ title: String) -> some View {
        if isSheet {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Button("Done") { model.endTool() }.font(.caption)
            }
        } else {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("Done") { model.endTool() }.font(.caption)
            }
        }
    }

    // MARK: - Push/Pull (ROADMAP.md Phase U5)

    @ViewBuilder
    private var pushPullInspector: some View {
        toolHeader("Push/Pull")
        if model.pushPullFace != nil {
            NumericField(title: "Distance", value: Binding(get: { model.pushPullDistance },
                                                          set: { model.setDragHandleValue($0) }))
            Text("Drag the arrow: out adds material, in cuts it away.")
                .font(.caption).foregroundStyle(.secondary).panelText()
        } else {
            Text("Tap a flat face.").font(.caption).foregroundStyle(.secondary).panelText()
        }
    }

    // MARK: - Construction plane (ROADMAP.md Phase U2)

    @ViewBuilder
    private var planeInspector: some View {
        toolHeader("Plane")
        Text("Parallel to \(model.planeToolBaseDescription). Select a flat face or a plane first to start from it.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .panelText()
        labeledField("Offset", value: $model.newPlaneOffset)
        Button("Add Plane") { model.addConstructionPlane() }
            .buttonStyle(.borderedProminent)
    }

    @ViewBuilder
    private var measureInspector: some View {
        toolHeader("Measure")
        Text(model.measureMessage ?? "Tap a flat face or an edge.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .panelText()
        HStack(spacing: 12) {
            Label("Between bodies -- tap to edit", systemImage: "circle.fill").foregroundStyle(.orange)
            Label("Same body -- fixed", systemImage: "circle.fill").foregroundStyle(.teal)
        }
        .font(.caption2)
        .labelStyle(.titleAndIcon)
        .panelText()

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
        toolHeader("Move")
        if let target = model.moveTargetDescription {
            Text("\(target) selected. Drag an arrow in the view, or type an exact offset (mm).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .panelText()
            let offset = model.moveOffset
            NumericField(title: "X", value: Binding(get: { offset.x }, set: {
                model.setMoveOffset(Vector3(x: $0, y: offset.y, z: offset.z)) }))
            NumericField(title: "Y", value: Binding(get: { offset.y }, set: {
                model.setMoveOffset(Vector3(x: offset.x, y: $0, z: offset.z)) }))
            NumericField(title: "Z", value: Binding(get: { offset.z }, set: {
                model.setMoveOffset(Vector3(x: offset.x, y: offset.y, z: $0)) }))
            Button("Reset position") { model.setMoveOffset(.zero) }
                .buttonStyle(.bordered)
        } else {
            Text("Tap a body to select it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }


    // MARK: - Extrusion editing (ROADMAP.md Phase 6e)

    /// Distance and direction of the selected extrusion. The same value the
    /// drag arrow in the view changes -- typed here when it has to be exact.
    @ViewBuilder
    private var extrudeEditor: some View {
        if let step = model.selectedExtrude, case .extrude(_, _, _, let direction) = step.operation {
            if isSheet {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Extrusion").font(.headline)
                    Button("Done") { model.selectExtrude(nil) }.font(.caption)
                }
            } else {
                HStack {
                    Text("Extrusion").font(.headline)
                    Spacer()
                    Button("Done") { model.selectExtrude(nil) }.font(.caption)
                }
            }
            labeledField("Distance", value: $model.extrudeEditDistance) {
                model.applyExtrudeDistance(model.extrudeEditDistance)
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
                .panelText()
        }
    }

    /// Step one of a sketch: pick the surface. Nothing is drawn on until one
    /// is chosen -- a tapped flat face or construction plane, or a world plane.
    @ViewBuilder
    private var surfaceChooser: some View {
        HStack {
            Text("Sketch on…").font(.headline)
            Spacer()
            Button("Cancel", role: .cancel) { model.cancelChoosingSurface() }.font(.caption)
        }
        if let problem = model.faceSelectionProblem {
            Text(problem).font(.caption).foregroundStyle(.orange).panelText()
        } else if model.selectedFace != nil {
            Button("Draw on Selected Face") { model.beginSketchOnSelectedFace() }
                .buttonStyle(.borderedProminent)
        } else if let plane = model.selection.planes.first {
            Button("Draw on \(model.doc.planeName(plane))") { model.beginSketchOnPlane(plane) }
                .buttonStyle(.borderedProminent)
        } else {
            Text("Tap a flat face or a plane, or pick a world plane:")
                .font(.caption).foregroundStyle(.secondary).panelText()
        }
        HStack(spacing: 6) {
            Button("Top (XY)") { model.beginSketchOnPlane(BuiltInDatum.worldXY) }
            Button("Front (XZ)") { model.beginSketchOnPlane(BuiltInDatum.worldXZ) }
            Button("Right (YZ)") { model.beginSketchOnPlane(BuiltInDatum.worldYZ) }
        }
        .buttonStyle(.bordered)
        .font(.caption)
    }

    @ViewBuilder
    private var boxInspector: some View {
        toolHeader("Box")
        labeledField("Width (X)", value: $model.newBoxSize.x)
        labeledField("Depth (Y)", value: $model.newBoxSize.y)
        labeledField("Height (Z)", value: $model.newBoxSize.z)
        Button("Add Box") { model.addPrimitive(.box) }
            .buttonStyle(.borderedProminent)
    }

    @ViewBuilder
    private var cylinderInspector: some View {
        toolHeader("Cylinder")
        labeledField("Radius", value: $model.newCylinderRadius)
        labeledField("Height", value: $model.newCylinderHeight)
        Button("Add Cylinder") { model.addPrimitive(.cylinder) }
            .buttonStyle(.borderedProminent)
    }

    private static func extrudeButtonTitle(for result: ExtrudeResult) -> String {
        switch result {
        case .auto, .newBody: return "Extrude Selected Face"
        case .join: return "Extrude and Join"
        case .cut: return "Cut with Selected Face"
        }
    }

    // MARK: - Sketch (ROADMAP.md Phase 4, extended Phase 5: dimensioning + re-edit)

    /// The open sketch (its Finish/Cancel are on the top bar since U2).
    @ViewBuilder
    private var sketchInspector: some View {
        Text(Self.toolHint(model.toolMode))
            .font(.caption)
            .foregroundStyle(.secondary)
            .panelText()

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

        // ROADMAP.md Phase U1: the dimension follows the selection -- one
        // line, one circle, two points, or a tapped dimension label.
        if let target = model.dimensionTarget {
            NumericField(title: model.dimensionTitle, value: $model.dimensionValue, unit: model.dimensionUnit) {
                model.commitDimension()
            }
            .id("\(target)")
            if model.dimensionIsDriving {
                Button(role: .destructive) { model.removeDimension() } label: {
                    Label("Remove dimension", systemImage: "minus.circle").font(.caption)
                }
                .buttonStyle(.bordered)
            }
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


        if let sketchErrorMessage = model.sketchErrorMessage {
            Text(sketchErrorMessage)
                .font(.caption)
                .foregroundStyle(.red)
                .panelText()
        }
    }

    private static func toolHint(_ mode: ToolMode) -> String {
        switch mode {
        case .none: return "Tap lines, circles, points or shapes to select them; drag to move, type a size, or constrain."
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
        if !model.isEditingExistingSketch, !model.canExtrudeSelectedRegion {
            Text(model.regionCount == 0
                 ? "No closed region yet -- a face needs a closed loop."
                 : "Tap inside a face to select it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .panelText()
        } else if !model.isEditingExistingSketch {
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
                        .init(value: .auto, title: "Auto"),
                        .init(value: .newBody, title: "New Body"),
                        .init(value: .join, title: "Join"),
                        .init(value: .cut, title: "Cut"),
                    ])
                Text("Or drag the arrow: on a face, out joins and in cuts.")
                    .font(.caption2).foregroundStyle(.secondary).panelText()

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

            if model.sketchOpMode == .extrude, model.extrudeResult == .cut,
                      model.extrudeDirection == .positive {
                // Easy to do by accident after overriding the direction, and
                // it silently produces a boolean that removes nothing.
                Text("Cutting outward from the face won't remove any material.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .panelText()
            } else if model.regionCount > 1 {
                Text("\(model.regionCount) faces -- extrude them one at a time, each to its own depth.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .panelText()
            }
        }
    }

    // MARK: - Fillet/Chamfer (Phase 5)

    @ViewBuilder
    private var filletChamferSection: some View {
        toolHeader(model.filletChamferKind == .fillet ? "Fillet" : "Chamfer")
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


    /// `onCommit` runs when the user confirms (check button, or tapping away).
    private func labeledField(_ title: String, value: Binding<Double>, onCommit: (() -> Void)? = nil) -> some View {
        NumericField(title: title, value: value, onCommit: onCommit)
    }

}
