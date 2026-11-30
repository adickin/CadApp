import Foundation
import simd
import CadKernel

/// ROADMAP.md Phase U8 items 1-2 (UI design doc SS7: "on-canvas handles for
/// every numeric setting, with the readout next to the pointer"; SS6: "drag a
/// radius handle or type a value"): drag glyphs for a fillet's radius, a box's
/// and a cylinder's sizes, and the Plane tool's offset -- on top of U5's
/// extrude and push/pull glyphs, through the same `DragHandleGeometry`.
extension AppModel {
    /// A world point as the renderer takes it.
    nonisolated func f(_ p: Point3) -> SIMD3<Float> { SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)) }
    nonisolated func f(_ v: Vector3) -> SIMD3<Float> { SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)) }

    // MARK: - Tools starting and ending

    /// Called by `interaction`'s didSet: tools that own a session start or
    /// drop it as the active tool changes, however it changed (Done, picking
    /// the tool again, opening a sketch, undo).
    func interactionDidChange(from old: InteractionMachine) {
        let tool = activeTool
        guard tool != old.activeTool else { return }
        if primitivePreviewNode != nil, tool != .box, tool != .cylinder {
            // Cancel/Done (or the tool tapped again) drops the preview; moving
            // on to another tool or a sketch -- say, sketching on the preview's
            // top face -- keeps it: the box on screen is the box the user made.
            if tool == nil && !interaction.isSketching { discardPrimitivePreview() } else { commitPrimitivePreview() }
        }
        switch old.activeTool {
        case .fillet?: filletSessionNode = nil
        case .move?:
            moveCopySession = nil
            pickingMovePivot = false
            snapGuideLines = []
        default: break
        }
        endModifySessionsIfNeeded()
        // ✕ goes back to the model as it was when this tool opened (U13).
        // After the preview above is committed or dropped, so it's part of
        // what ✕ keeps when one tool hands over to another.
        if tool != nil { notePanelOpened() } else if selectedExtrudeID == nil && editingStepID == nil { panelStartDoc = nil }
        switch tool {
        case .box?: startPrimitivePreview(.box)
        case .cylinder?: startPrimitivePreview(.cylinder)
        default: break
        }
    }

    // MARK: - Box / Cylinder preview

    func primitiveOperation(_ kind: PrimitiveKind) -> CadKernel.Operation {
        switch kind {
        case .box:
            return .box(origin: .zero, size: newBoxSize, datum: BuiltInDatum.worldXY)
        case .cylinder:
            return .cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: newCylinderDiameter / 2, height: newCylinderHeight)
        }
    }

    /// The Box/Cylinder tool shows the body it will make, with arrows on it,
    /// before Add -- in `doc`, kept out of the undo history (see `reevaluate`).
    private func startPrimitivePreview(_ kind: PrimitiveKind) {
        guard primitivePreviewNode == nil else { return }
        primitivePreviewNode = doc.addBody(primitiveOperation(kind))
        evaluateAndAutosave()
    }

    func updatePrimitivePreview() {
        guard let node = primitivePreviewNode, doc.nodes[node] != nil else { return }
        let kind: PrimitiveKind = activeTool == .cylinder ? .cylinder : .box
        doc.replaceOperation(of: node, with: primitiveOperation(kind))
        evaluateAndAutosave()
    }

    /// The preview becomes a body as it stands, as if Add had been pressed.
    private func commitPrimitivePreview() {
        guard let node = primitivePreviewNode, doc.nodes[node] != nil else { return }
        primitivePreviewNode = nil
        reevaluate()
    }

    private func discardPrimitivePreview() {
        guard let node = primitivePreviewNode else { return }
        primitivePreviewNode = nil
        doc.deleteBody(head: node)
        selection.remove { $0.body == node }
        evaluateAndAutosave()
    }

    var primitivePreviewHandles: [DragHandleGeometry] {
        guard let node = primitivePreviewNode, let operation = doc.nodes[node]?.operation else { return [] }
        return sizeHandles(for: operation, placement: .identity)
    }

    // MARK: - Size arrows

    /// Arrows for a box's three sizes (on its +X, +Y, +Z faces) or a
    /// cylinder's diameter (on its side; the arrow travels half the value) and height (on its top), placed where
    /// the body is now -- `placement` carries any Move after the step.
    private func sizeHandles(for operation: CadKernel.Operation, placement: Matrix4) -> [DragHandleGeometry] {
        func w(_ p: Point3) -> SIMD3<Float> { f(placement.apply(p)) }
        func d(_ v: Vector3) -> SIMD3<Float> { simd_normalize(f(placement.applyDirection(v))) }
        switch operation {
        case .box(let origin, let size, let datumID):
            guard let datum = doc.datums[datumID] else { return [] }
            let frame = Matrix4.placement(origin: origin, datum: datum)
            let s = [size.x, size.y, size.z]
            var handles: [DragHandleGeometry] = []
            for axis in 0..<3 {
                var corners: [SIMD3<Float>] = []
                for (a, b) in [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)] {
                    var p = [0.0, 0.0, 0.0]
                    p[axis] = s[axis]
                    p[(axis + 1) % 3] = a * s[(axis + 1) % 3]
                    p[(axis + 2) % 3] = b * s[(axis + 2) % 3]
                    corners.append(w(frame.apply(Point3(x: p[0], y: p[1], z: p[2]))))
                }
                var centre = s.map { $0 / 2 }
                centre[axis] = s[axis]
                var unit = [0.0, 0.0, 0.0]
                unit[axis] = 1
                handles.append(DragHandleGeometry(
                    kind: .boxSize(axis: axis),
                    anchor: w(frame.apply(Point3(x: centre[0], y: centre[1], z: centre[2]))),
                    axis: d(frame.applyDirection(Vector3(x: unit[0], y: unit[1], z: unit[2]))), symmetric: false,
                    outline: corners, value: s[axis], minimum: Self.minExtrudeDistance))
            }
            return handles
        case .cylinder(let base, let axis, let radius, let height):
            let a = axis.normalized
            let side = Datum(origin: base, normal: a).xAxis
            func at(_ along: Double, _ out: Double) -> Point3 {
                Point3(x: base.x + a.x * along + side.x * out, y: base.y + a.y * along + side.y * out,
                       z: base.z + a.z * along + side.z * out)
            }
            let topFrame = Datum(origin: at(height, 0), normal: a)
            var rim: [SIMD3<Float>] = []
            for i in 0..<16 {
                let t = Double(i) / 16 * 2 * .pi
                rim.append(w(topFrame.worldPoint(from: Point2(x: radius * cos(t), y: radius * sin(t)))))
            }
            return [
                DragHandleGeometry(kind: .cylinderDiameter, anchor: w(at(height / 2, radius)), axis: d(side), symmetric: true,
                                   outline: [w(at(0, radius)), w(at(height, radius))], value: radius * 2,
                                   minimum: Self.minExtrudeDistance),
                DragHandleGeometry(kind: .cylinderHeight, anchor: w(at(height, 0)), axis: d(a), symmetric: false,
                                   outline: rim, value: height, minimum: Self.minExtrudeDistance),
            ]
        default:
            return []
        }
    }

    /// A size arrow dragged or typed: the Box/Cylinder tool's fields (which
    /// drive its preview), or the box/cylinder step open in History.
    func applySizeHandle(_ kind: DragHandleKind, value: Double) {
        if primitivePreviewNode != nil {
            switch kind {
            case .boxSize(let axis):
                var size = newBoxSize
                switch axis { case 0: size.x = value; case 1: size.y = value; default: size.z = value }
                newBoxSize = size
            case .cylinderDiameter: newCylinderDiameter = value
            case .cylinderHeight: newCylinderHeight = value
            default: break
            }
            return
        }
        guard let id = editingStepID, let operation = doc.nodes[id]?.operation else { return }
        switch (kind, operation) {
        case (.boxSize(let axis), .box(let origin, var size, let datum)):
            switch axis { case 0: size.x = value; case 1: size.y = value; default: size.z = value }
            doc.replaceOperation(of: id, with: .box(origin: origin, size: size, datum: datum))
        case (.cylinderDiameter, .cylinder(let base, let axis, _, let height)):
            doc.replaceOperation(of: id, with: .cylinder(base: base, axis: axis, radius: value / 2, height: height))
        case (.cylinderHeight, .cylinder(let base, let axis, let radius, _)):
            doc.replaceOperation(of: id, with: .cylinder(base: base, axis: axis, radius: radius, height: value))
        default:
            break
        }
    }

    // MARK: - A History step's handles (U7 + U8)

    var editingStepHandles: [DragHandleGeometry] {
        guard let step = editingStep, !activeSketchIsPresent else { return [] }
        switch step.operation {
        case .box, .cylinder:
            return sizeHandles(for: step.operation, placement: MeasurementResolver.placement(of: step.nodeID, in: doc))
        case .fillet(let junction, let value), .chamfer(let junction, let value, _):
            guard case .selection(let input, let filter) = junction,
                  let body = doc.body(containing: step.nodeID) else { return [] }
            let placement = MeasurementResolver.placement(of: input, in: doc)
            return filletHandle(at: filter.firstPoint.map(placement.apply), on: body, value: value).map { [$0] } ?? []
        default:
            return []
        }
    }

    // MARK: - Plane offset

    /// The plane the Plane tool offsets from: the selected flat face or
    /// plane, else world XY.
    var planeToolBase: Datum {
        if let face = selectedFace {
            // From the face's middle (the selection's point is just somewhere on it).
            if let shape = evaluatedShapes[face.node],
               let plane = try? shape.planarFace(nearestTo: face.point, facing: face.normal) {
                return Datum(origin: plane.origin, normal: face.normal)
            }
            return Datum(origin: face.point, normal: face.normal)
        }
        if let id = selection.planes.first, let datum = doc.datums[id] { return datum }
        return doc.datums[BuiltInDatum.worldXY] ?? BuiltInDatum.all[BuiltInDatum.worldXY]!
    }

    /// Where the Plane tool's plane will go, drawn while the tool is open.
    var planePreviewOutline: [SIMD3<Float>]? {
        guard activeTool == .plane else { return nil }
        let datum = planeToolBase.offsetAlongNormal(by: newPlaneOffset)
        let h = Self.planeDisplayHalfSize
        return [Point2(x: -h, y: -h), Point2(x: h, y: -h), Point2(x: h, y: h), Point2(x: -h, y: h), Point2(x: -h, y: -h)]
            .map { f(datum.worldPoint(from: $0)) }
    }

    var planeOffsetHandle: DragHandleGeometry? {
        guard let outline = planePreviewOutline else { return nil }
        let datum = planeToolBase.offsetAlongNormal(by: newPlaneOffset)
        let n = datum.normal
        return DragHandleGeometry(kind: .planeOffset, anchor: f(datum.origin), axis: SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z)),
                                  symmetric: false, outline: outline, value: newPlaneOffset)
    }

    // MARK: - Fillet / chamfer radius

    /// The radius or distance of this Fillet session's step, if it has one.
    var filletSessionValue: Double? {
        switch filletSessionNode.flatMap({ doc.nodes[$0]?.operation }) {
        case .fillet(_, let r)?: return r
        case .chamfer(_, let d, _)?: return d
        default: return nil
        }
    }

    var hasFilletSession: Bool { filletSessionNode.map { doc.nodes[$0] != nil } ?? false }

    /// The Fillet tool's glyph: on the first selected edge, pointing away
    /// from the body; on a corner of the body when filleting every edge.
    var filletToolHandle: DragHandleGeometry? {
        guard let body = filletTarget else { return nil }
        let point = edgeSelectionMode == .tapToSelect
            ? selection.edges.first(where: { $0.body == body.base })?.point : nil
        if edgeSelectionMode == .tapToSelect, point == nil { return nil }
        return filletHandle(at: point, on: body, value: filletSessionValue ?? filletChamferValue)
    }

    /// A radius glyph at `point` on an edge of `body` (nil: on its top corner).
    /// It points along the edge's outward normal -- away from the body's
    /// middle, square to the edge -- so it stands off the part.
    private func filletHandle(at point: Point3?, on body: BodySummary, value: Double) -> DragHandleGeometry? {
        guard let bounds = evaluatedBounds[body.head] else { return nil }
        let centre = SIMD3<Float>(Float(bounds.min.x + bounds.max.x) / 2, Float(bounds.min.y + bounds.max.y) / 2,
                                  Float(bounds.min.z + bounds.max.z) / 2)
        guard let point else {
            // On the body's own vertex nearest its bounding box's top corner
            // (U12) -- after a turn the corner itself is off in space.
            var corner = f(bounds.max)
            if let range = bodyRanges.first(where: { $0.nodeID == body.head }), let edges {
                let target = corner
                var best = Float.infinity
                for polyline in edges.polylines where range.edges.contains(polyline.edgeIndex) && polyline.pointCount > 0 {
                    for i in [0, polyline.pointCount - 1] {
                        let p = SIMD3<Float>(polyline.points[i * 3], polyline.points[i * 3 + 1], polyline.points[i * 3 + 2])
                        let d = simd_distance(p, target)
                        if d < best { best = d; corner = p }
                    }
                }
            }
            let out = corner - centre
            return DragHandleGeometry(kind: .filletRadius, anchor: corner,
                                      axis: simd_length(out) > 1e-6 ? simd_normalize(out) : SIMD3<Float>(0, 0, 1),
                                      symmetric: false, outline: [], value: value, minimum: Self.minExtrudeDistance)
        }
        let p = f(point)
        var tangent = SIMD3<Float>(0, 0, 0)
        var outline: [SIMD3<Float>] = []
        if let range = bodyRanges.first(where: { $0.nodeID == body.head }), let edges {
            var best = Float.infinity
            for polyline in edges.polylines where range.edges.contains(polyline.edgeIndex) && polyline.pointCount >= 2 {
                let pts = (0..<polyline.pointCount).map {
                    SIMD3<Float>(polyline.points[$0 * 3], polyline.points[$0 * 3 + 1], polyline.points[$0 * 3 + 2])
                }
                for i in 0..<(pts.count - 1) {
                    let a = pts[i], b = pts[i + 1], ab = b - a
                    let len2 = simd_length_squared(ab)
                    guard len2 > 1e-12 else { continue }
                    let t = min(max(simd_dot(p - a, ab) / len2, 0), 1)
                    let dist = simd_distance(p, a + ab * t)
                    if dist < best { best = dist; tangent = simd_normalize(ab); outline = pts }
                }
            }
        }
        var out = p - centre
        out -= tangent * simd_dot(out, tangent)
        if simd_length(out) < 1e-6 { out = SIMD3<Float>(0, 0, 1) }
        return DragHandleGeometry(kind: .filletRadius, anchor: p, axis: simd_normalize(out), symmetric: false,
                                  outline: outline, value: value, minimum: Self.minExtrudeDistance)
    }

    /// The fillet/chamfer this session would apply to `input` at `value`, on
    /// the selected edges (or every edge), or nil with nothing to apply it to.
    func filletOperation(on input: NodeID, value: Double) -> CadKernel.Operation? {
        let junction: JunctionRef
        switch edgeSelectionMode {
        case .all:
            junction = .selection(node: input, filter: .all)
        case .tapToSelect:
            let points = pickedEdgePoints
            guard !points.isEmpty else { return nil }
            junction = .selection(node: input, filter: points.count == 1
                ? .nearPoint(points[0], tolerance: 1.0) : .nearPoints(points))
        }
        switch filletChamferKind {
        case .fillet: return .fillet(junction: junction, radius: value)
        case .chamfer: return .chamfer(junction: junction, distance: value, angle: nil)
        }
    }

    /// The input the session's step builds on (the body as it was before it).
    private var filletSessionInput: NodeID? {
        filletSessionNode.flatMap { doc.nodes[$0] }.flatMap { FeatureTimeline.primaryInput(of: $0.operation) }
    }

    /// A radius drag (from the snapshot): the session's step re-made at
    /// `value`, or -- with no Fillet tool open -- the History step's radius.
    func applyFilletHandle(_ value: Double) {
        if activeTool == .fillet {
            filletChamferValue = value
            if let node = filletSessionNode, doc.nodes[node] != nil, let input = filletSessionInput,
               let operation = filletOperation(on: input, value: value) {
                doc.replaceOperation(of: node, with: operation)
            } else if let body = filletTarget, let operation = filletOperation(on: body.head, value: value) {
                filletSessionNode = doc.appendStep(operation)
            }
            return
        }
        guard let id = editingStepID else { return }
        switch doc.nodes[id]?.operation {
        case .fillet(let junction, _)?: doc.replaceOperation(of: id, with: .fillet(junction: junction, radius: value))
        case .chamfer(let junction, _, let angle)?:
            doc.replaceOperation(of: id, with: .chamfer(junction: junction, distance: value, angle: angle))
        default: break
        }
    }

    /// The Fillet tool's edges changed with a step already made: it now
    /// rounds the new set (one undo step). Picking another body ends the
    /// session -- a fillet is one step on one body.
    func refreshFilletSession() {
        guard activeTool == .fillet, let node = filletSessionNode else { return }
        guard doc.nodes[node] != nil, let input = filletSessionInput,
              doc.body(containing: node)?.base == filletTarget?.base else {
            filletSessionNode = nil
            return
        }
        guard let operation = filletOperation(on: input, value: filletSessionValue ?? filletChamferValue),
              operation != doc.nodes[node]?.operation else { return }
        doc.replaceOperation(of: node, with: operation)
        reevaluate()
    }
}

extension EdgeFilter {
    /// The first point a point-based filter remembers an edge by.
    var firstPoint: Point3? {
        switch self {
        case .nearPoint(let p, _): return p
        case .nearPoints(let points): return points.first
        case .tangentChainFrom(let seed): return seed
        case .all, .convex, .concave, .parallelTo: return nil
        }
    }
}
