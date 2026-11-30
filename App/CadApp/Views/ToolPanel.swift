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
        // A sketch's panel only when it has something to set (HANDOFF 6.5.1):
        // most of the time it held one hint line, a whole card over the
        // canvas -- the hint is under "Sketch" in the top bar now.
        if model.activeSketchIsPresent { return model.sketchPanelHasControls }
        return model.activeTool != nil || model.selectedExtrude != nil || model.editingStep != nil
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
                case .split?: splitInspector
                case .hole?: holeInspector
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
        panelHeader(confirms: confirms) { Text(title).font(.headline).lineLimit(1) }
    }

    /// One row: `leading` -- a title, or the panel's own controls (Fillet ▾
    /// and its radius) -- then ✕ and ✓ (in the iPhone row they used to stack
    /// under the title, 54 pt tall).
    @ViewBuilder
    private func panelHeader<Leading: View>(confirms: Bool = true, @ViewBuilder leading: () -> Leading) -> some View {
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
        HStack(spacing: 8) {
            leading()
            if !isSheet { Spacer(minLength: 4) }
            buttons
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
            AxisFields(titles: ["Width (X)", "Depth (Y)", "Height (Z)"], values: size) {
                model.updateStep(.box(origin: origin, size: $0, datum: datum))
            }
        case .cylinder(let base, let axis, let radius, let height):
            stepField("Diameter", radius * 2) { model.updateStep(.cylinder(base: base, axis: axis, radius: $0 / 2, height: height)) }
            stepField("Height", height) { model.updateStep(.cylinder(base: base, axis: axis, radius: radius, height: $0)) }
        case .revolve(let sketch, let region, let axis, let angle):
            stepField("Angle", angle, unit: "°") { model.updateStep(.revolve(sketch: sketch, region: region, axis: axis, angle: $0)) }
            Button("Edit Sketch") { model.closeStep(); model.editSketchFeature(step) }.buttonStyle(.bordered)
        case .fillet(let junction, let radius):
            Dropdown(label: "Kind", selection: Binding(get: { FilletChamferKind.fillet }, set: {
                if $0 == .chamfer { model.updateStep(.chamfer(junction: junction, distance: radius, angle: nil)) }
            }), items: Self.filletKindItems, identifier: "step.filletKind")
            stepField("Radius", radius) { model.updateStep(.fillet(junction: junction, radius: $0)) }
        case .chamfer(let junction, let distance, let angle):
            Dropdown(label: "Kind", selection: Binding(get: { FilletChamferKind.chamfer }, set: {
                if $0 == .fillet { model.updateStep(.fillet(junction: junction, radius: distance)) }
            }), items: Self.filletKindItems, identifier: "step.filletKind")
            stepField("Distance", distance) { model.updateStep(.chamfer(junction: junction, distance: $0, angle: angle)) }
        case .boolean(let op, let target, let tool):
            Dropdown(label: "Combine", selection: Binding(get: { op }, set: { model.updateStep(.boolean(op: $0, target: target, tool: tool)) }),
                     items: Self.booleanItems, identifier: "step.booleanOp")
        case .transform(let node, let matrix):
            // A Move: its translation and its turn about the origin (U8).
            if matrix.isRigid {
                let t = matrix.translationPart, e = matrix.eulerDegrees
                AxisFields(titles: ["X", "Y", "Z"], values: t) { model.updateStep(Self.moved(node, matrix, $0)) }
                AxisFields(titles: ["Rotate X", "Rotate Y", "Rotate Z"], values: e, unit: "°") {
                    model.updateStep(Self.turned(node, matrix, $0))
                }
            }
        case .pushPull(let node, let point, let normal, let distance):
            stepField("Distance", distance) { model.updateStep(.pushPull(node: node, point: point, normal: normal, distance: $0)) }
        case .mirror(let node, let origin, let normal, let keep, let ref):
            Dropdown(label: "Keep", selection: Binding(get: { keep }, set: {
                model.updateStep(.mirror(node: node, origin: origin, normal: normal, keepOriginal: $0, reference: ref))
            }), items: Self.mirrorKeepItems, identifier: "step.mirrorKeep")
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
        case .replaceFace, .extrude, .split, .hole:
            EmptyView()
        }
    }

    private static let booleanItems: [Dropdown<BooleanOp>.Item] = [
        .init(value: .union, title: "Join"), .init(value: .subtract, title: "Cut"), .init(value: .intersect, title: "Intersect"),
    ]
    private static let mirrorKeepItems: [Dropdown<Bool>.Item] = [
        .init(value: true, title: "Join both"), .init(value: false, title: "Reflection only"),
    ]
    private static let filletKindItems: [Dropdown<FilletChamferKind>.Item] = [
        .init(value: .fillet, title: "Fillet"), .init(value: .chamfer, title: "Chamfer"),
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
        panelHeader {
            Text("Combine").font(.headline).lineLimit(1)
            Dropdown(label: "Combine", selection: $model.combineOp, items: Self.booleanItems, identifier: "combine.op")
        }
    }

    // MARK: - Modify tools (ROADMAP.md Phase U11)

    @ViewBuilder
    private var mirrorInspector: some View {
        panelHeader("Mirror")
        if model.modifyBody == nil {
            waiting("Tap a body.")
        } else {
            // `[YZ ▾] [Join both ▾]` (HANDOFF 6.5.10: two segmented rows).
            HStack(spacing: 6) {
                Dropdown(label: "Mirror plane", selection: Binding(get: { model.mirrorPlane }, set: { model.mirrorPlane = $0 }),
                         items: [.init(value: .yz, title: "YZ"), .init(value: .xz, title: "XZ"), .init(value: .xy, title: "XY")]
                            + (Self.isPicked(model.mirrorPlane) ? [.init(value: model.mirrorPlane, title: "Picked")] : []),
                         identifier: "mirror.plane")
                Dropdown(label: "Keep", selection: $model.mirrorKeepOriginal, items: Self.mirrorKeepItems, identifier: "mirror.keep")
            }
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
            // One row (HANDOFF 6.5.7: five): what kind, about which axis,
            // how many, how far apart (or round).
            HStack(spacing: 6) {
                Dropdown(label: "Kind", selection: $model.patternKind,
                         items: [.init(value: .linear, title: "Linear"), .init(value: .circular, title: "Circular")],
                         identifier: "pattern.kind")
                Dropdown(label: "Axis", selection: Binding(get: { model.patternAxisPick == nil ? model.patternAxis : -1 }, set: {
                    guard $0 >= 0 else { return }
                    model.patternAxis = $0
                    model.patternAxisPick = nil
                    model.refreshPatternSession()
                }), items: [.init(value: 0, title: "X"), .init(value: 1, title: "Y"), .init(value: 2, title: "Z")]
                    + (model.patternAxisPick != nil ? [.init(value: -1, title: "Picked")] : []),
                         actions: model.patternKind == .circular ? [.init(title: "Pick axis…", icon: "scope", identifier: "pattern.pickAxis") {
                             model.notice = "Tap an edge, a round face or a plane to turn about it."
                         }] : [],
                         identifier: "pattern.axis")
                NumericField(title: "Count", value: Binding(get: { Double(model.patternCount) },
                                                            set: { model.patternCount = min(50, max(2, Int($0.rounded()))) }),
                             unit: "", shortTitle: "×")
                if model.patternKind == .linear {
                    NumericField(title: "Spacing", value: $model.patternSpacing)
                } else {
                    NumericField(title: "Angle", value: $model.patternAngle, unit: "°")
                }
            }
        }
    }

    /// Hole (HANDOFF 6.6.7): `[M3 ▾] [Counterbore ▾] [⌀] [Depth]`, the head's sizes after.
    @ViewBuilder
    private var holeInspector: some View {
        panelHeader("Hole")
        if model.holeSessionNode == nil {
            waiting("Tap a flat face where the hole goes.")
        } else {
            HStack(spacing: 6) {
                Dropdown(label: "Screw", selection: Binding(get: { model.holeSize }, set: { model.pickHoleSize($0) }),
                         items: (HoleSpec.metricSizes + ["Custom"]).map { .init(value: $0, title: $0) }, identifier: "hole.size")
                Dropdown(label: "Head", selection: Binding(get: { model.holeSpec.head }, set: { model.pickHoleHead($0) }),
                         items: [.init(value: .plain, title: "Plain"), .init(value: .counterbore, title: "Counterbore"),
                                 .init(value: .countersink, title: "Countersink")], identifier: "hole.head")
                NumericField(title: "Diameter", value: Binding(get: { model.holeSpec.diameter }, set: {
                    model.holeSize = "Custom"; model.holeSpec.diameter = $0 }))
                NumericField(title: "Depth", value: $model.holeSpec.depth)
            }
            if model.holeSpec.head != .plain {
                HStack(spacing: 6) {
                    NumericField(title: "Head ⌀", value: Binding(get: { model.holeSpec.headDiameter }, set: {
                        model.holeSize = "Custom"; model.holeSpec.headDiameter = $0 }))
                    if model.holeSpec.head == .counterbore {
                        NumericField(title: "Head depth", value: $model.holeSpec.headDepth)
                    } else {
                        NumericField(title: "Angle", value: $model.holeSpec.sinkAngle, unit: "°")
                    }
                }
            }
            waiting("Depth 0 goes through. Tap the face again to move it.")
        }
    }

    /// Split (HANDOFF 6.6.5): `[Z ▾] [Offset]`, or a tapped face.
    @ViewBuilder
    private var splitInspector: some View {
        panelHeader("Split")
        if model.modifyBody == nil {
            waiting("Tap a body.")
        } else {
            HStack(spacing: 6) {
                Dropdown(label: "Across", selection: Binding(get: { model.splitPickedPlane == nil ? model.splitAxis : -1 }, set: {
                    guard $0 >= 0 else { return }
                    model.splitAxis = $0
                    model.splitPickedPlane = nil
                }), items: [.init(value: 0, title: "X"), .init(value: 1, title: "Y"), .init(value: 2, title: "Z")]
                    + (model.splitPickedPlane != nil ? [.init(value: -1, title: "Face")] : []),
                         identifier: "split.axis")
                if model.splitPickedPlane == nil {
                    NumericField(title: "Offset", value: $model.splitOffset)
                }
            }
            waiting("Or tap a flat face to split along it.")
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
        let report = model.bodyReport
        if !report.isEmpty {
            // HANDOFF 6.6.4: what the touched body weighs, or two bodies' gap.
            VStack(alignment: .leading, spacing: 2) {
                ForEach(report, id: \.self) { Text($0).font(.caption.monospacedDigit()) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("measure.bodyReport")
            if report.count == 3 {
                Dropdown(label: "Material", selection: Binding(get: { model.material }, set: { model.material = $0 }),
                         items: AppModel.Material.allCases.map { .init(value: $0, title: $0.rawValue) },
                         identifier: "measure.material")
            }
        }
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
            AxisFields(titles: ["X", "Y", "Z"], values: model.moveOffset) { model.setMoveOffset($0) }
            MoveRotateSection(model: model)
        } else {
            waiting("Tap a body.")
        }
    }

    // MARK: - Extrusion editing (ROADMAP.md Phase 6e)

    @ViewBuilder
    private var extrudeEditor: some View {
        if let step = model.selectedExtrude, case .extrude(_, _, _, let direction) = step.operation {
            // One row (was three): which way, how far, ✕ ✓ -- the selection
            // already says it's an extrusion.
            panelHeader {
                Dropdown(label: "Direction",
                         selection: Binding(get: { direction }, set: { model.setSelectedExtrudeDirection($0) }),
                         items: Self.directionItems(onFace: model.selectedExtrudeIsOnFace),
                         iconOnly: true, identifier: "extrude.direction")
                if direction != .through {
                    NumericField(title: "Distance", value: $model.extrudeEditDistance) {
                        model.applyExtrudeDistance(model.extrudeEditDistance)
                    }
                }
            }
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
        AxisFields(titles: ["Width (X)", "Depth (Y)", "Height (Z)"], values: model.newBoxSize) { model.newBoxSize = $0 }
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
        if model.toolMode == .slot {
            NumericField(title: "Width", value: $model.slotWidth)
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

        // (What's selected, and Delete, are on the Smart menu just above --
        // the panel repeated both, a row of its own.)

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
    static func toolHint(_ mode: ToolMode) -> String? {
        switch mode {
        case .none, .line, .rectangle, .circle, .point: return nil
        case .arc: return "Drag start to end, then touch a point on the arc."
        case .arcCenter: return "Drag centre to start, then touch where it ends."
        case .polygon: return "Drag from the centre out."
        case .slot: return "Drag from one end's centre to the other's."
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
            EmptyView() // what to do next is the top bar's hint (`AppModel.sketchHint`)
        } else if !model.isEditingExistingSketch {
            // Two short rows (one on iPhone), was up to eight: what it makes
            // and which way as drop-downs, then how far and the button.
            HStack(spacing: 6) {
                Dropdown(label: "Result", selection: extrudeChoice, items: extrudeChoiceItems,
                         actions: model.isSketchingOnAFace && model.sketchOpMode == .extrude
                            ? [.init(title: "Cut Through", icon: "scissors", identifier: "extrude.cutThrough") {
                                model.cutThroughSelectedRegion() }] : [],
                         identifier: "extrude.result")
                if model.sketchOpMode == .extrude {
                    Dropdown(label: "Direction", selection: $model.extrudeDirection,
                             items: Self.directionItems(onFace: model.isSketchingOnAFace),
                             iconOnly: true, identifier: "extrude.direction")
                }
            }
            HStack(spacing: 6) {
                if model.sketchOpMode == .extrude {
                    if model.extrudeDirection != .through {
                        NumericField(title: "Distance", value: $model.extrudeDistance)
                    }
                    Button(model.selectedRegionIsBuilt ? "Update" : Self.extrudeButtonTitle(for: model.extrudeResult)) {
                        model.extrudeSelectedRegion()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("extrude.apply")
                } else {
                    NumericField(title: "Angle", value: $model.revolveAngle, unit: "°")
                    Button(model.selectedRegionIsBuilt ? "Update" : "Revolve") { model.revolveSelectedRegion() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("revolve.apply")
                }
            }
            if model.sketchOpMode == .extrude, model.extrudeResult == .cut, model.extrudeDirection == .positive {
                // Easy to do by accident after overriding the direction, and
                // it silently produces a boolean that removes nothing.
                Text("Cutting outward from the face won't remove any material.")
                    .font(.caption).foregroundStyle(.orange).panelText()
            }
        }
    }

    /// Extrude's result and Revolve, one choice: what a region becomes.
    private enum ExtrudeChoice: Hashable { case auto, newBody, join, cut, revolve }

    private var extrudeChoice: Binding<ExtrudeChoice> {
        Binding(get: {
            if model.sketchOpMode == .revolve { return .revolve }
            switch model.extrudeResult {
            case .auto: return .auto
            case .newBody: return .newBody
            case .join: return .join
            case .cut: return .cut
            }
        }, set: { choice in
            if choice == .revolve { model.sketchOpMode = .revolve; return }
            model.sketchOpMode = .extrude
            switch choice {
            case .auto: model.extrudeResult = .auto
            case .newBody: model.extrudeResult = .newBody
            case .join: model.extrudeResult = .join
            case .cut:
                model.extrudeResult = .cut
                // A cut out of the face removes nothing: picking Cut means into it.
                if model.isSketchingOnAFace, model.extrudeDirection == .positive { model.extrudeDirection = .negative }
            case .revolve: break
            }
        })
    }

    private var extrudeChoiceItems: [Dropdown<ExtrudeChoice>.Item] {
        [.init(value: .auto, title: "Extrude", icon: "square.stack.3d.up"),
         .init(value: .newBody, title: "New Body", icon: "plus.square.on.square"),
         .init(value: .join, title: "Join", icon: "square.on.square.squareshape.controlhandles"),
         .init(value: .cut, title: "Cut", icon: "minus.square"),
         .init(value: .revolve, title: "Revolve", icon: "arrow.triangle.2.circlepath")]
    }

    static func directionItems(onFace: Bool) -> [Dropdown<ExtrudeDirection>.Item] {
        [.init(value: .positive, title: onFace ? "Out" : "Up", icon: "arrow.up"),
         .init(value: .negative, title: onFace ? "Into" : "Down", icon: "arrow.down"),
         .init(value: .symmetric, title: "Both", icon: "arrow.up.and.down")]
            + (onFace ? [.init(value: .through, title: "Through", icon: "arrow.down.to.line")] : [])
    }

    private static func extrudeButtonTitle(for result: ExtrudeResult) -> String {
        switch result {
        case .auto, .newBody: return "Extrude"
        case .join: return "Extrude"
        case .cut: return "Cut"
        }
    }

    // MARK: - Fillet (U13: chamfer is a choice in it, not a second tool)

    @ViewBuilder
    private var filletInspector: some View {
        // One row (was four): Fillet ▾ / Chamfer ▾ in place of a title and a
        // segmented control saying the same, its size, ✕ ✓.
        panelHeader {
            Dropdown(label: "Kind", selection: $model.filletChamferKind,
                     items: [.init(value: .fillet, title: "Fillet", icon: "rectangle.roundedtop"),
                             .init(value: .chamfer, title: "Chamfer", icon: "skew")],
                     identifier: "fillet.kind")
            if model.filletTarget != nil {
                NumericField(title: model.filletChamferKind == .fillet ? "Radius" : "Distance", value: $model.filletChamferValue) {
                    // With a step already made, a typed value changes it (U8).
                    if model.hasFilletSession { model.applyFilletOrChamfer() }
                }
            }
        }
        if model.filletTarget != nil {
            // No edges tapped rounds every edge (U13: no All / Tap switch).
            let edges = model.pickedEdgePoints.count
            Text(edges == 0 ? "Every edge -- or tap edges to pick them." : "\(edges) edge\(edges == 1 ? "" : "s")")
                .font(.caption2).foregroundStyle(.muted).panelText()
        } else {
            waiting("Tap a body or its edges.")
        }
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
                AxisFields(titles: ["Rotate X", "Rotate Y", "Rotate Z"], values: turn, unit: "°") { model.setMoveRotation($0) }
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
        .frame(minWidth: 110) // was 140: the iPhone row overflowed (HANDOFF 6.5.5)
        .accessibilityIdentifier("text.string")

        switch text.placement {
        case .atPoint(_, let angle), .straight(_, let angle):
            // The ±15° turns inside the angle's own box (HANDOFF 6.5.5: two
            // bordered buttons either side of it).
            HStack(spacing: 0) {
                Button { model.turnSelectedText(by: 15) } label: {
                    Image(systemName: "rotate.left").frame(width: 28, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel("Turn left 15 degrees")
                NumericField(title: "Angle", value: Binding(get: { angle * 180 / .pi }, set: { degrees in
                    model.updateSelectedText {
                        if case .atPoint(let p, _) = $0.placement { $0.placement = .atPoint(p, angle: degrees * .pi / 180) }
                    }
                }), unit: "°", shortTitle: "∠")
                Button { model.turnSelectedText(by: -15) } label: {
                    Image(systemName: "rotate.right").frame(width: 28, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel("Turn right 15 degrees")
            }
            .buttonStyle(.plain)
            .font(.caption)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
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

        // "Aa ▾" (HANDOFF 6.5.5: the font's name took a third of the row).
        // A font we don't list (say, from another device) still shows.
        let fonts = (model.textFonts.contains(where: { $0.postScriptName == text.fontName }) ? [] : [(family: text.fontName, postScriptName: text.fontName)])
            + model.textFonts
        Dropdown(label: "Font", selection: Binding(get: { text.fontName }, set: { name in
            model.updateSelectedText { $0.fontName = name }
        }), items: fonts.map { .init(value: $0.postScriptName, title: $0.family, icon: nil) },
                 iconOnly: true, identifier: "text.font", buttonTitle: "Aa")
    }
}

extension AppModel {
    /// What the open sketch is waiting for, in a few words -- under "Sketch"
    /// in the top bar (HANDOFF 6.5.1).
    var sketchHint: String? {
        if pendingArc != nil { return "Now touch the arc's third point." }
        if let hint = ToolPanelContent.toolHint(toolMode) { return hint }
        guard toolMode == .none, !isEditingExistingSketch, !canExtrudeSelectedRegion else { return nil }
        if regionCount == 0 { return "Close a shape to extrude it." }
        if sketchSelectionDescription == nil {
            // Fully defined is worth knowing at a glance (HANDOFF 6.6.2).
            return sketchFreedom == "Fully defined" ? "Fully defined -- tap inside a shape to extrude it." : "Tap inside a shape to extrude it."
        }
        return nil
    }

    /// Whether the sketch's panel has anything to set or show besides a hint.
    var sketchPanelHasControls: Bool {
        typedStrokeLength != nil || [.arc, .arcCenter, .rectangle, .polygon, .slot].contains(toolMode) || offsetIsAdjustable
            || selectedText != nil || dimensionTarget != nil || (canExtrudeSelectedRegion && !isEditingExistingSketch)
            || isEditingExistingSketch || sketchErrorMessage != nil
    }
}
