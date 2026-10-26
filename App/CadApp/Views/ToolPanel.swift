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
        model.activeSketchIsPresent || model.activeTool != nil || model.selectedExtrude != nil || model.editingStep != nil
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
                case .mirror?: mirrorInspector
                case .pattern?: patternInspector
                case .shell?: shellInspector
                case .offsetFace?: offsetFaceInspector
                case .replaceFace?: replaceFaceInspector
                default:
                    if model.selectedExtrude != nil { extrudeEditor } else if let step = model.editingStep { stepInspector(step) }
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

    // MARK: - A History step's settings (ROADMAP.md Phase U7)

    @ViewBuilder
    private func stepInspector(_ step: FeatureStep) -> some View {
        let title = "Step \(model.editingStepNumber ?? 0): \(OperationLabel.text(for: step.operation))"
        if isSheet {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).lineLimit(1)
                Button("Done") { model.closeStep() }.font(.caption)
            }
        } else {
            HStack {
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                Button("Done") { model.closeStep() }.font(.caption)
            }
        }
        switch step.operation {
        case .box(let origin, let size, let datum):
            stepField("Width (X)", size.x) { model.updateStep(.box(origin: origin, size: Vector3(x: $0, y: size.y, z: size.z), datum: datum)) }
            stepField("Depth (Y)", size.y) { model.updateStep(.box(origin: origin, size: Vector3(x: size.x, y: $0, z: size.z), datum: datum)) }
            stepField("Height (Z)", size.z) { model.updateStep(.box(origin: origin, size: Vector3(x: size.x, y: size.y, z: $0), datum: datum)) }
        case .cylinder(let base, let axis, let radius, let height):
            stepField("Radius", radius) { model.updateStep(.cylinder(base: base, axis: axis, radius: $0, height: height)) }
            stepField("Height", height) { model.updateStep(.cylinder(base: base, axis: axis, radius: radius, height: $0)) }
        case .revolve(let sketch, let region, let axis, let angle):
            stepField("Angle", angle, unit: "°") { model.updateStep(.revolve(sketch: sketch, region: region, axis: axis, angle: $0)) }
            Button("Edit Sketch") { model.closeStep(); model.editSketchFeature(step) }.buttonStyle(.bordered)
        case .fillet(let junction, let radius):
            stepField("Radius", radius) { model.updateStep(.fillet(junction: junction, radius: $0)) }
            Button("Make it a Chamfer") { model.updateStep(.chamfer(junction: junction, distance: radius, angle: nil)) }
                .buttonStyle(.bordered)
        case .chamfer(let junction, let distance, let angle):
            stepField("Distance", distance) { model.updateStep(.chamfer(junction: junction, distance: $0, angle: angle)) }
            Button("Make it a Fillet") { model.updateStep(.fillet(junction: junction, radius: distance)) }
                .buttonStyle(.bordered)
        case .boolean(let op, let target, let tool):
            SegmentedButtons(
                selection: Binding(get: { op }, set: { model.updateStep(.boolean(op: $0, target: target, tool: tool)) }),
                options: [.init(value: .union, title: "Union"), .init(value: .subtract, title: "Subtract"),
                          .init(value: .intersect, title: "Intersect")])
        case .transform(let node, let matrix):
            // A Move: its translation and its turn about the origin (U8).
            if matrix.isRigid {
                let t = matrix.translationPart, e = matrix.eulerDegrees
                stepField("X", t.x) { model.updateStep(Self.moved(node, matrix, Vector3(x: $0, y: t.y, z: t.z))) }
                stepField("Y", t.y) { model.updateStep(Self.moved(node, matrix, Vector3(x: t.x, y: $0, z: t.z))) }
                stepField("Z", t.z) { model.updateStep(Self.moved(node, matrix, Vector3(x: t.x, y: t.y, z: $0))) }
                stepField("Rotate X", e.x, unit: "°") { model.updateStep(Self.turned(node, matrix, Vector3(x: $0, y: e.y, z: e.z))) }
                stepField("Rotate Y", e.y, unit: "°") { model.updateStep(Self.turned(node, matrix, Vector3(x: e.x, y: $0, z: e.z))) }
                stepField("Rotate Z", e.z, unit: "°") { model.updateStep(Self.turned(node, matrix, Vector3(x: e.x, y: e.y, z: $0))) }
            }
        case .pushPull(let node, let point, let normal, let distance):
            stepField("Distance", distance) { model.updateStep(.pushPull(node: node, point: point, normal: normal, distance: $0)) }
            Text("Out adds material, negative cuts it away.").font(.caption2).foregroundStyle(.secondary).panelText()
        case .mirror(let node, let origin, let normal, let keep, let ref):
            SegmentedButtons(
                selection: Binding(get: { keep }, set: { model.updateStep(.mirror(node: node, origin: origin, normal: normal, keepOriginal: $0, reference: ref)) }),
                options: [.init(value: true, title: "Join both"), .init(value: false, title: "Reflection only")])
            if ref != nil {
                Text("Follows the face or plane it was picked from.").font(.caption2).foregroundStyle(.secondary).panelText()
            }
        case .pattern(let node, let spec):
            switch spec {
            case .linear(let d, let spacing, let n):
                stepField("Count", Double(n), unit: "") { model.updateStep(.pattern(node: node, pattern: .linear(direction: d, spacing: spacing, count: max(1, Int($0))))) }
                stepField("Spacing", spacing) { model.updateStep(.pattern(node: node, pattern: .linear(direction: d, spacing: $0, count: n))) }
            case .circular(let o, let a, let n, let angle, let ref):
                stepField("Count", Double(n), unit: "") { model.updateStep(.pattern(node: node, pattern: .circular(origin: o, axis: a, count: max(1, Int($0)), angle: angle, reference: ref))) }
                stepField("Angle", angle, unit: "°") { model.updateStep(.pattern(node: node, pattern: .circular(origin: o, axis: a, count: n, angle: $0, reference: ref))) }
            }
        case .shell(let node, let faces, let t):
            stepField("Thickness", t) { model.updateStep(.shell(node: node, openFaces: faces, thickness: $0)) }
        case .offsetFace(let node, let point, let normal, let d):
            stepField("Distance", d) { model.updateStep(.offsetFace(node: node, point: point, normal: normal, distance: $0)) }
        case .replaceFace:
            Text("Follows the face or plane it was moved onto.").font(.caption2).foregroundStyle(.secondary).panelText()
        case .extrude:
            EmptyView()
        }
        Text("Later steps rebuild from this one.").font(.caption2).foregroundStyle(.secondary).panelText()
    }

    /// A Move step with its translation replaced, its turn kept.
    private static func moved(_ node: NodeID, _ matrix: Matrix4, _ t: Vector3) -> CadKernel.Operation {
        .transform(node: node, matrix: .translation(dx: t.x, dy: t.y, dz: t.z) * matrix.rotationPart)
    }

    /// A Move step with its turn replaced, its translation kept.
    private static func turned(_ node: NodeID, _ matrix: Matrix4, _ angles: Vector3) -> CadKernel.Operation {
        let t = matrix.translationPart
        return .transform(node: node, matrix: .translation(dx: t.x, dy: t.y, dz: t.z) * .rotation(eulerDegrees: angles))
    }

    private func stepField(_ title: String, _ value: Double, unit: String = "mm", set: @escaping (Double) -> Void) -> some View {
        // Bindings want a Sendable setter; this one only ever runs on the
        // main actor, from the numpad's Set.
        nonisolated(unsafe) let apply = set
        return NumericField(title: title, value: Binding(get: { value }, set: { apply($0) }), unit: unit)
    }

    // MARK: - Push/Pull (ROADMAP.md Phase U5)

    @ViewBuilder
    private var pushPullInspector: some View {
        toolHeader("Push/Pull")
        if model.pushPullFace != nil {
            NumericField(title: "Distance", value: Binding(get: { model.pushPullDistance },
                                                          set: { model.setDragHandleValue(.pushPull, $0) }))
            Text("Drag the arrow: out adds material, in cuts it away.")
                .font(.caption).foregroundStyle(.secondary).panelText()
        } else {
            Text("Tap a flat face.").font(.caption).foregroundStyle(.secondary).panelText()
        }
    }

    // MARK: - Modify tools (ROADMAP.md Phase U11)

    @ViewBuilder
    private var mirrorInspector: some View {
        toolHeader("Mirror")
        Text(model.modifyBody.map { "\($0.name): reflect it in a world plane, or tap a flat face or a plane." } ?? "Tap a body.")
            .font(.caption).foregroundStyle(.secondary).panelText()
        SegmentedButtons(selection: Binding(get: { model.mirrorPlane }, set: { model.mirrorPlane = $0 }),
                         options: [.init(value: .yz, title: "YZ"), .init(value: .xz, title: "XZ"), .init(value: .xy, title: "XY")]
                            + (Self.isPicked(model.mirrorPlane) ? [.init(value: model.mirrorPlane, title: "Picked")] : []))
        SegmentedButtons(selection: $model.mirrorKeepOriginal,
                         options: [.init(value: true, title: "Join both"), .init(value: false, title: "Reflection only")])
        Button("Mirror") { model.applyMirror() }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("mirror.apply")
            .disabled(model.modifyBody == nil)
    }

    private static func isPicked(_ plane: MirrorPlane) -> Bool {
        if case .picked = plane { return true }
        return false
    }

    @ViewBuilder
    private var patternInspector: some View {
        toolHeader("Pattern")
        SegmentedButtons(selection: $model.patternKind,
                         options: [.init(value: .linear, title: "Linear"), .init(value: .circular, title: "Circular")])
        if model.patternKind == .circular, model.patternAxisPick != nil {
            SegmentedButtons(selection: Binding(get: { -1 }, set: { model.patternAxis = $0; model.patternAxisPick = nil; model.refreshPatternSession() }),
                             options: [.init(value: 0, title: "X"), .init(value: 1, title: "Y"), .init(value: 2, title: "Z"),
                                       .init(value: -1, title: "Picked")])
        } else {
            SegmentedButtons(selection: $model.patternAxis,
                             options: [.init(value: 0, title: "X"), .init(value: 1, title: "Y"), .init(value: 2, title: "Z")])
        }
        Stepper("\(model.patternCount) copies", value: $model.patternCount, in: 2...50).font(.caption)
        if model.patternKind == .linear {
            NumericField(title: "Spacing", value: $model.patternSpacing)
        } else {
            NumericField(title: "Angle", value: $model.patternAngle, unit: "°")
            Text(model.patternAxisPick.map { "About \($0.label) -- it follows it." }
                 ?? "About the world axis through the origin -- or tap an edge, a round face or a plane to turn about it.")
                .font(.caption2).foregroundStyle(.secondary).panelText()
                .accessibilityIdentifier("pattern.axisHint")
        }
        if model.hasPatternSession {
            Text("Applied -- change any setting and it follows.").font(.caption2).foregroundStyle(.secondary).panelText()
        } else {
            Button("Pattern") { model.applyPattern() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("pattern.apply")
                .disabled(model.modifyBody == nil)
        }
    }

    @ViewBuilder
    private var shellInspector: some View {
        toolHeader("Shell")
        Text(model.selection.faces.isEmpty ? "Tap the faces to leave open." : "\(model.selection.faces.count) open face(s). Walls grow inward.")
            .font(.caption).foregroundStyle(.secondary).panelText()
        NumericField(title: "Thickness", value: $model.shellThickness) {
            if model.hasShellSession { model.applyShell() }
        }
        if !model.hasShellSession {
            Button("Shell") { model.applyShell() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("shell.apply")
                .disabled(model.selection.faces.isEmpty)
        }
        Text("⚠ Shell before filleting: OCCT can't hollow a filleted body.").font(.caption2).foregroundStyle(.orange).panelText()
    }

    @ViewBuilder
    private var replaceFaceInspector: some View {
        toolHeader("Replace Face")
        if let plan = model.replaceFacePlan {
            Text("The face moves onto \(plan.targetName), adding or cutting material on the way.")
                .font(.caption).foregroundStyle(.secondary).panelText()
            HStack(spacing: 6) {
                if model.selection.faces.count == 2 {
                    Button("Swap") { model.replaceFaceSwapped.toggle() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("replaceFace.swap")
                }
                Button("Replace") { model.applyReplaceFace() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("replaceFace.apply")
            }
        } else {
            Text(model.replaceFaceHint).font(.caption).foregroundStyle(.secondary).panelText()
            if model.selection.faces.count == 2 {
                Button("Swap") { model.replaceFaceSwapped.toggle() }.buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private var offsetFaceInspector: some View {
        toolHeader("Offset Face")
        if model.offsetFaceTarget != nil {
            NumericField(title: "Distance", value: Binding(get: { model.offsetFaceDistance },
                                                          set: { model.setDragHandleValue(.offsetFace, $0) }))
            Text("Flat or curved: out adds material, in removes it.").font(.caption).foregroundStyle(.secondary).panelText()
        } else {
            Text("Tap a face.").font(.caption).foregroundStyle(.secondary).panelText()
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
        Text("Or drag the arrow.").font(.caption2).foregroundStyle(.secondary).panelText()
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

    /// Move and rotate (ROADMAP.md Phase 6i, U8): X/Y/Z is how far the pivot
    /// has travelled, the angles the turn about it; Copy moves a copy instead.
    @ViewBuilder
    private var moveInspector: some View {
        toolHeader("Move")
        if let target = model.moveTargetDescription {
            SegmentedButtons(selection: $model.moveCopyMode,
                             options: [.init(value: false, title: "Move"), .init(value: true, title: "Copy")])
            Text(model.isMovingACopy ? "Moving a copy of \(model.moveCopySourceName ?? "the body")."
                 : model.moveCopyMode ? "The next move or turn makes a copy of \(target)."
                 : "\(target): drag an arrow or a ring's knob, or type.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .panelText()
            if model.isMovingACopy {
                Button("New Copy") { model.startNewCopy() }.buttonStyle(.bordered)
            }
            let offset = model.moveOffset
            NumericField(title: "X", value: Binding(get: { offset.x }, set: {
                model.setMoveOffset(Vector3(x: $0, y: offset.y, z: offset.z)) }))
            NumericField(title: "Y", value: Binding(get: { offset.y }, set: {
                model.setMoveOffset(Vector3(x: offset.x, y: $0, z: offset.z)) }))
            NumericField(title: "Z", value: Binding(get: { offset.z }, set: {
                model.setMoveOffset(Vector3(x: offset.x, y: offset.y, z: $0)) }))
            let turn = model.moveRotation
            NumericField(title: "Rotate X", value: Binding(get: { turn.x }, set: {
                model.setMoveRotation(Vector3(x: $0, y: turn.y, z: turn.z)) }), unit: "°")
            NumericField(title: "Rotate Y", value: Binding(get: { turn.y }, set: {
                model.setMoveRotation(Vector3(x: turn.x, y: $0, z: turn.z)) }), unit: "°")
            NumericField(title: "Rotate Z", value: Binding(get: { turn.z }, set: {
                model.setMoveRotation(Vector3(x: turn.x, y: turn.y, z: $0)) }), unit: "°")
            HStack(spacing: 6) {
                Button(model.pickingMovePivot ? "Tap a face or edge…" : "Pick Pivot") { model.pickingMovePivot.toggle() }
                    .accessibilityIdentifier("move.pickPivot")
                Button("Centre Pivot") { model.resetMovePivot() }
            }
            .buttonStyle(.bordered)
            .font(.caption)
            Button("Reset position") { model.resetMove() }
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

    /// A Create tool's title with Cancel, which drops its preview (U8).
    @ViewBuilder
    private func previewHeader(_ title: String) -> some View {
        if isSheet {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Button("Cancel", role: .cancel) { model.endTool() }.font(.caption)
            }
        } else {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("Cancel", role: .cancel) { model.endTool() }.font(.caption)
            }
        }
    }

    @ViewBuilder
    private var boxInspector: some View {
        previewHeader("Box")
        labeledField("Width (X)", value: $model.newBoxSize.x)
        labeledField("Depth (Y)", value: $model.newBoxSize.y)
        labeledField("Height (Z)", value: $model.newBoxSize.z)
        Text("Or drag the arrows on the box.").font(.caption2).foregroundStyle(.secondary).panelText()
        Button("Add Box") { model.addPrimitive(.box) }
            .buttonStyle(.borderedProminent)
    }

    @ViewBuilder
    private var cylinderInspector: some View {
        previewHeader("Cylinder")
        labeledField("Radius", value: $model.newCylinderRadius)
        labeledField("Height", value: $model.newCylinderHeight)
        Text("Or drag the arrows on the cylinder.").font(.caption2).foregroundStyle(.secondary).panelText()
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
        Text(model.pendingArc != nil ? "Now touch the arc's third point." : Self.toolHint(model.toolMode))
            .font(.caption)
            .foregroundStyle(.secondary)
            .panelText()

        // ROADMAP.md Phase U9: typing while drawing fixes the length (⚠).
        if let typed = model.typedStrokeLength {
            Text("\(model.toolMode == .circle ? "Radius" : "Length") \(typed) mm")
                .font(.caption.monospacedDigit().weight(.semibold))
                .accessibilityIdentifier("typedLength")
        }
        if model.toolMode == .polygon {
            Stepper("\(model.polygonSides) sides", value: $model.polygonSides, in: 3...24)
                .font(.caption)
            SegmentedButtons(selection: $model.polygonCircumscribed,
                             options: [.init(value: false, title: "To corner"), .init(value: true, title: "To side")])
        }
        if model.offsetIsAdjustable {
            NumericField(title: "Offset", value: Binding(get: { model.sketchOffsetDistance },
                                                         set: { model.setOffsetDistance($0) }))
            Text("Negative goes inward.").font(.caption2).foregroundStyle(.secondary).panelText()
        }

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
        case .arc: return "Arc: drag from start to end, then touch where it should pass through."
        case .arcCenter: return "Centre arc: drag from the centre to the start, then touch where it ends."
        case .polygon: return "Polygon: drag from the centre to a corner (or the middle of a side)."
        case .point: return "Point: tap to place one."
        case .trim: return "Trim: tap a piece between crossings to remove it."
        case .extend: return "Extend: tap near a line's or arc's end to grow it to the next curve."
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

        labeledField(model.filletChamferKind == .fillet ? "Radius" : "Distance", value: $model.filletChamferValue) {
            // With a step already made, a typed value changes it (U8).
            if model.hasFilletSession { model.applyFilletOrChamfer() }
        }

        SegmentedButtons(
            selection: $model.edgeSelectionMode,
            options: [.init(value: .all, title: "All edges"), .init(value: .tapToSelect, title: "Tap to select")])

        if model.edgeSelectionMode == .tapToSelect {
            Text(model.pickedEdgePoints.isEmpty ? "Tap an edge in the viewport"
                 : model.pickedEdgePoints.count == 1 ? "1 edge selected" : "\(model.pickedEdgePoints.count) edges selected")
                .font(.caption)
                .foregroundStyle(model.pickedEdgePoints.isEmpty ? .secondary : .primary)
        }

        if model.hasFilletSession {
            Text("Applied -- drag the arrow or type to change it, tap more edges to add them.")
                .font(.caption2).foregroundStyle(.secondary).panelText()
        } else {
            Text("Drag the arrow, or type and Apply.").font(.caption2).foregroundStyle(.secondary).panelText()
            Button("Apply") { model.applyFilletOrChamfer() }
                .disabled(model.filletTarget == nil || (model.edgeSelectionMode == .tapToSelect && model.pickedEdgePoints.isEmpty))
        }
    }


    /// `onCommit` runs when the user confirms (check button, or tapping away).
    private func labeledField(_ title: String, value: Binding<Double>, onCommit: (() -> Void)? = nil) -> some View {
        NumericField(title: title, value: value, onCommit: onCommit)
    }

}
