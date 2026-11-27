import SwiftUI
import CadKernel

/// What the active tool needs to show: its settings, and one way to finish
/// and one way to back out (ROADMAP.md Phase U2 -- floating near the work on
/// iPad, a bottom sheet on iPhone, see `ToolPanelContainer`).
///
/// ROADMAP.md U13: every panel has the same ✕ and ✓ in the same place
/// (`panelHeader`) -- ✓ keeps what the panel shows, ✕ puts the model back as
/// it was when the panel opened (`AppModel.confirmPanel` / `cancelPanel`).
/// Before, there were six ways to finish (Done; Cancel + Add Box; Add Plane;
/// Apply, then live; a one-shot Mirror / Replace; Finish on the top bar), and
/// most panels carried two or three lines of standing instructions. Hints
/// now only say what the tool is waiting for.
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
                case .fillet?: filletInspector
                case .move?: moveInspector
                case .measure?: measureInspector
                case .pushPull?: pushPullInspector
                case .combine?: combineInspector
                case .mirror?: mirrorInspector
                case .pattern?: patternInspector
                case .shell?: shellInspector
                case .replaceFace?: replaceFaceInspector
                default:
                    if model.selectedExtrude != nil { extrudeEditor } else if let step = model.editingStep { stepInspector(step) }
                }
            }
        }
    }

    // MARK: - The header every panel shares

    /// Title, ✕ and ✓. `confirms: false` for a panel with nothing to keep
    /// (choosing where to sketch).
    @ViewBuilder
    private func panelHeader(_ title: String, confirms: Bool = true) -> some View {
        let buttons = HStack(spacing: 6) {
            Button { model.cancelPanel() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(Color.secondary.opacity(0.18), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel")
            .accessibilityIdentifier("panel.cancel")
            if confirms {
                Button { model.confirmPanel() } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.accentColor, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Done")
                .accessibilityIdentifier("panel.done")
            }
        }
        if isSheet {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).lineLimit(1)
                buttons
            }
        } else {
            HStack {
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                buttons
            }
        }
    }

    /// A line saying what the tool is waiting for.
    private func waiting(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.muted).panelText()
    }

    // MARK: - A History step's settings (ROADMAP.md Phase U7)

    @ViewBuilder
    private func stepInspector(_ step: FeatureStep) -> some View {
        panelHeader("Step \(model.editingStepNumber ?? 0): \(OperationLabel.text(for: step.operation))")
        switch step.operation {
        case .box(let origin, let size, let datum):
            stepField("Width (X)", size.x) { model.updateStep(.box(origin: origin, size: Vector3(x: $0, y: size.y, z: size.z), datum: datum)) }
            stepField("Depth (Y)", size.y) { model.updateStep(.box(origin: origin, size: Vector3(x: size.x, y: $0, z: size.z), datum: datum)) }
            stepField("Height (Z)", size.z) { model.updateStep(.box(origin: origin, size: Vector3(x: size.x, y: size.y, z: $0), datum: datum)) }
        case .cylinder(let base, let axis, let radius, let height):
            stepField("Diameter", radius * 2) { model.updateStep(.cylinder(base: base, axis: axis, radius: $0 / 2, height: height)) }
            stepField("Height", height) { model.updateStep(.cylinder(base: base, axis: axis, radius: radius, height: $0)) }
        case .revolve(let sketch, let region, let axis, let angle):
            stepField("Angle", angle, unit: "°") { model.updateStep(.revolve(sketch: sketch, region: region, axis: axis, angle: $0)) }
            Button("Edit Sketch") { model.closeStep(); model.editSketchFeature(step) }.buttonStyle(.bordered)
        case .fillet(let junction, let radius):
            SegmentedButtons(selection: Binding(get: { FilletChamferKind.fillet }, set: {
                if $0 == .chamfer { model.updateStep(.chamfer(junction: junction, distance: radius, angle: nil)) }
            }), options: [.init(value: .fillet, title: "Fillet"), .init(value: .chamfer, title: "Chamfer")])
            stepField("Radius", radius) { model.updateStep(.fillet(junction: junction, radius: $0)) }
        case .chamfer(let junction, let distance, let angle):
            SegmentedButtons(selection: Binding(get: { FilletChamferKind.chamfer }, set: {
                if $0 == .fillet { model.updateStep(.fillet(junction: junction, radius: distance)) }
            }), options: [.init(value: .fillet, title: "Fillet"), .init(value: .chamfer, title: "Chamfer")])
            stepField("Distance", distance) { model.updateStep(.chamfer(junction: junction, distance: $0, angle: angle)) }
        case .boolean(let op, let target, let tool):
            SegmentedButtons(
                selection: Binding(get: { op }, set: { model.updateStep(.boolean(op: $0, target: target, tool: tool)) }),
                options: Self.booleanOptions)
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
        case .mirror(let node, let origin, let normal, let keep, let ref):
            SegmentedButtons(
                selection: Binding(get: { keep }, set: { model.updateStep(.mirror(node: node, origin: origin, normal: normal, keepOriginal: $0, reference: ref)) }),
                options: [.init(value: true, title: "Join both"), .init(value: false, title: "Reflection only")])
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
        case .replaceFace, .extrude:
            EmptyView()
        }
    }

    private static let booleanOptions: [SegmentedButtons<BooleanOp>.Option] = [
        .init(value: .union, title: "Join"), .init(value: .subtract, title: "Cut"), .init(value: .intersect, title: "Intersect"),
    ]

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

    // MARK: - Push/Pull (U5; a curved face's offset folded in by U13)

    @ViewBuilder
    private var pushPullInspector: some View {
        panelHeader("Push/Pull")
        if model.pushPullFace != nil {
            NumericField(title: "Distance", value: Binding(get: { model.pushPullDistance },
                                                          set: { model.setDragHandleValue(.pushPull, $0) }))
        } else if model.offsetFaceTarget != nil {
            NumericField(title: "Distance", value: Binding(get: { model.offsetFaceDistance },
                                                          set: { model.setDragHandleValue(.offsetFace, $0) }))
        } else {
            waiting("Tap a face, then drag its arrow.")
        }
    }

    // MARK: - Combine (U13: Union / Subtract / Intersect)

    @ViewBuilder
    private var combineInspector: some View {
        panelHeader("Combine")
        SegmentedButtons(selection: $model.combineOp, options: Self.booleanOptions)
    }

    // MARK: - Modify tools (ROADMAP.md Phase U11)

    @ViewBuilder
    private var mirrorInspector: some View {
        panelHeader("Mirror")
        if model.modifyBody == nil {
            waiting("Tap a body.")
        } else {
            SegmentedButtons(selection: Binding(get: { model.mirrorPlane }, set: { model.mirrorPlane = $0 }),
                             options: [.init(value: .yz, title: "YZ"), .init(value: .xz, title: "XZ"), .init(value: .xy, title: "XY")]
                                + (Self.isPicked(model.mirrorPlane) ? [.init(value: model.mirrorPlane, title: "Picked")] : []))
            SegmentedButtons(selection: $model.mirrorKeepOriginal,
                             options: [.init(value: true, title: "Join both"), .init(value: false, title: "Reflection only")])
        }
    }

    private static func isPicked(_ plane: MirrorPlane) -> Bool {
        if case .picked = plane { return true }
        return false
    }

    @ViewBuilder
    private var patternInspector: some View {
        panelHeader("Pattern")
        if model.modifyBody == nil && !model.hasPatternSession {
            waiting("Tap a body.")
        } else {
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
                if model.patternAxisPick == nil {
                    waiting("Or tap an edge, a round face or a plane to turn about it.")
                        .accessibilityIdentifier("pattern.axisHint")
                }
            }
        }
    }

    @ViewBuilder
    private var shellInspector: some View {
        panelHeader("Shell")
        if model.hasShellSession {
            Text("\(model.shellOpenFaceCount) open face(s) -- tap more to open them.")
                .font(.caption).foregroundStyle(.muted).panelText()
        } else {
            waiting("Tap the faces to leave open.")
        }
        NumericField(title: "Thickness", value: $model.shellThickness) {
            if model.hasShellSession { model.applyShell() }
        }
        if model.shellBodyHasFillet {
            // Only when it applies (U13): it was a standing warning on every Shell.
            Text("⚠ This body is filleted -- OCCT often can't hollow it. Shell before filleting.")
                .font(.caption2).foregroundStyle(.orange).panelText()
        }
    }

    @ViewBuilder
    private var replaceFaceInspector: some View {
        panelHeader("Replace Face")
        if let plan = model.replaceFacePlan {
            Text("The face moves onto \(plan.targetName).")
                .font(.caption).foregroundStyle(.muted).panelText()
        } else {
            waiting(model.replaceFaceHint)
        }
        if model.selection.faces.count == 2 {
            Button("Swap") { model.replaceFaceSwapped.toggle() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("replaceFace.swap")
        }
    }

    // MARK: - Construction plane (ROADMAP.md Phase U2)

    @ViewBuilder
    private var planeInspector: some View {
        panelHeader("Plane")
        waiting("Parallel to \(model.planeToolBaseDescription).")
        NumericField(title: "Offset", value: $model.newPlaneOffset)
    }

    @ViewBuilder
    private var measureInspector: some View {
        panelHeader("Measure")
        waiting(model.measureMessage ?? "Tap a flat face or an edge.")
        if !model.measurementRows.isEmpty {
            Divider()
            ForEach(model.measurementRows) { row in
                HStack {
                    // Orange: between bodies, tap the label to set it. Lock: on one body, fixed.
                    Image(systemName: row.editable ? "circle.fill" : "lock.fill")
                        .foregroundStyle(row.editable ? Color.orange : Color.teal)
                        .font(.caption)
                        .accessibilityLabel(row.editable ? "Between bodies, editable" : "Same body, fixed")
                    Text("\(LengthUnit.current.formatFixed(row.value)) \(LengthUnit.current.symbol)").font(.caption.monospacedDigit())
                    Spacer()
                    Button(role: .destructive) { model.deleteMeasurement(row.id) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    /// Move and rotate (ROADMAP.md Phase 6i, U8). U13: the offset shows; the
    /// turn and the pivot fold under Rotate until there's a turn to show.
    @ViewBuilder
    private var moveInspector: some View {
        panelHeader("Move")
        if let target = model.moveTargetDescription {
            SegmentedButtons(selection: $model.moveCopyMode,
                             options: [.init(value: false, title: "Move"), .init(value: true, title: "Copy")])
            if model.isMovingACopy {
                HStack {
                    Text("A copy of \(model.moveCopySourceName ?? target).").font(.caption).foregroundStyle(.muted)
                    Button("New Copy") { model.startNewCopy() }.buttonStyle(.bordered).font(.caption)
                }
            }
            let offset = model.moveOffset
            NumericField(title: "X", value: Binding(get: { offset.x }, set: {
                model.setMoveOffset(Vector3(x: $0, y: offset.y, z: offset.z)) }))
            NumericField(title: "Y", value: Binding(get: { offset.y }, set: {
                model.setMoveOffset(Vector3(x: offset.x, y: $0, z: offset.z)) }))
            NumericField(title: "Z", value: Binding(get: { offset.z }, set: {
                model.setMoveOffset(Vector3(x: offset.x, y: offset.y, z: $0)) }))
            MoveRotateSection(model: model)
        } else {
            waiting("Tap a body.")
        }
    }

    // MARK: - Extrusion editing (ROADMAP.md Phase 6e)

    @ViewBuilder
    private var extrudeEditor: some View {
        if let step = model.selectedExtrude, case .extrude(_, _, _, let direction) = step.operation {
            panelHeader("Extrusion")
            if direction != .through {
                NumericField(title: "Distance", value: $model.extrudeEditDistance) {
                    model.applyExtrudeDistance(model.extrudeEditDistance)
                }
            }
            SegmentedButtons(
                selection: Binding(get: { direction }, set: { model.setSelectedExtrudeDirection($0) }),
                options: [
                    .init(value: .positive, title: model.selectedExtrudeIsOnFace ? "Out" : "Up"),
                    .init(value: .negative, title: model.selectedExtrudeIsOnFace ? "Into" : "Down"),
                    .init(value: .symmetric, title: "Both"),
                ] + (model.selectedExtrudeIsOnFace ? [.init(value: .through, title: "Through")] : []))
        }
    }

    /// Step one of a sketch: pick the surface. A tapped flat face or plane
    /// starts the sketch at once (U13).
    @ViewBuilder
    private var surfaceChooser: some View {
        panelHeader("Sketch on…", confirms: false)
        if let problem = model.faceSelectionProblem {
            Text(problem).font(.caption).foregroundStyle(.orange).panelText()
        } else {
            waiting("Tap a flat face or a plane, or:")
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
        panelHeader("Box")
        NumericField(title: "Width (X)", value: $model.newBoxSize.x)
        NumericField(title: "Depth (Y)", value: $model.newBoxSize.y)
        NumericField(title: "Height (Z)", value: $model.newBoxSize.z)
    }

    @ViewBuilder
    private var cylinderInspector: some View {
        panelHeader("Cylinder")
        NumericField(title: "Diameter", value: $model.newCylinderDiameter)
        NumericField(title: "Height", value: $model.newCylinderHeight)
    }

    // MARK: - Sketch (ROADMAP.md Phase 4, extended Phase 5: dimensioning + re-edit)

    /// The open sketch (its Cancel / Finish are on the top bar since U2).
    @ViewBuilder
    private var sketchInspector: some View {
        if model.pendingArc != nil {
            waiting("Now touch the arc's third point.")
        } else if let hint = Self.toolHint(model.toolMode) {
            waiting(hint)
        }

        // ROADMAP.md Phase U9: typing while drawing fixes the length (⚠).
        if let typed = model.typedStrokeLength {
            Text("\(model.toolMode == .circle ? "Radius" : "Length") \(typed) \(LengthUnit.current.symbol)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .accessibilityIdentifier("typedLength")
        }
        if model.toolMode == .arc || model.toolMode == .arcCenter {
            // U13: one Arc tool, two forms.
            SegmentedButtons(selection: Binding(get: { model.toolMode }, set: { form in
                model.arcForm = form
                model.selectTool(form)
            }), options: [.init(value: .arc, title: "3 points"), .init(value: .arcCenter, title: "Centre")])
        }
        if model.toolMode == .rectangle {
            // Round 4: from a corner, or from its centre (snap that to a
            // circle's centre and the rectangle stays centred on it).
            SegmentedButtons(selection: $model.rectangleFromCentre,
                             options: [.init(value: false, title: "Corner"), .init(value: true, title: "Centre")])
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
        }

        if let text = model.selectedText {
            SketchTextEditor(model: model, text: text)
        }

        if let selection = model.sketchSelectionDescription {
            HStack {
                Text(selection).font(.caption.weight(.semibold))
                Spacer()
                Button(role: .destructive) { model.deleteSketchSelection() } label: {
                    Label("Delete", systemImage: "minus.circle").font(.caption)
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

        // Re-editing a committed feature re-applies its own extrude/revolve
        // choice on Update, so the choice shows here; a new sketch finishes
        // as a plain profile (ROADMAP.md Phase 5b).
        if model.isEditingExistingSketch {
            SegmentedButtons(
                selection: $model.sketchOpMode,
                options: [.init(value: .extrude, title: "Extrude"), .init(value: .revolve, title: "Revolve")])
            if model.sketchOpMode == .extrude {
                NumericField(title: "Extrude distance", value: $model.extrudeDistance)
            } else {
                NumericField(title: "Revolve angle", value: $model.revolveAngle)
            }
        }

        if let sketchErrorMessage = model.sketchErrorMessage {
            Text(sketchErrorMessage)
                .font(.caption)
                .foregroundStyle(.red)
                .panelText()
        }
    }

    /// What an armed pen wants, in a few words; nothing for Select (U13: the
    /// select hint was a standing paragraph).
    private static func toolHint(_ mode: ToolMode) -> String? {
        switch mode {
        case .none, .line, .rectangle, .circle, .point: return nil
        case .arc: return "Drag start to end, then touch a point on the arc."
        case .arcCenter: return "Drag centre to start, then touch where it ends."
        case .polygon: return "Drag from the centre out."
        case .trim: return "Tap a piece to cut it away."
        case .text: return "Tap where the text goes."
        case .extend: return "Tap near an end to grow it."
        }
    }

    // MARK: - Extrude/Revolve tool (ROADMAP.md Phase 6a)

    /// A region selected: its distance and the button. U13: the direction
    /// and Auto / New Body / Join / Cut fold under More -- the arrow already
    /// covers the usual case (on a face, out joins and in cuts), and seven
    /// segmented options stood between a region and its extrusion.
    @ViewBuilder
    private var extrudeRevolveTool: some View {
        if !model.isEditingExistingSketch, !model.canExtrudeSelectedRegion {
            if model.regionCount == 0, model.toolMode == .none {
                waiting("Close a shape to extrude it.")
            } else if model.regionCount > 0, model.toolMode == .none, model.sketchSelectionDescription == nil {
                waiting("Tap inside a shape to extrude it.")
            }
        } else if !model.isEditingExistingSketch {
            Divider()
            SegmentedButtons(selection: $model.sketchOpMode,
                             options: [.init(value: .extrude, title: "Extrude"), .init(value: .revolve, title: "Revolve")])
            if model.sketchOpMode == .extrude {
                if model.extrudeDirection != .through {
                    NumericField(title: "Distance", value: $model.extrudeDistance)
                }
                // Before More, not after: opened, More's two rows pushed the
                // button off the end of the iPhone's one-row panel (found by
                // the U13 UI tests).
                Button(model.selectedRegionIsBuilt ? "Update" : Self.extrudeButtonTitle(for: model.extrudeResult)) { model.extrudeSelectedRegion() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("extrude.apply")
                // Round 5 (Adam: "a cut that makes a hole through the object
                // it's on -- how?"): the hole, in one tap, on a face.
                if model.isSketchingOnAFace, model.extrudeDirection != .through {
                    Button("Cut Through") { model.cutThroughSelectedRegion() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("extrude.cutThrough")
                }
                ExtrudeMoreOptions(model: model)
            } else {
                NumericField(title: "Angle", value: $model.revolveAngle, unit: "°")
                Button(model.selectedRegionIsBuilt ? "Update" : "Revolve") { model.revolveSelectedRegion() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("revolve.apply")
            }
            if model.sketchOpMode == .extrude, model.extrudeResult == .cut, model.extrudeDirection == .positive {
                // Easy to do by accident after overriding the direction, and
                // it silently produces a boolean that removes nothing.
                Text("Cutting outward from the face won't remove any material.")
                    .font(.caption).foregroundStyle(.orange).panelText()
            }
        }
    }

    private static func extrudeButtonTitle(for result: ExtrudeResult) -> String {
        switch result {
        case .auto, .newBody: return "Extrude"
        case .join: return "Extrude and Join"
        case .cut: return "Cut"
        }
    }

    // MARK: - Fillet (U13: chamfer is a choice in it, not a second tool)

    @ViewBuilder
    private var filletInspector: some View {
        panelHeader(model.filletChamferKind == .fillet ? "Fillet" : "Chamfer")
        SegmentedButtons(selection: $model.filletChamferKind,
                         options: [.init(value: .fillet, title: "Fillet"), .init(value: .chamfer, title: "Chamfer")])
        if let body = model.filletTarget {
            // No edges tapped rounds every edge (U13: no All / Tap switch).
            let edges = model.pickedEdgePoints.count
            Text(edges == 0 ? "\(body.name): every edge -- or tap edges to pick them."
                 : "\(body.name): \(edges) edge\(edges == 1 ? "" : "s")")
                .font(.caption).foregroundStyle(.muted).panelText()
            NumericField(title: model.filletChamferKind == .fillet ? "Radius" : "Distance", value: $model.filletChamferValue) {
                // With a step already made, a typed value changes it (U8).
                if model.hasFilletSession { model.applyFilletOrChamfer() }
            }
        } else {
            waiting("Tap a body or its edges.")
        }
    }
}

/// Extrude's direction and what it makes, folded away (U13). In the
/// iPhone's one-row panel they open in a popover: unfolded inline they ran
/// off the end of the row, out of reach (found by the U13 UI tests).
private struct ExtrudeMoreOptions: View {
    @ObservedObject var model: AppModel
    @State private var open = false
    @Environment(\.toolPanelIsSheet) private var isSheet

    var body: some View {
        if isSheet {
            Button(summary) { open = true }
                .font(.caption)
                .buttonStyle(.bordered)
                .popover(isPresented: $open) {
                    options
                        .padding(12)
                        .environment(\.toolPanelIsSheet, false)
                        .presentationCompactAdaptation(.popover)
                }
        } else {
            DisclosureGroup(isExpanded: $open) {
                options.padding(.top, 4)
            } label: {
                Text(summary).font(.caption)
            }
        }
    }

    private var options: some View {
            VStack(alignment: .leading, spacing: 8) {
                SegmentedButtons(
                    selection: $model.extrudeDirection,
                    options: [
                        .init(value: .positive, title: model.isSketchingOnAFace ? "Out" : "Up"),
                        .init(value: .negative, title: model.isSketchingOnAFace ? "Into" : "Down"),
                        .init(value: .symmetric, title: "Both"),
                    ] + (model.isSketchingOnAFace ? [.init(value: .through, title: "Through")] : []))
                SegmentedButtons(
                    selection: $model.extrudeResult,
                    options: [
                        .init(value: .auto, title: "Auto"),
                        .init(value: .newBody, title: "New Body"),
                        .init(value: .join, title: "Join"),
                        .init(value: .cut, title: "Cut"),
                    ])
            }
    }

    /// What's chosen, so a non-default choice isn't hidden behind the fold.
    private var summary: String {
        var parts: [String] = []
        if model.extrudeDirection == .symmetric { parts.append("both ways") }
        else if model.extrudeDirection == .through { parts.append("through") }
        else if model.extrudeDirection == .negative, model.extrudeResult != .cut { parts.append(model.isSketchingOnAFace ? "into" : "down") }
        switch model.extrudeResult {
        case .auto: break
        case .newBody: parts.append("new body")
        case .join: parts.append("join")
        case .cut: parts.append("cut")
        }
        return parts.isEmpty ? "More" : "More: " + parts.joined(separator: ", ")
    }
}

/// Move's turn and pivot, folded until there's a turn (U13).
private struct MoveRotateSection: View {
    @ObservedObject var model: AppModel
    @State private var open = false

    var body: some View {
        let turn = model.moveRotation
        let turned = turn.x != 0 || turn.y != 0 || turn.z != 0
        DisclosureGroup(isExpanded: Binding(get: { open || turned || model.pickingMovePivot }, set: { open = $0 })) {
            VStack(alignment: .leading, spacing: 8) {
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
            }
            .padding(.top, 4)
        } label: {
            Text("Rotate").font(.caption)
        }
    }
}

/// The selected text's settings (ROADMAP.md U13): its words, how it's
/// turned, its size and font. Drag it on the canvas to move it; select it
/// with an edge to set its distance from that edge; Extrude below makes it
/// solid, joined or cut. Round 3: the turn comes right after the words, with
/// 15-degree buttons -- at the end of the iPhone row it was out of sight.
private struct SketchTextEditor: View {
    @ObservedObject var model: AppModel
    let text: SketchText

    var body: some View {
        TextField("Text", text: Binding(get: { text.string }, set: { value in
            model.updateSelectedText { $0.string = value }
        }))
        .textFieldStyle(.roundedBorder)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .frame(minWidth: 140)
        .accessibilityIdentifier("text.string")

        switch text.placement {
        case .atPoint(_, let angle), .straight(_, let angle):
            HStack(spacing: 4) {
                Button { model.turnSelectedText(by: 15) } label: { Image(systemName: "rotate.left") }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Turn left 15 degrees")
                NumericField(title: "Angle", value: Binding(get: { angle * 180 / .pi }, set: { degrees in
                    model.updateSelectedText {
                        if case .atPoint(let p, _) = $0.placement { $0.placement = .atPoint(p, angle: degrees * .pi / 180) }
                    }
                }), unit: "°")
                Button { model.turnSelectedText(by: -15) } label: { Image(systemName: "rotate.right") }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Turn right 15 degrees")
            }
        case .alongCircle(let circle, let centerAngle, let outside):
            SegmentedButtons(selection: Binding(get: { outside }, set: { value in
                model.updateSelectedText { $0.placement = .alongCircle(circle, centerAngle: centerAngle, outside: value) }
            }), options: [.init(value: true, title: "Outside"), .init(value: false, title: "Inside")])
            NumericField(title: "Position", value: Binding(get: { centerAngle * 180 / .pi }, set: { degrees in
                model.updateSelectedText { $0.placement = .alongCircle(circle, centerAngle: degrees * .pi / 180, outside: outside) }
            }), unit: "°")
        }

        NumericField(title: "Height", value: Binding(get: { text.height }, set: { value in
            model.updateSelectedText { $0.height = max(0.1, value) }
        }))

        Picker("Font", selection: Binding(get: { text.fontName }, set: { name in
            model.updateSelectedText { $0.fontName = name }
        })) {
            // A font we don't list (say, from another device) still shows.
            if !model.textFonts.contains(where: { $0.postScriptName == text.fontName }) {
                Text(text.fontName).tag(text.fontName)
            }
            ForEach(model.textFonts, id: \.postScriptName) { font in
                Text(font.family).font(.custom(font.postScriptName, size: 15)).tag(font.postScriptName)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("text.font")
    }
}
