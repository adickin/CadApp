import Foundation
public enum EvaluationError: Error, CustomStringConvertible, Sendable {
    case missingNode(NodeID)
    case missingDatum(DatumID)
    case missingSketch(SketchID)
    case notYetImplemented(String)
    case cycleDetected(NodeID)
    /// Wraps a real kernel-side failure (e.g. `KernelError` from an OCCT
    /// call) -- distinct from `.notYetImplemented` so an actual "radius too
    /// large" diagnostic doesn't get relabeled as a missing feature.
    case kernelFailure(String)

    public var description: String {
        switch self {
        case .missingNode(let id):
            return "document has no node with id \(id.uuid.uuidString)"
        case .missingDatum(let id):
            return "document has no datum with id \(id.uuid.uuidString)"
        case .missingSketch(let id):
            return "document has no sketch with id \(id.uuid.uuidString)"
        case .notYetImplemented(let what):
            return "\(what) isn't implemented yet"
        case .cycleDetected(let id):
            return "cycle detected while evaluating node \(id.uuid.uuidString)"
        case .kernelFailure(let message):
            return message
        }
    }
}

/// Per-node evaluation outcome, keyed by `NodeID` -- not just the roots --
/// so later phases' renderer/failure-UX work has per-node state to draw on,
/// and one node's failure doesn't block evaluating the rest of the document.
public struct EvaluationResult: Sendable {
    public var shapes: [NodeID: Result<Shape, EvaluationError>]

    /// Non-fatal warnings, distinct from `shapes`' hard success/failure --
    /// cad-app-design.md SS8.1/8.2: a boolean that only succeeded after
    /// loosening its fuzzy tolerance, or a shape whose tolerance crossed
    /// `Evaluator.toleranceWarningThreshold`, isn't a failure, but is worth
    /// surfacing.
    public var diagnostics: [NodeID: String] = [:]

    public func shape(for id: NodeID) -> Shape? {
        if case .success(let shape) = shapes[id] {
            return shape
        }
        return nil
    }
}

/// Translates a `Document` into evaluated geometry (cad-app-design.md SS2,
/// SS4.6). An actor rather than Phase 1's stateless `enum`: evaluation runs
/// off the main thread by construction, and the per-node shape cache is
/// actor-isolated state.
///
/// Memoization (SS4.6: "a node re-evaluates iff its own params or any
/// ancestor's output changed"): each node's content hash folds its own
/// operation with the *hashes* of every node it depends on -- a Merkle-style
/// chain. A leaf's parameter change changes its own hash, which changes
/// every descendant's hash transitively, so the dirty subtree re-evaluates
/// without a separate marking pass, while unrelated siblings keep their
/// cached `Shape`.
public actor Evaluator {
    /// cad-app-design.md SS8.2: warn (and opportunistically ShapeFix_Shape,
    /// see `evaluateUncached`) once a shape's max tolerance crosses this --
    /// comfortably above OCCT's own typical default (~1e-3mm to 1e-7mm
    /// depending on operation) so this only fires on genuine inflation, not
    /// routine boolean/fillet tolerance.
    public static let toleranceWarningThreshold: Double = 0.01 // mm

    private var cache: [NodeID: (contentHash: Int, shape: Shape)] = [:]

    public init() {}

    public func evaluate(_ document: Document) -> EvaluationResult {
        var contentHashes: [NodeID: Int] = [:]
        var shapes: [NodeID: Result<Shape, EvaluationError>] = [:]
        var diagnostics: [NodeID: String] = [:]
        var inProgress: Set<NodeID> = []
        var hashing: Set<NodeID> = []
        var solvedSketches: [SketchID: SolvedSketch?] = [:]

        /// What an extrude's or revolve's face is made of -- the one region's
        /// loop, or the one text block (HANDOFF 6.2.9). Hashing the whole
        /// sketch instead meant any edit to a reopened sketch rebuilt every
        /// solid made from it: "The quick brown fox", 87 ms a keystroke, for
        /// the text alone, and every other region's solid on top.
        func profileSignature(of operation: Operation, sketch: Sketch, id: SketchID) -> Int? {
            let region: SketchRegionRef?
            switch operation {
            case .extrude(_, let r, _, _), .revolve(_, let r, _, _): region = r
            default: return nil
            }
            if solvedSketches[id] == nil { solvedSketches[id] = .some(try? SketchSolver.solve(sketch)) }
            guard let solved = solvedSketches[id] ?? nil else { return nil }
            var hasher = Hasher()
            hasher.combine(sketch.plane)
            if let textID = region?.text {
                guard let text = sketch.texts[textID] else { return nil }
                hasher.combine(text.string)
                hasher.combine(text.fontName)
                hasher.combine(text.height)
                hasher.combine(TextOutline.frame(for: text, in: sketch, solved: solved))
            } else {
                if let region {
                    guard let (outer, holes) = try? SketchProfileBuilder.buildProfileWithHoles(sketch: sketch, solved: solved, region: region)
                    else { return nil }
                    hasher.combine(outer)
                    hasher.combine(holes) // a hole drawn in it changes it
                } else {
                    guard let profile = try? SketchProfileBuilder.buildProfile(sketch: sketch, solved: solved) else { return nil }
                    hasher.combine(profile)
                }
            }
            return hasher.finalize()
        }

        func hash(of id: NodeID) throws -> Int {
            if let cached = contentHashes[id] { return cached }
            guard let node = document.node(id) else { throw EvaluationError.missingNode(id) }
            // A step that (through a picked face or edge) depends on itself is
            // an error on that step, not endless recursion: a Mirror about its
            // own body's face made exactly that, and overflowed the stack --
            // on every evaluation, so on every reopen too.
            guard hashing.insert(id).inserted else { throw EvaluationError.cycleDetected(id) }
            defer { hashing.remove(id) }
            var hasher = Hasher()
            hasher.combine(node.operation)
            hasher.combine(node.isSuppressed)
            // `Document.dependencies`, not `node.operation.referencedNodeIDs`
            // -- a sketch seated on another body's face depends on that body
            // without naming it in its own operation (ROADMAP.md Phase 6b),
            // and hashing only the operation's own references would serve a
            // stale cached extrude after the base body was resized.
            if let sketchID = node.operation.referencedSketchID, let sketch = document.sketches[sketchID] {
                if let profile = profileSignature(of: node.operation, sketch: sketch, id: sketchID) {
                    hasher.combine(profile)
                } else {
                    hasher.combine(sketch) // nothing narrower to go on: all of it
                }
            }
            for dependency in document.dependencies(of: node) {
                hasher.combine(try hash(of: dependency))
            }
            let result = hasher.finalize()
            contentHashes[id] = result
            return result
        }

        func evaluateNode(_ id: NodeID) -> Result<Shape, EvaluationError> {
            if let existing = shapes[id] { return existing }

            guard inProgress.insert(id).inserted else {
                let result: Result<Shape, EvaluationError> = .failure(.cycleDetected(id))
                shapes[id] = result
                return result
            }
            defer { inProgress.remove(id) }

            let result = evaluateUncached(id)
            shapes[id] = result
            if case .success(let shape) = result, let contentHash = try? hash(of: id) {
                cache[id] = (contentHash, shape)
            }
            return result
        }

        func evaluateUncached(_ id: NodeID) -> Result<Shape, EvaluationError> {
            guard let node = document.node(id) else { return .failure(.missingNode(id)) }

            if let contentHash = try? hash(of: id), let cached = cache[id], cached.contentHash == contentHash {
                // The steps under a cached one are in the result too (cache
                // hits as well, so no geometry is rebuilt): a sketch on the
                // cylinder under a join reopens on the cylinder's face, and
                // a cached join used to leave the cylinder out (Adam: "I
                // finish the sketch, go into the Outliner and try to reopen
                // it -- I can't").
                for dependency in document.dependencies(of: node) {
                    _ = evaluateNode(dependency)
                }
                return .success(cached.shape)
            }

            do {
                var (shape, diagnostic) = try evaluateOperation(node.operation, document: document, resolve: evaluateNode)

                // SS8.2: tolerance-inflation tracking + opportunistic fix,
                // for the operations that actually combine/modify geometry
                // (a fresh box/cylinder/sketch profile has nothing to have
                // inflated). A fix failure is silently ignored -- keep the
                // original shape rather than turn a soft warning into a hard
                // failure.
                if node.operation.canInflateTolerance {
                    let tolerance = shape.maxTolerance
                    if tolerance > Evaluator.toleranceWarningThreshold {
                        let toleranceNote = "tolerance grew to \(tolerance)mm on this feature"
                        diagnostic = [diagnostic, toleranceNote].compactMap { $0 }.joined(separator: " -- ")
                        if let fixedShape = try? shape.fixed() {
                            shape = fixedShape
                        }
                    }
                }

                if let diagnostic {
                    diagnostics[id] = diagnostic
                }
                return .success(shape)
            } catch let error as EvaluationError {
                return .failure(error)
            } catch {
                return .failure(.kernelFailure("\(error)"))
            }
        }

        for root in document.roots {
            _ = evaluateNode(root)
        }

        return EvaluationResult(shapes: shapes, diagnostics: diagnostics)
    }

    /// Convenience for evaluating a single node outside the full-document
    /// pass (e.g. tests) -- not memoized across calls.
    public func evaluate(_ document: Document, node: NodeID) throws -> Shape {
        let result = evaluate(withRoots: [node], in: document)
        switch result.shapes[node] {
        case .success(let shape): return shape
        case .failure(let error): throw error
        case nil: throw EvaluationError.missingNode(node)
        }
    }

    private func evaluate(withRoots roots: [NodeID], in document: Document) -> EvaluationResult {
        var scoped = document
        scoped.roots = roots
        return evaluate(scoped)
    }
}

/// How far below `datum`'s plane (against its normal) `body` reaches, plus
/// a millimetre so a through cut leaves no skin at the far side.
func throughDepth(of body: Shape, below datum: Datum) throws -> Double {
    let (lo, hi) = try body.boundingBox()
    let n = datum.normal
    var deepest = 0.0
    for x in [lo.x, hi.x] { for y in [lo.y, hi.y] { for z in [lo.z, hi.z] {
        let d = Vector3(x: datum.origin.x - x, y: datum.origin.y - y, z: datum.origin.z - z).dot(n)
        deepest = max(deepest, d)
    } } }
    return max(deepest, 0) + 1
}

/// Translates one node's `Operation` given already-evaluated (or lazily
/// resolved, via `resolve`) upstream shapes. `resolve` returns a `Result`
/// (not throwing) so a failed dependency surfaces as a normal
/// `EvaluationError` rather than an uncaught throw from inside a closure.
/// The returned `diagnostic` is a non-fatal warning (cad-app-design.md
/// SS8.1) distinct from throwing -- currently only `.boolean` can produce
/// one (a fuzzy retry that needed to loosen tolerance to succeed).
private func evaluateOperation(
    _ operation: Operation,
    document: Document,
    resolve: (NodeID) -> Result<Shape, EvaluationError>
) throws -> (shape: Shape, diagnostic: String?) {
    func shape(for id: NodeID) throws -> Shape {
        switch resolve(id) {
        case .success(let shape): return shape
        case .failure(let error): throw error
        }
    }

    switch operation {
    case .box(let origin, let size, let datumID):
        guard let datum = document.datums[datumID] else { throw EvaluationError.missingDatum(datumID) }
        let local = try Shape.makeBox(dx: size.x, dy: size.y, dz: size.z)
        return (try local.transformed(by: .placement(origin: origin, datum: datum)), nil)

    case .cylinder(let base, let axis, let radius, let height):
        return (try Shape.cylinder(base: base, axis: axis, radius: radius, height: height), nil)

    case .extrude(let sketchID, let region, let distance, let direction):
        guard let stored = document.sketches[sketchID] else { throw EvaluationError.missingSketch(sketchID) }
        // ROADMAP.md Phase U12: projected geometry as its body is now.
        let sketch = SketchProjection.refreshed(stored, datums: document.datums, shapeFor: shape(for:))
        let datum = try SketchPlaneResolver.datum(
            for: sketch.plane, datums: document.datums, shapeForNode: shape(for:))
        var face = try profileFace(sketch: sketch, region: region)

        // Extrude direction is local +Z (the sketch plane's own normal
        // before datum placement) -- placement happens afterward via
        // k_transform_shape, same as box/cylinder, so it stays consistent
        // under any datum's rotation.
        let extrudeVector: Vector3
        switch direction {
        case .positive:
            extrudeVector = Vector3(x: 0, y: 0, z: distance)
        case .negative:
            extrudeVector = Vector3(x: 0, y: 0, z: -distance)
        case .symmetric:
            // Centers the extrusion on the sketch plane: shift the face
            // back by half the distance first, then extrude the full
            // distance forward.
            face = try face.transformed(by: Matrix4(m: [
                1, 0, 0, 0,
                0, 1, 0, 0,
                0, 0, 1, -distance / 2,
                0, 0, 0, 1,
            ]))
            extrudeVector = Vector3(x: 0, y: 0, z: distance)
        case .through:
            var depth = distance
            if case .face(let ref) = sketch.plane, let body = try? shape(for: ref.node) {
                depth = try throughDepth(of: body, below: datum)
            }
            extrudeVector = Vector3(x: 0, y: 0, z: -depth)
        }

        let extruded = try face.extruded(by: extrudeVector)
        return (try extruded.transformed(by: .placement(datum: datum)), nil)

    case .revolve(let sketchID, let region, let axis, let angle):
        guard let stored = document.sketches[sketchID] else { throw EvaluationError.missingSketch(sketchID) }
        // ROADMAP.md Phase U12: projected geometry as its body is now.
        let sketch = SketchProjection.refreshed(stored, datums: document.datums, shapeFor: shape(for:))
        let datum = try SketchPlaneResolver.datum(
            for: sketch.plane, datums: document.datums, shapeForNode: shape(for:))
        let face = try profileFace(sketch: sketch, region: region)

        // Unlike extrude, the revolve axis isn't expressible purely in the
        // sketch's own local frame (AxisRef.explicit gives a 3D world-space
        // point+direction) -- place the face onto its datum *first*, then
        // revolve about the world-space axis directly; no further
        // transform is needed afterward.
        let worldFace = try face.transformed(by: .placement(datum: datum))
        let (axisOrigin, axisDirection) = try resolveAxis(axis, document: document)
        return (try worldFace.revolved(axisOrigin: axisOrigin, axisDirection: axisDirection, angleDegrees: angle), nil)

    case .boolean(let op, let target, let tool):
        let targetShape = try shape(for: target)
        let toolShape = try shape(for: tool)
        let (resultShape, _, fuzzyValueUsed) = try Shape.boolean(op, target: targetShape, tool: toolShape)
        // SS8.1: "warn the user if a coarse value was needed" -- 0 is the
        // first, normal-tolerance rung of the ladder, so only note it when a
        // coarser one was actually required to succeed.
        let diagnostic = fuzzyValueUsed > 0
            ? "boolean succeeded only after loosening tolerance to \(fuzzyValueUsed)mm"
            : nil
        return (resultShape, diagnostic)

    case .fillet(let junction, let radius):
        let (baseShape, edgeIndices) = try JunctionResolver.resolve(junction, shapeFor: shape(for:))
        return (try baseShape.filleted(edges: edgeIndices, radius: radius),
                try strayEdgeDiagnostic(junction, shapeFor: shape(for:)))

    case .chamfer(let junction, let distance, let angle):
        let (baseShape, edgeIndices) = try JunctionResolver.resolve(junction, shapeFor: shape(for:))
        return (try baseShape.chamfered(edges: edgeIndices, distance: distance, angle: angle),
                try strayEdgeDiagnostic(junction, shapeFor: shape(for:)))

    case .transform(let node, let matrix):
        let inputShape = try shape(for: node)
        return (try inputShape.transformed(by: matrix), nil)

    case .pushPull(let node, let point, let normal, let distance):
        let base = try shape(for: node)
        guard abs(distance) > 1e-9 else { return (base, nil) }
        let plane = try base.planarFace(nearestTo: point, facing: normal)
        // The face swept along its own outward normal: outward it's added,
        // inward (a negative distance sweeps into the material) it's cut away.
        let n = plane.normal
        let prism = try base.extractFace(at: plane.faceIndex)
            .extruded(by: Vector3(x: n.x * distance, y: n.y * distance, z: n.z * distance))
        let (result, _, fuzzy) = try Shape.boolean(distance > 0 ? .union : .subtract, target: base, tool: prism)
        let diagnostic = fuzzy > 0 ? "push/pull succeeded only after loosening tolerance to \(fuzzy)mm" : nil
        return (result, diagnostic)

    case .mirror(let node, var origin, var normal, let keepOriginal, let reference):
        let base = try shape(for: node)
        if let reference {
            (origin, normal) = try GeometryResolver.plane(of: reference, datums: document.datums, shapeFor: shape(for:))
        }
        let reflected = try base.transformed(by: .mirror(origin: origin, normal: normal))
        guard keepOriginal else { return (reflected, nil) }
        let (joined, _, fuzzy) = try Shape.boolean(.union, target: base, tool: reflected)
        return (joined, fuzzy > 0 ? "mirror joined only after loosening tolerance to \(fuzzy)mm" : nil)

    case .pattern(let node, var spec):
        let base = try shape(for: node)
        if case .circular(_, _, let n, let angle, let reference?) = spec {
            let (origin, axis) = try GeometryResolver.axis(of: reference, datums: document.datums, shapeFor: shape(for:))
            spec = .circular(origin: origin, axis: axis, count: n, angle: angle, reference: reference)
        }
        guard spec.count >= 2 else { return (base, nil) }
        // Every copy in one boolean (HANDOFF 6.4.2): N-1 of them, each with
        // its own unify and check, made a pattern's cost grow with the sum of
        // ever-larger results.
        let copies = try (1..<spec.count).map { try base.transformed(by: spec.placement($0)) }
        let (result, loosened) = try Shape.boolean(.union, target: base, tools: copies)
        return (result, loosened > 0 ? "pattern joined only after loosening tolerance to \(loosened)mm" : nil)

    case .shell(let node, let openFaces, let thickness):
        let base = try shape(for: node)
        let indices = try openFaces.map { try base.faceIndex(nearestTo: $0.point, normal: $0.normal) }
        return (try base.shelled(openFaces: indices, thickness: thickness), nil)

    case .offsetFace(let node, let point, let normal, let distance):
        let base = try shape(for: node)
        guard abs(distance) > 1e-9 else { return (base, nil) }
        let index = try base.faceIndex(nearestTo: point, normal: normal)
        let slab = try base.thickenedFace(at: index, distance: distance)
        let (result, _, fuzzy) = try Shape.boolean(distance > 0 ? .union : .subtract, target: base, tool: slab)
        return (result, fuzzy > 0 ? "offset succeeded only after loosening tolerance to \(fuzzy)mm" : nil)

    case .hole(let node, let point, let normal, let spec):
        let base = try shape(for: node)
        return (try drilled(base, at: point, normal: normal, spec: spec), nil)

    case .split(let node, let origin, let normal):
        let base = try shape(for: node)
        // A box on the kept side, well past the body, intersected with it.
        let bounds = try base.boundingBox()
        let size = max(bounds.max.x - bounds.min.x, bounds.max.y - bounds.min.y, bounds.max.z - bounds.min.z)
        let reach = 4 * size + 10
        let datum = Datum(origin: origin, normal: normal)
        let corner = Point3(x: origin.x - (datum.xAxis.x + datum.yAxis.x) * reach,
                            y: origin.y - (datum.xAxis.y + datum.yAxis.y) * reach,
                            z: origin.z - (datum.xAxis.z + datum.yAxis.z) * reach)
        let side = try Shape.makeBox(dx: 2 * reach, dy: 2 * reach, dz: reach)
            .transformed(by: .placement(origin: corner, datum: datum))
        let (kept, _, fuzzy) = try Shape.boolean(.intersect, target: base, tool: side)
        guard kept.volume > 1e-9 else {
            throw KernelError(message: "nothing of the body is on this side of the plane")
        }
        return (kept, fuzzy > 0 ? "split only after loosening tolerance to \(fuzzy)mm" : nil)

    case .replaceFace(let node, let point, let normal, let target):
        let base = try shape(for: node)
        let index = try base.planarFace(nearestTo: point, facing: normal).faceIndex
        let onto: Shape.ReplaceTarget
        switch target {
        case .face(let targetNode, let targetPoint, let targetNormal):
            let targetShape = try shape(for: targetNode)
            onto = .face(targetShape, index: try targetShape.faceIndex(nearestTo: targetPoint, normal: targetNormal))
        case .datum, .edge:
            let plane = try GeometryResolver.plane(of: target, datums: document.datums, shapeFor: shape(for:))
            onto = .plane(origin: plane.origin, normal: plane.normal)
        }
        let tools = try base.replaceFaceTools(at: index, onto: onto)
        var result = base
        var loosened = 0.0
        if let add = tools.add {
            let (joined, _, fuzzy) = try Shape.boolean(.union, target: result, tool: add)
            result = joined
            loosened = max(loosened, fuzzy)
        }
        if let remove = tools.remove {
            let (cut, _, fuzzy) = try Shape.boolean(.subtract, target: result, tool: remove)
            result = cut
            loosened = max(loosened, fuzzy)
        }
        return (result, loosened > 0 ? "replace face succeeded only after loosening tolerance to \(loosened)mm" : nil)
    }
}

/// A fillet or chamfer whose remembered edge has gone says so (HANDOFF
/// 6.1.6): it still rounds the nearest edge, which is right when an edit only
/// moved it, but it isn't silent about it.
private func strayEdgeDiagnostic(_ junction: JunctionRef, shapeFor: (NodeID) throws -> Shape) throws -> String? {
    let strays = try JunctionResolver.strays(of: junction, shapeFor: shapeFor)
    guard let farthest = strays.map(\.distance).max() else { return nil }
    // Worded for both causes: an edit that moved the edge (a taller box) --
    // the nearest is then the right one -- and one that removed it.
    let which = strays.count == 1 ? "an edge it was given isn't where it was" : "\(strays.count) edges it was given aren't where they were"
    return "\(which) -- it rounds the nearest one now, \(String(format: "%.1f", farthest)) mm away; check it's the edge you meant"
}

/// The profile loop an extrude/revolve should build its face from: the
/// region its `SketchRegionRef` resolves to against the *current* solved
/// geometry, or -- for an operation carrying no reference, i.e. one authored
/// before multi-region sketches or decoded from an older document -- the
/// sketch's single region (ROADMAP.md Phase 6a).
/// The face an extrude or revolve builds from: one region's loop, or (U13)
/// every letter of a text block, holes and all.
/// `base` with a hole cut in at `point`, against `normal` (HANDOFF 6.6.7).
/// The cutter starts a little above the face, so no face of it lies exactly
/// on the body's.
func drilled(_ base: Shape, at point: Point3, normal: Vector3, spec: HoleSpec) throws -> Shape {
    let length = (normal.x * normal.x + normal.y * normal.y + normal.z * normal.z).squareRoot()
    guard length > 1e-12, spec.diameter > 0 else { throw KernelError(message: "the hole has no size") }
    let n = Vector3(x: normal.x / length, y: normal.y / length, z: normal.z / length)
    let down = Vector3(x: -n.x, y: -n.y, z: -n.z)
    func along(_ d: Double) -> Point3 { Point3(x: point.x + down.x * d, y: point.y + down.y * d, z: point.z + down.z * d) }
    let lift = 0.05
    let box = try base.boundingBox()
    let through = (box.max.x - box.min.x) + (box.max.y - box.min.y) + (box.max.z - box.min.z) + 1
    let depth = spec.depth > 0 ? spec.depth : through
    var cutters = [try Shape.cylinder(base: along(-lift), axis: down, radius: spec.diameter / 2, height: depth + lift)]
    switch spec.head {
    case .plain:
        break
    case .counterbore where spec.headDiameter > spec.diameter && spec.headDepth > 0:
        cutters.append(try Shape.cylinder(base: along(-lift), axis: down, radius: spec.headDiameter / 2, height: spec.headDepth + lift))
    case .countersink where spec.headDiameter > spec.diameter && spec.sinkAngle > 0 && spec.sinkAngle < 180:
        // From the head's diameter at the face to the hole's, at the angle.
        let half = spec.sinkAngle / 2 * .pi / 180
        let sinkDepth = (spec.headDiameter - spec.diameter) / 2 / tan(half)
        let top = spec.headDiameter / 2 + lift * tan(half)
        cutters.append(try Shape.cone(base: along(-lift), axis: down, baseRadius: top, topRadius: spec.diameter / 2,
                                      height: sinkDepth + lift))
    default:
        throw KernelError(message: "the hole's head must be wider than the hole")
    }
    return try Shape.boolean(.subtract, target: base, tools: cutters).shape
}

private func profileFace(sketch: Sketch, region: SketchRegionRef?) throws -> Shape {
    if let id = region?.text {
        guard let text = sketch.texts[id] else {
            throw KernelError(message: "the text this was made from is gone from its sketch")
        }
        let solved = try SketchSolver.solve(sketch)
        let frame = TextOutline.frame(for: text, in: sketch, solved: solved)
        let key = TextFaceCache.Key(string: text.string, fontName: text.fontName, height: text.height, frame: frame)
        if let cached = TextFaceCache.shared.shape(for: key) { return cached }
        let shape = try Shape.faces(from: TextOutline.faces(of: text, frame: frame))
        TextFaceCache.shared.store(shape, for: key)
        return shape
    }

    guard let region else {
        return try Shape.face(fromProfile: profileSegments(sketch: sketch, region: nil))
    }
    // Loops inside it are holes (HANDOFF 6.6.1).
    let solved = try SketchSolver.solve(sketch)
    let (outer, holes) = try SketchProfileBuilder.buildProfileWithHoles(sketch: sketch, solved: solved, region: region)
    return try Shape.face(fromProfile: outer, holes: holes)
}

/// Text faces by what they're made from (HANDOFF 6.2.9: ~10 ms for "The quick
/// brown fox"): a text re-evaluated because something under it changed -- its
/// body, a dependency -- doesn't re-outline its letters. Small; it's emptied
/// when full.
final class TextFaceCache: @unchecked Sendable {
    static let shared = TextFaceCache()
    struct Key: Hashable {
        let string: String
        let fontName: String
        let height: Double
        let frame: TextOutline.Frame?
    }
    private var shapes: [Key: Shape] = [:]
    private let lock = NSLock()
    private static let capacity = 32

    func shape(for key: Key) -> Shape? {
        lock.lock(); defer { lock.unlock() }
        return shapes[key]
    }

    func store(_ shape: Shape, for key: Key) {
        lock.lock(); defer { lock.unlock() }
        if shapes.count >= Self.capacity { shapes.removeAll() }
        shapes[key] = shape
    }
}

private func profileSegments(sketch: Sketch, region: SketchRegionRef?) throws -> [ProfileSegment] {
    let solved = try SketchSolver.solve(sketch)
    guard let region else {
        return try SketchProfileBuilder.buildProfile(sketch: sketch, solved: solved)
    }
    return try SketchProfileBuilder.buildProfile(sketch: sketch, solved: solved, region: region)
}

/// Resolves an `AxisRef` to a world-space origin/direction pair for
/// `.revolve`. `.datum` has no single privileged "axis" in `Datum`'s own
/// origin+xAxis+yAxis frame -- this uses the datum's origin and xAxis as a
/// documented v1 default (a sketch datum's local X axis), since v1 has no
/// construction-line UX to pick a different one from.
private func resolveAxis(_ axis: AxisRef, document: Document) throws -> (origin: Point3, direction: Vector3) {
    switch axis {
    case .explicit(let origin, let direction):
        return (origin, direction)
    case .datum(let datumID):
        guard let datum = document.datums[datumID] else { throw EvaluationError.missingDatum(datumID) }
        return (datum.origin, datum.xAxis)
    }
}
