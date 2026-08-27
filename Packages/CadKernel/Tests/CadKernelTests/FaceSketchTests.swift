import XCTest
@testable import CadKernel

/// ROADMAP.md Phase 6b: sketching on a face of an already-extruded body,
/// then extruding or cutting with it. Covers the three layers the feature
/// spans -- the kernel's face-plane resolution, the `Datum` frame derived
/// from it, and the `Evaluator` end-to-end (including that editing the base
/// body actually moves what was sketched on it, which is the whole reason
/// the reference is fuzzy rather than a stored face index).
final class FaceSketchTests: XCTestCase {

    private func boundingBox(of mesh: Mesh) -> (min: (Float, Float, Float), max: (Float, Float, Float)) {
        var minV = (Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude)
        var maxV = (-Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude)
        for i in stride(from: 0, to: mesh.vertices.count, by: 3) {
            let (x, y, z) = (mesh.vertices[i], mesh.vertices[i + 1], mesh.vertices[i + 2])
            minV = (min(minV.0, x), min(minV.1, y), min(minV.2, z))
            maxV = (max(maxV.0, x), max(maxV.1, y), max(maxV.2, z))
        }
        return (minV, maxV)
    }

    // MARK: - Kernel: resolving a face to a plane

    func testBoxTopFaceResolvesToCentroidAndOutwardNormal() throws {
        let box = Shape.box(dx: 40, dy: 30, dz: 20)
        let face = try box.planarFace(nearestTo: Point3(x: 20, y: 15, z: 20), facing: Vector3(x: 0, y: 0, z: 1))

        XCTAssertEqual(face.origin.x, 20, accuracy: 1e-6)
        XCTAssertEqual(face.origin.y, 15, accuracy: 1e-6)
        XCTAssertEqual(face.origin.z, 20, accuracy: 1e-6)
        XCTAssertEqual(face.normal.x, 0, accuracy: 1e-9)
        XCTAssertEqual(face.normal.y, 0, accuracy: 1e-9)
        XCTAssertEqual(face.normal.z, 1, accuracy: 1e-9, "the top face's normal must point out of the material")
    }

    func testBoxBottomFaceNormalPointsOutOfTheMaterialToo() throws {
        let box = Shape.box(dx: 40, dy: 30, dz: 20)
        let face = try box.planarFace(nearestTo: Point3(x: 20, y: 15, z: 0), facing: Vector3(x: 0, y: 0, z: -1))
        XCTAssertEqual(face.normal.z, -1, accuracy: 1e-9)
    }

    /// The tap point is never exactly the centroid in practice -- it's
    /// whatever the ID-buffer pick reported. Resolution has to survive that.
    func testResolutionIsRobustToAnOffCentreReferencePoint() throws {
        let box = Shape.box(dx: 40, dy: 30, dz: 20)
        let face = try box.planarFace(nearestTo: Point3(x: 38, y: 2, z: 20.4), facing: Vector3(x: 0, y: 0, z: 1))
        XCTAssertEqual(face.normal.z, 1, accuracy: 1e-9)
        XCTAssertEqual(face.origin.z, 20, accuracy: 1e-6)
    }

    /// A curved wall must never win the search, even when it's closer to the
    /// stored point than any flat face -- it can't hold a sketch at all, so
    /// picking it would just be a confusing failure one step later.
    func testCurvedFaceIsExcludedFromTheSearch() throws {
        let cylinder = try Shape.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 5, height: 20)
        // Dead on the curved wall, halfway up: 10mm from either flat cap,
        // 0mm from the side face.
        let face = try cylinder.planarFace(nearestTo: Point3(x: 5, y: 0, z: 10), facing: Vector3(x: 0, y: 0, z: 1))
        XCTAssertEqual(face.normal.z, 1, accuracy: 1e-9, "only a flat cap can be a sketch plane here")
    }

    func testPlanarFaceByIndexRejectsACurvedFace() throws {
        let cylinder = try Shape.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 5, height: 20)
        let planarCount = (0..<cylinder.faceCount).filter { (try? cylinder.planarFace(at: $0)) != nil }.count
        XCTAssertEqual(cylinder.faceCount, 3, "a cylinder is a side plus two caps")
        XCTAssertEqual(planarCount, 2, "the curved side must not report a plane")
    }

    /// The degenerate tie the direction filter exists to break: on a 35mm
    /// box, the old 20mm top-face centroid is exactly 15mm from the new top
    /// face *and* from both 30mm-deep side faces. Distance alone can't
    /// choose; direction can.
    func testDirectionBreaksTheDistanceTieAfterAResize() throws {
        let grown = Shape.box(dx: 40, dy: 30, dz: 35)
        let staleCentroid = Point3(x: 20, y: 15, z: 20)

        let up = try grown.planarFace(nearestTo: staleCentroid, facing: Vector3(x: 0, y: 0, z: 1))
        XCTAssertEqual(up.origin.z, 35, accuracy: 1e-6)
        XCTAssertEqual(up.normal.z, 1, accuracy: 1e-9)

        // Same point, a different stored direction, a different face -- proof
        // it's the normal doing the work and not distance happening to agree.
        let sideways = try grown.planarFace(nearestTo: staleCentroid, facing: Vector3(x: 0, y: -1, z: 0))
        XCTAssertEqual(sideways.origin.y, 0, accuracy: 1e-6)
        XCTAssertEqual(sideways.normal.y, -1, accuracy: 1e-9)
    }

    func testNoFaceFacingTheRightWayFailsRatherThanPickingAnotherFace() {
        let box = Shape.box(dx: 40, dy: 30, dz: 20)
        // Nothing on a box faces this way. Silently seating the sketch on
        // whichever face happened to be nearest would be the worst outcome.
        XCTAssertThrowsError(
            try box.planarFace(nearestTo: Point3(x: 20, y: 15, z: 20), facing: Vector3(x: 1, y: 1, z: 1)))
    }

    func testFacePlaneByIndexRejectsAnOutOfRangeIndex() {
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        XCTAssertThrowsError(try box.planarFace(at: 99))
    }

    // MARK: - Datum: the frame derived from a plane

    func testDatumFromNormalIsOrthonormalAndReproducesTheNormal() {
        let normals = [
            Vector3(x: 0, y: 0, z: 1),
            Vector3(x: 0, y: 0, z: -1),
            Vector3(x: 1, y: 0, z: 0),
            Vector3(x: 0, y: 1, z: 0),
            Vector3(x: 1, y: 2, z: 3),
            Vector3(x: -0.3, y: 0.7, z: -0.6),
        ]
        for normal in normals {
            let datum = Datum(origin: Point3(x: 1, y: 2, z: 3), normal: normal)
            XCTAssertEqual(datum.xAxis.magnitude, 1, accuracy: 1e-9)
            XCTAssertEqual(datum.yAxis.magnitude, 1, accuracy: 1e-9)
            XCTAssertEqual(datum.xAxis.dot(datum.yAxis), 0, accuracy: 1e-9)
            let expected = normal.normalized
            XCTAssertEqual(datum.normal.x, expected.x, accuracy: 1e-9)
            XCTAssertEqual(datum.normal.y, expected.y, accuracy: 1e-9)
            XCTAssertEqual(datum.normal.z, expected.z, accuracy: 1e-9)
        }
    }

    /// The whole point of deriving the frame from the normal rather than from
    /// OCCT's surface parametrization: the same plane always gives the same
    /// axes, so 2D points stored against it don't rotate between rebuilds.
    func testDatumFromNormalIsDeterministic() {
        let a = Datum(origin: .zero, normal: Vector3(x: 0, y: 0, z: 1))
        let b = Datum(origin: .zero, normal: Vector3(x: 0, y: 0, z: 2))
        XCTAssertEqual(a.xAxis, b.xAxis)
        XCTAssertEqual(a.yAxis, b.yAxis)
    }

    /// `offsetAlongNormal` exists so the App layer can draw a face-seated
    /// sketch a hair off the surface without the document meaning anything
    /// different. That only holds if local coordinates are untouched.
    func testOffsetAlongNormalLeavesLocalCoordinatesUnchanged() {
        let datum = Datum(origin: Point3(x: 20, y: 15, z: 20), normal: Vector3(x: 0, y: 0.6, z: 0.8))
        let lifted = datum.offsetAlongNormal(by: 0.1)
        let probe = Point2(x: 7, y: -3)
        let round = lifted.localCoordinates(of: lifted.worldPoint(from: probe))
        XCTAssertEqual(round.x, probe.x, accuracy: 1e-9)
        XCTAssertEqual(round.y, probe.y, accuracy: 1e-9)
        XCTAssertEqual(datum.localCoordinates(of: lifted.worldPoint(from: probe)).x, probe.x, accuracy: 1e-9)
        XCTAssertEqual(datum.localCoordinates(of: lifted.worldPoint(from: probe)).y, probe.y, accuracy: 1e-9)
    }

    func testProjectingPutsAPointOnThePlane() {
        let datum = Datum(origin: Point3(x: 0, y: 0, z: 20), normal: Vector3(x: 0, y: 0, z: 1))
        let projected = datum.projecting(Point3(x: 5, y: 6, z: 100))
        XCTAssertEqual(projected.x, 5, accuracy: 1e-9)
        XCTAssertEqual(projected.y, 6, accuracy: 1e-9)
        XCTAssertEqual(projected.z, 20, accuracy: 1e-9)
    }

    // MARK: - Persistence: a pre-Phase-6b sketch still loads

    func testSketchDecodesLegacyDatumKey() throws {
        // A sketch exactly as every version through Phase 6a wrote it: a bare
        // `datum` key, no `plane`. Existing autosaves are full of these.
        let json = """
        {
          "datum": {"uuid": "00000000-0000-0000-0000-000000000002"},
          "points": [],
          "entities": [],
          "constraints": []
        }
        """
        let sketch = try JSONDecoder().decode(Sketch.self, from: Data(json.utf8))
        XCTAssertEqual(sketch.plane, .datum(BuiltInDatum.worldXZ))
    }

    func testFaceSeatedSketchRoundTripsThroughJSON() throws {
        let node = NodeID()
        var sketch = Sketch(plane: .face(FaceRef(node: node, point: Point3(x: 20, y: 15, z: 20), normal: Vector3(x: 0, y: 0, z: 1))))
        SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: -5, y: -5), width: 10, height: 10)

        let data = try JSONEncoder().encode(sketch)
        let decoded = try JSONDecoder().decode(Sketch.self, from: data)
        XCTAssertEqual(decoded, sketch)
        XCTAssertEqual(decoded.plane.referencedNodeID, node)
    }

    // MARK: - Document: the dependency a sketch adds to the graph

    func testFaceSeatedSketchMakesTheExtrudeDependOnTheBaseBody() {
        let (document, boxID, extrudeID) = boxWithFaceSketch(distance: 5, direction: .positive)
        let extrudeNode = document.node(extrudeID)!
        XCTAssertEqual(extrudeNode.operation.referencedNodeIDs, [], "the operation itself names no node")
        XCTAssertEqual(document.dependencies(of: extrudeNode), [boxID], "but the document can see the sketch's plane")
    }

    func testDatumSeatedSketchAddsNoDependency() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)
        var document = Document()
        let sketchID = SketchID()
        document.sketches[sketchID] = sketch
        let node = Node(operation: .extrude(sketch: sketchID, region: nil, distance: 5, direction: .positive))
        document.add(node)
        XCTAssertEqual(document.dependencies(of: node), [])
    }

    // MARK: - Evaluator: end to end

    /// A 40x30x20 box, with a 10x10 sketch centred on its top face.
    private func boxWithFaceSketch(
        distance: Double, direction: ExtrudeDirection, boxHeight: Double = 20
    ) -> (document: Document, boxID: NodeID, extrudeID: NodeID) {
        var document = Document()
        let boxNode = Node(operation: .box(
            origin: .zero, size: Vector3(x: 40, y: 30, z: boxHeight), datum: BuiltInDatum.worldXY))
        document.add(boxNode, addAsRoot: false)

        var sketch = Sketch(plane: .face(FaceRef(
            node: boxNode.id, point: Point3(x: 20, y: 15, z: boxHeight), normal: Vector3(x: 0, y: 0, z: 1))))
        SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: -5, y: -5), width: 10, height: 10)
        let sketchID = SketchID()
        document.sketches[sketchID] = sketch

        let extrudeNode = Node(operation: .extrude(
            sketch: sketchID, region: nil, distance: distance, direction: direction))
        document.add(extrudeNode)
        return (document, boxNode.id, extrudeNode.id)
    }

    func testExtrudeOfATopFaceSketchSitsOnTopOfTheBox() async throws {
        let (document, _, extrudeID) = boxWithFaceSketch(distance: 5, direction: .positive)
        let shape = try await Evaluator().evaluate(document, node: extrudeID)
        let box = boundingBox(of: try shape.tessellated(deflection: 0.05))

        // The sketch's local origin is the top face's centroid (20, 15, 20),
        // and its local +Z is that face's outward normal.
        XCTAssertEqual(box.min.0, 15, accuracy: 1e-4)
        XCTAssertEqual(box.max.0, 25, accuracy: 1e-4)
        XCTAssertEqual(box.min.1, 10, accuracy: 1e-4)
        XCTAssertEqual(box.max.1, 20, accuracy: 1e-4)
        XCTAssertEqual(box.min.2, 20, accuracy: 1e-4, "a boss starts at the face it was drawn on")
        XCTAssertEqual(box.max.2, 25, accuracy: 1e-4)
    }

    func testExtrudingIntoTheFaceGoesDownwardIntoTheMaterial() async throws {
        let (document, _, extrudeID) = boxWithFaceSketch(distance: 5, direction: .negative)
        let shape = try await Evaluator().evaluate(document, node: extrudeID)
        let box = boundingBox(of: try shape.tessellated(deflection: 0.05))
        XCTAssertEqual(box.min.2, 15, accuracy: 1e-4)
        XCTAssertEqual(box.max.2, 20, accuracy: 1e-4)
    }

    /// The user-visible payoff: draw on a face, extrude into it, subtract.
    func testSubtractingAFaceSketchExtrudeCutsAPocket() async throws {
        var (document, boxID, extrudeID) = boxWithFaceSketch(distance: 5, direction: .negative)
        let cut = Node(operation: .boolean(op: .subtract, target: boxID, tool: extrudeID))
        document.roots = [cut.id]
        document.add(cut, addAsRoot: false)

        let result = await Evaluator().evaluate(document)
        guard case .success(let shape) = result.shapes[cut.id] else {
            return XCTFail("pocket cut failed: \(String(describing: result.shapes[cut.id]))")
        }
        // A pocket adds a floor plus four walls to the box's six faces, and
        // splits the top face into a ring -- the count going up at all is the
        // signal that material actually came out.
        XCTAssertGreaterThan(shape.faceCount, Shape.box(dx: 40, dy: 30, dz: 20).faceCount)

        let box = boundingBox(of: try shape.tessellated(deflection: 0.05))
        XCTAssertEqual(box.max.2, 20, accuracy: 1e-4, "the cut must not change the outer envelope")
        XCTAssertEqual(box.min.2, 0, accuracy: 1e-4)
    }

    /// The reason the face reference is a point and not a stored index:
    /// changing the base body has to carry everything sketched on it along.
    func testResizingTheBaseBodyMovesTheSketchWithIt() async throws {
        let evaluator = Evaluator()
        let (document, boxID, extrudeID) = boxWithFaceSketch(distance: 5, direction: .positive)

        let before = try await evaluator.evaluate(document, node: extrudeID)
        XCTAssertEqual(boundingBox(of: try before.tessellated(deflection: 0.05)).min.2, 20, accuracy: 1e-4)

        // The box gets taller. Nothing about the sketch, the extrude, or the
        // stored reference point changes -- only the box's own operation.
        var taller = document
        taller.nodes[boxID]?.operation = .box(
            origin: .zero, size: Vector3(x: 40, y: 30, z: 35), datum: BuiltInDatum.worldXY)

        let after = try await evaluator.evaluate(taller, node: extrudeID)
        XCTAssertFalse(before === after, "the extrude depends on the box and must recompute")
        let box = boundingBox(of: try after.tessellated(deflection: 0.05))
        XCTAssertEqual(box.min.2, 35, accuracy: 1e-4, "the boss rides the top face up")
        XCTAssertEqual(box.max.2, 40, accuracy: 1e-4)
    }

    /// Sketch content is part of the content hash as of Phase 6b -- before
    /// that, re-dimensioning a profile without touching the extrude's own
    /// parameters produced an identical hash and served the old solid.
    func testEditingOnlyTheSketchStillRecomputes() async throws {
        let evaluator = Evaluator()
        var document = Document()
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 40, height: 30)
        let sketchID = SketchID()
        document.sketches[sketchID] = sketch
        let node = Node(operation: .extrude(sketch: sketchID, region: nil, distance: 20, direction: .positive))
        document.add(node)

        let before = try await evaluator.evaluate(document, node: node.id)

        var widened = document
        var widerSketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &widerSketch, corner: .zero, width: 60, height: 30)
        widened.sketches[sketchID] = widerSketch

        let after = try await evaluator.evaluate(widened, node: node.id)
        XCTAssertFalse(before === after, "the sketch changed; the extrude must recompute")
        XCTAssertEqual(boundingBox(of: try after.tessellated(deflection: 0.1)).max.0, 60, accuracy: 1e-4)
    }
}
