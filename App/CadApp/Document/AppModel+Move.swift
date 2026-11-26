import Foundation
import simd
import CadKernel

/// A Move arrow or rotation-ring drag in flight (ROADMAP.md Phase U8): the
/// body's Move and pivot when it started -- every update re-derives from
/// these, so a drag never accumulates rounding -- and what it may snap to.
struct MoveDragState {
    let startMatrix: Matrix4
    let pivot: Point3
    let startOffset: Vector3
    let startBounds: SceneBounds?
    /// Other bodies' vertices and edge midpoints, and the origin.
    let targets: [Point3]
}

/// ROADMAP.md Phase 6i's Move, widened by U8 (UI design doc SS7: "a
/// move/rotate manipulator with a movable center, an arrow for each axis, and
/// rotation rings"; "Copy mode"; "handles snap to vertices, edges, midpoints,
/// centers and grid steps. Dotted guide lines show what is being snapped to").
///
/// A body's Move is one rigid matrix (`Document.setMove`). The panel and the
/// gizmo describe it from the body's *pivot*: X/Y/Z is how far the pivot has
/// travelled, the angles are the turn about it. The pivot lives in the body's
/// own unmoved coordinates, so it travels with the body; changing it changes
/// how the same Move is described, never the Move itself.
extension AppModel {
    /// Arrow drags snap within this many screen points of a target...
    static let moveSnapPoints = 10.0
    /// ...unless the finger is moving slower than this (pt/s): dragging
    /// slowly holds snapping off, for placing something just short of a
    /// target (⚠ prototype).
    static let moveSnapHoldOffSpeed = 40.0
    // Arrow drags also snap the body's edge to the grid's step for the zoom
    // (`GlyphSnap.step`, U13) -- it was a fixed 10 mm, under a 20 mm grid.
    /// Ring drags turn in steps of this many degrees, unless held off.
    static let rotateSnapDegrees = 15.0

    /// One drag arrow per world axis (0 = X, 1 = Y, 2 = Z), at the body's
    /// bounding-box face along that axis.
    struct MoveHandleGeometry: Equatable, Identifiable {
        let axis: Int
        let anchor: SIMD3<Float>
        let direction: SIMD3<Float>
        var id: Int { axis }
    }

    /// A rotation ring about one world axis, through the pivot.
    struct RotateRingGeometry: Equatable, Identifiable {
        let axis: Int
        let centre: SIMD3<Float>
        let direction: SIMD3<Float>
        let radius: Float
        var id: Int { axis }
    }

    /// A tagged world-space polyline drawn over the model (ring colours, the
    /// pivot, dotted snap guides) -- `Renderer.update(gizmoLines:)`.
    struct GizmoLine: Equatable {
        let points: [SIMD3<Float>]
        /// 1/2/3 = X/Y/Z ring, 4 = snap guide, 5 = pivot.
        let tag: UInt32
    }

    // MARK: - The body and its Move

    /// The body the Move tool acts on: the one selected whole.
    var moveBody: BodySummary? {
        let chosen = selection.wholeBodies
        guard chosen.count == 1 else { return nil }
        return bodies.first { $0.base == chosen[0] }
    }

    var moveTargetDescription: String? { moveBody?.name }

    /// Whether the moved body is this Copy session's copy.
    var isMovingACopy: Bool {
        guard let session = moveCopySession, let body = moveBody else { return false }
        return body.base == session.copy
    }

    var moveCopySourceName: String? {
        moveCopySession.flatMap { s in bodies.first { $0.base == s.source }?.name }
    }

    /// The pivot in the body's own coordinates: chosen, or the middle of the
    /// body as it stands.
    func movePivot(of body: BodySummary) -> Point3 {
        if let p = movePivots[body.base] { return p }
        guard let b = evaluatedBounds[body.head] else { return .zero }
        let centre = Point3(x: (b.min.x + b.max.x) / 2, y: (b.min.y + b.max.y) / 2, z: (b.min.z + b.max.z) / 2)
        return doc.trailingMove(of: body.head).rigidInverse?.apply(centre) ?? centre
    }

    /// Fixes the default pivot before a Move changes the bounds it's taken from.
    private func pinPivot(of body: BodySummary) -> Point3 {
        let p = movePivot(of: body)
        movePivots[body.base] = p
        return p
    }

    /// Where the pivot is now, world space.
    var movePivotWorld: Point3? {
        moveBody.map { doc.trailingMove(of: $0.head).apply(movePivot(of: $0)) }
    }

    /// How far the selected body's pivot has been moved from where it was built.
    var moveOffset: Vector3 {
        guard let body = moveBody else { return .zero }
        return doc.trailingMove(of: body.head).offset(ofPivot: movePivot(of: body))
    }

    /// Its turn, as angles about X, then Y, then Z.
    var moveRotation: Vector3 {
        moveBody.map { doc.trailingMove(of: $0.head).eulerDegrees } ?? .zero
    }

    var moveHandleGeometries: [MoveHandleGeometry] {
        guard moveToolActive, !pickingMovePivot, let body = moveBody, let b = evaluatedBounds[body.head] else { return [] }
        let lo = f(b.min), hi = f(b.max)
        let centre = (lo + hi) / 2, half = (hi - lo) / 2
        return (0..<3).map { axis in
            var dir = SIMD3<Float>.zero
            dir[axis] = 1
            return MoveHandleGeometry(axis: axis, anchor: centre + dir * half[axis], direction: dir)
        }
    }

    var rotateRingGeometries: [RotateRingGeometry] {
        guard moveToolActive, !pickingMovePivot, let body = moveBody, let b = evaluatedBounds[body.head],
              let pivot = movePivotWorld else { return [] }
        let extent = simd_length(f(b.max) - f(b.min))
        let radius = max(extent * 0.62, 8)
        return (0..<3).map { axis in
            var dir = SIMD3<Float>.zero
            dir[axis] = 1
            return RotateRingGeometry(axis: axis, centre: f(pivot), direction: dir, radius: radius)
        }
    }

    /// The rings, the pivot marker and any snap guide, for the renderer.
    var gizmoLines: [GizmoLine] {
        var lines: [GizmoLine] = []
        for ring in rotateRingGeometries {
            let helper: SIMD3<Float> = abs(ring.direction.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
            let u = simd_normalize(simd_cross(ring.direction, helper)), v = simd_cross(ring.direction, u)
            let points = (0...64).map { i -> SIMD3<Float> in
                let t = Float(i) / 64 * 2 * .pi
                return ring.centre + (u * cos(t) + v * sin(t)) * ring.radius
            }
            lines.append(GizmoLine(points: points, tag: UInt32(ring.axis + 1)))
        }
        if moveToolActive, let pivot = movePivotWorld, moveBody != nil {
            let p = f(pivot), s: Float = 2
            for axis in 0..<3 {
                var d = SIMD3<Float>.zero
                d[axis] = s
                lines.append(GizmoLine(points: [p - d, p + d], tag: 5))
            }
        }
        lines += snapGuideLines.map { GizmoLine(points: $0, tag: 4) }
        if let outline = sectionOutline { lines.append(GizmoLine(points: outline, tag: 6)) }
        if let axis = patternAxisLine { lines += Self.dashed(from: axis[0], to: axis[1], dashes: 40).map { GizmoLine(points: $0, tag: 5) } }
        return lines
    }

    // MARK: - Typed values

    /// Sets the body's Move from the panel's description -- one undo step.
    private func setMove(offset: Vector3? = nil, rotation: Vector3? = nil) {
        guard let body = moveBody else { return }
        let pivot = pinPivot(of: body)
        let current = doc.trailingMove(of: body.head)
        let m = Matrix4.move(pivot: pivot, offset: offset ?? current.offset(ofPivot: pivot),
                             rotation: rotation.map { .rotation(eulerDegrees: $0) } ?? current)
        makeCopyIfNeeded()
        guard let target = moveBody, doc.setMove(m, onBody: target.head) != nil else { return }
        reevaluate()
    }

    func setMoveOffset(_ offset: Vector3) {
        guard offset.x.isFinite, offset.y.isFinite, offset.z.isFinite else { return }
        setMove(offset: offset)
    }

    func setMoveRotation(_ rotation: Vector3) {
        guard rotation.x.isFinite, rotation.y.isFinite, rotation.z.isFinite else { return }
        setMove(rotation: rotation)
    }

    /// Back to where it was built: no move, no turn.
    func resetMove() {
        guard let body = moveBody, doc.setMove(.identity, onBody: body.head) != nil else { return }
        reevaluate()
    }

    /// Puts the pivot at a world point (the Move stays; how it reads changes).
    func setMovePivot(world point: Point3) {
        guard let body = moveBody, let inverse = doc.trailingMove(of: body.head).rigidInverse else { return }
        movePivots[body.base] = inverse.apply(point)
        objectWillChange.send()
    }

    /// What a dragged pivot snaps to (U12): every vertex and edge middle
    /// drawn, the origin, and the body's own middle.
    var pivotSnapTargets: [SIMD3<Float>] {
        var targets = glyphSnapTargets().map { f($0) }
        if let body = moveBody, let b = evaluatedBounds[body.head] { targets.append((f(b.min) + f(b.max)) / 2) }
        return targets
    }

    func resetMovePivot() {
        guard let body = moveBody else { return }
        movePivots[body.base] = nil
        objectWillChange.send()
    }

    /// A tap while picking the pivot: the face's or edge's point becomes it.
    func pickMovePivot(_ item: SelectionItem) {
        pickingMovePivot = false
        switch item {
        case .face(_, let p, _), .edge(_, let p): setMovePivot(world: p)
        default: break
        }
    }

    // MARK: - Copy mode

    /// In Copy mode the first move of a session copies the body and moves the
    /// copy instead (it becomes the selection, so the panel and gizmo follow it).
    private func makeCopyIfNeeded() {
        guard moveCopyMode, moveCopySession == nil, let body = moveBody,
              let copy = doc.duplicateBody(head: body.head) else { return }
        let copyBase = doc.chain(endingAt: copy).first ?? copy
        movePivots[copyBase] = movePivots[body.base]
        moveCopySession = (source: body.base, copy: copyBase)
        selection.set([.body(copyBase)])
    }

    /// The session's copy is done once something else is selected.
    func endMoveCopySessionIfNeeded() {
        guard let session = moveCopySession, selection.wholeBodies != [session.copy] else { return }
        moveCopySession = nil
    }

    /// "New copy": the next move copies the selected body again.
    func startNewCopy() {
        guard let session = moveCopySession,
              let source = bodies.first(where: { $0.base == session.source }) else { return }
        moveCopySession = nil
        selection.set([.body(source.base)])
    }

    // MARK: - Arrow drags (with snapping)

    func beginMoveDrag() {
        history.beginCoalescing()
        makeCopyIfNeeded()
        startMoveDragState()
    }

    private func startMoveDragState() {
        guard let body = moveBody else { return }
        if doc != history.current { history.update(doc); evaluateAndAutosave() }
        let pivot = pinPivot(of: body)
        let m = doc.trailingMove(of: body.head)
        moveDrag = MoveDragState(startMatrix: m, pivot: pivot, startOffset: m.offset(ofPivot: pivot),
                                 startBounds: evaluatedBounds[body.head], targets: snapTargets(excluding: body))
    }

    /// `value` is the arrow's offset along `axis` as the finger has it;
    /// `speed` (pt/s) and `pointsPerMM` decide whether and how far it snaps.
    func updateMoveDrag(axis: Int, value: Double, speed: Double = .infinity, pointsPerMM: Double = 2) {
        guard let body = moveBody, let drag = moveDrag else { return }
        let start = [drag.startOffset.x, drag.startOffset.y, drag.startOffset.z]
        let delta = snapped(delta: value - start[axis], axis: axis, drag: drag, speed: speed, pointsPerMM: pointsPerMM)
        var offset = start
        offset[axis] += delta
        let m = Matrix4.move(pivot: drag.pivot, offset: Vector3(x: offset[0], y: offset[1], z: offset[2]),
                             rotation: drag.startMatrix)
        guard doc.setMove(m, onBody: body.head) != nil else { return }
        history.update(doc)
        evaluateAndAutosave()
    }

    func endMoveDrag() {
        moveDrag = nil
        snapGuideLines = []
        history.endCoalescing()
        canUndo = history.canUndo
        canRedo = history.canRedo
    }

    /// Other visible bodies' vertices and edge midpoints (from the drawn edge
    /// polylines), and the world origin.
    private func snapTargets(excluding body: BodySummary) -> [Point3] {
        var points: [Point3] = [.zero]
        guard let edges else { return points }
        let excluded = bodyRanges.first { $0.nodeID == body.head }?.edges
        var seen: Set<[Int]> = []
        func add(_ polyline: EdgePolylines.Polyline, _ i: Int) {
            let p = Point3(x: Double(polyline.points[i * 3]), y: Double(polyline.points[i * 3 + 1]), z: Double(polyline.points[i * 3 + 2]))
            if seen.insert([Int((p.x * 1000).rounded()), Int((p.y * 1000).rounded()), Int((p.z * 1000).rounded())]).inserted {
                points.append(p)
            }
        }
        for polyline in edges.polylines where polyline.pointCount > 0 && !(excluded?.contains(polyline.edgeIndex) ?? false) {
            add(polyline, 0)
            add(polyline, polyline.pointCount - 1)
            add(polyline, polyline.pointCount / 2)
        }
        return points
    }

    /// The drag's travel along `axis`, pulled onto a target within
    /// `moveSnapPoints` on screen (`MoveSnap`), with a dotted guide to it.
    private func snapped(delta raw: Double, axis: Int, drag: MoveDragState, speed: Double, pointsPerMM: Double) -> Double {
        snapGuideLines = []
        guard speed >= Self.moveSnapHoldOffSpeed, let b = drag.startBounds else { return raw }
        let result = MoveSnap.snap(raw: raw, axis: axis, min: b.min, max: b.max, targets: drag.targets,
                                   threshold: Self.moveSnapPoints / max(pointsPerMM, 0.01), gridStep: GlyphSnap.step(pointsPerMM: pointsPerMM, unit: .current))
        if let target = result.target {
            // From the target to the moved body's middle, square to the axis.
            var q = [(b.min.x + b.max.x) / 2, (b.min.y + b.max.y) / 2, (b.min.z + b.max.z) / 2]
            q[axis] = [target.x, target.y, target.z][axis]
            snapGuideLines = Self.dashed(from: f(target), to: SIMD3<Float>(Float(q[0]), Float(q[1]), Float(q[2])))
        }
        return result.delta
    }

    /// A dotted line as short separate strokes.
    static func dashed(from a: SIMD3<Float>, to b: SIMD3<Float>, dashes: Int = 16) -> [[SIMD3<Float>]] {
        guard simd_distance(a, b) > 1e-4 else { return [] }
        return (0..<dashes).map { i in
            let t0 = Float(i) / Float(dashes), t1 = t0 + 0.5 / Float(dashes)
            return [a + (b - a) * t0, a + (b - a) * t1]
        }
    }

    // MARK: - Ring drags

    func beginRotateDrag() {
        history.beginCoalescing()
        makeCopyIfNeeded()
        startMoveDragState()
    }

    /// Turns the body `degrees` about `axis` through the pivot, from where it
    /// was when the drag began; snapped to 15 degree steps unless `holdOff`.
    /// Returns the angle applied, for the readout.
    @discardableResult
    func updateRotateDrag(axis: Int, degrees: Double, holdOff: Bool) -> Double {
        guard let body = moveBody, let drag = moveDrag else { return 0 }
        let angle = holdOff ? (degrees * 10).rounded() / 10
            : (degrees / Self.rotateSnapDegrees).rounded() * Self.rotateSnapDegrees
        var a = [0.0, 0.0, 0.0]
        a[axis] = 1
        let centre = drag.startMatrix.apply(drag.pivot)
        let m = Matrix4.rotation(axis: Vector3(x: a[0], y: a[1], z: a[2]), degrees: angle, about: centre) * drag.startMatrix
        guard doc.setMove(m, onBody: body.head) != nil else { return angle }
        history.update(doc)
        evaluateAndAutosave()
        return angle
    }

    func endRotateDrag() { endMoveDrag() }
}
