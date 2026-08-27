/// Turns a `SketchPlaneRef` into the concrete `Datum` a sketch's 2D points
/// are interpreted against (ROADMAP.md Phase 6b).
///
/// Deliberately shared rather than implemented twice: `Evaluator` needs it to
/// place an extrude's profile in world space, and the App layer needs it to
/// draw the sketch's grid/strokes and to un-project touches onto the plane.
/// Two implementations that disagreed by even a rotation of the in-plane axes
/// would mean the user drawing on one plane and the kernel extruding from
/// another -- the kind of divergence that shows up as "the solid came out
/// rotated" long after the code that caused it.
public enum SketchPlaneResolver {
    /// Resolves `plane` against the document's datums and, for a face-seated
    /// sketch, the *currently evaluated* shape of the body it sits on.
    ///
    /// `shapeForNode` is the caller's way in to evaluated geometry:
    /// `Evaluator` passes its own recursive node resolution (so the base body
    /// is evaluated on demand and cycle detection still applies), while the
    /// App layer passes a lookup into the last evaluation's shapes.
    ///
    /// The returned datum's origin is `FaceRef.point` *projected onto the
    /// resolved face's plane*, not the face's current centroid. That makes
    /// the origin a pure function of stored document data plus the plane
    /// itself: it moves when the face moves or tilts, and stays put when the
    /// face is merely resized around it. Anchoring to the live centroid
    /// instead would slide every sketch point sideways the moment the base
    /// body got wider, which is not what "I drew this here" means.
    public static func datum(
        for plane: SketchPlaneRef,
        datums: [DatumID: Datum],
        shapeForNode: (NodeID) throws -> Shape
    ) throws -> Datum {
        switch plane {
        case .datum(let id):
            guard let datum = datums[id] else { throw EvaluationError.missingDatum(id) }
            return datum
        case .face(let ref):
            let shape = try shapeForNode(ref.node)
            let face = try shape.planarFace(nearestTo: ref.point, facing: ref.normal)
            let frame = Datum(origin: face.origin, normal: face.normal)
            return Datum(origin: frame.projecting(ref.point), xAxis: frame.xAxis, yAxis: frame.yAxis)
        }
    }

    /// How far above a face a sketch seated on it is *drawn* -- see
    /// `Datum.offsetAlongNormal(by:)` for why this changes nothing about the
    /// geometry the kernel builds. Large enough to clear depth-buffer
    /// quantisation at the zoom levels a millimetre-scale part is worked at
    /// (~1e-3mm resolvable at a 150mm camera distance with this projection),
    /// small enough to be invisible against any real feature size.
    public static let faceSketchDrawOffset: Double = 0.1 // mm
}
