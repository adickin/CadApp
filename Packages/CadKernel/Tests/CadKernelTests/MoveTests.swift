import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U8: rotation on the Move gizmo (rigid matrices, a Move
/// step that composes translation and rotation, measurements that follow a
/// turned body) and Copy mode (`Document.duplicateBody`).
final class MoveTests: XCTestCase {
    private let z = Vector3(x: 0, y: 0, z: 1)

    private func assertClose(_ p: Point3, _ q: Point3, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.x, q.x, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(p.y, q.y, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(p.z, q.z, accuracy: 1e-9, file: file, line: line)
    }

    // MARK: Matrix4

    func testRotationAboutACentre() {
        let r = Matrix4.rotation(axis: z, degrees: 90, about: Point3(x: 10, y: 0, z: 0))
        assertClose(r.apply(Point3(x: 20, y: 0, z: 5)), Point3(x: 10, y: 10, z: 5))
        assertClose(r.apply(Point3(x: 10, y: 0, z: 0)), Point3(x: 10, y: 0, z: 0))
        XCTAssertTrue(r.isRigid)
        XCTAssertNil(r.pureTranslation)
    }

    func testProductAppliesRightFirst() {
        let t = Matrix4.translation(dx: 5, dy: 0, dz: 0)
        let r = Matrix4.rotation(axis: z, degrees: 90)
        assertClose((t * r).apply(Point3(x: 1, y: 0, z: 0)), Point3(x: 5, y: 1, z: 0))
        assertClose((r * t).apply(Point3(x: 1, y: 0, z: 0)), Point3(x: 0, y: 6, z: 0))
    }

    func testRigidInverse() throws {
        let m = Matrix4.translation(dx: 3, dy: -4, dz: 7) * Matrix4.rotation(eulerDegrees: Vector3(x: 20, y: -35, z: 110))
        let inverse = try XCTUnwrap(m.rigidInverse)
        XCTAssertTrue((m * inverse).isClose(to: .identity, tolerance: 1e-12))
        XCTAssertNil(Matrix4(m: [2, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]).rigidInverse, "a scale isn't a Move")
        XCTAssertFalse(Matrix4(m: [-1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]).isRigid, "nor is a mirror")
    }

    func testEulerAnglesRoundTrip() {
        for e in [Vector3(x: 30, y: 0, z: 0), Vector3(x: 0, y: 45, z: 0), Vector3(x: 0, y: 0, z: -120),
                  Vector3(x: 15, y: -30, z: 75), Vector3(x: 170, y: 10, z: -95)] {
            let back = Matrix4.rotation(eulerDegrees: e).eulerDegrees
            XCTAssertTrue(Matrix4.rotation(eulerDegrees: back).isClose(to: .rotation(eulerDegrees: e), tolerance: 1e-9), "\(e) -> \(back)")
        }
        XCTAssertEqual(Matrix4.rotation(eulerDegrees: Vector3(x: 30, y: 0, z: 0)).eulerDegrees, Vector3(x: 30, y: 0, z: 0))
        // Gimbal lock still reproduces the same rotation.
        let locked = Matrix4.rotation(eulerDegrees: Vector3(x: 25, y: 90, z: 0))
        XCTAssertTrue(Matrix4.rotation(eulerDegrees: locked.eulerDegrees).isClose(to: locked, tolerance: 1e-9))
    }

    func testMoveKeepsThePivotOffsetSeparateFromTheTurn() {
        let pivot = Point3(x: 5, y: 5, z: 5)
        let m = Matrix4.move(pivot: pivot, offset: Vector3(x: 10, y: 0, z: 0), rotation: .rotation(axis: z, degrees: 90))
        assertClose(m.apply(pivot), Point3(x: 15, y: 5, z: 5))
        XCTAssertEqual(m.offset(ofPivot: pivot), Vector3(x: 10, y: 0, z: 0))
        XCTAssertEqual(m.eulerDegrees.z, 90, accuracy: 1e-9)
    }

    // MARK: The Move step

    private func box(_ doc: inout Document, x: Double = 0) -> NodeID {
        doc.addBody(.box(origin: Point3(x: x, y: 0, z: 0), size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
    }

    func testSetMoveAppendsOnceThenUpdatesInPlace() throws {
        var doc = Document()
        let b = box(&doc)
        let head = try XCTUnwrap(doc.setMove(.translation(dx: 5, dy: 0, dz: 0), onBody: b))
        XCTAssertNotEqual(head, b)
        let turned = Matrix4.move(pivot: Point3(x: 5, y: 5, z: 5), offset: Vector3(x: 5, y: 0, z: 0),
                                  rotation: .rotation(axis: z, degrees: 45))
        XCTAssertEqual(doc.setMove(turned, onBody: head), head, "the same step, now with a turn")
        XCTAssertEqual(doc.bodies[0].steps.count, 2)
        XCTAssertTrue(doc.trailingMove(of: head).isClose(to: turned))
        XCTAssertNil(doc.setMove(Matrix4(m: [2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 1]), onBody: head))
    }

    func testIdentityMoveOnAnUnmovedBodyAddsNothing() {
        var doc = Document()
        let b = box(&doc)
        XCTAssertEqual(doc.setMove(.identity, onBody: b), b)
        XCTAssertEqual(doc.nodes.count, 1)
    }

    func testARotatedMoveEvaluates() async throws {
        var doc = Document()
        let b = box(&doc)
        let m = Matrix4.move(pivot: Point3(x: 5, y: 5, z: 5), offset: .zero, rotation: .rotation(axis: z, degrees: 45))
        let head = try XCTUnwrap(doc.setMove(m, onBody: b))
        let shape = try await Evaluator().evaluate(doc, node: head)
        let bounds = try shape.boundingBox()
        let half = 5 * 2.0.squareRoot()
        XCTAssertEqual(bounds.min.x, 5 - half, accuracy: 1e-6)
        XCTAssertEqual(bounds.max.y, 5 + half, accuracy: 1e-6)
        XCTAssertEqual(shape.volume, 1000, accuracy: 1e-6)
        XCTAssertEqual(shape.faceCount, 6, "a rigid Move keeps analytic faces")
    }

    // MARK: Measurements follow a turned body

    func testAMeasurementFollowsARotatedBody() throws {
        var doc = Document()
        let a = box(&doc)
        let b = box(&doc, x: 30)
        // A's +X face to B's -X face (x = 30): 20 apart.
        let m = ModelMeasurement(
            a: MeasureRef(node: a, kind: .face, point: Point3(x: 10, y: 5, z: 5), normal: Vector3(x: 1, y: 0, z: 0)),
            b: MeasureRef(node: b, kind: .face, point: Point3(x: 30, y: 5, z: 5), normal: Vector3(x: -1, y: 0, z: 0)))
        XCTAssertEqual(try XCTUnwrap(MeasurementResolver.resolve(m, in: doc)).value, 20, accuracy: 1e-9)
        // Turn B 180 degrees about its own centre: the picked face now faces +X at x = 40.
        doc.setMove(.rotation(axis: z, degrees: 180, about: Point3(x: 35, y: 5, z: 5)), onBody: b)
        let r = try XCTUnwrap(MeasurementResolver.resolve(m, in: doc))
        XCTAssertEqual(r.value, 30, accuracy: 1e-9)
        XCTAssertEqual(MeasurementResolver.worldPoint(m.b, in: doc).x, 40, accuracy: 1e-9)
    }

    func testEditingTheMoveInPlaceRebasesWhatWasPickedOnIt() throws {
        var doc = Document()
        let a = box(&doc)
        let b = box(&doc, x: 30)
        let head = try XCTUnwrap(doc.setMove(.translation(dx: 10, dy: 0, dz: 0), onBody: b))
        // Picked after the move, on the moved node: B's -X face at x = 40.
        let m = ModelMeasurement(
            a: MeasureRef(node: a, kind: .face, point: Point3(x: 10, y: 5, z: 5), normal: Vector3(x: 1, y: 0, z: 0)),
            b: MeasureRef(node: head, kind: .face, point: Point3(x: 40, y: 5, z: 5), normal: Vector3(x: -1, y: 0, z: 0)))
        doc.measurements[m.id] = m
        XCTAssertEqual(try XCTUnwrap(MeasurementResolver.resolve(m, in: doc)).value, 30, accuracy: 1e-9)
        doc.setMove(.rotation(axis: z, degrees: 90, about: Point3(x: 45, y: 5, z: 5)) * .translation(dx: 10, dy: 0, dz: 0), onBody: head)
        let rebased = try XCTUnwrap(doc.measurements[m.id])
        assertClose(rebased.b.point, Point3(x: 45, y: 0, z: 5))
        let n = try XCTUnwrap(rebased.b.normal)
        XCTAssertEqual(n.y, -1, accuracy: 1e-9)
    }

    // MARK: Copy

    func testDuplicateBodyIsAnIndependentCopy() async throws {
        var doc = Document()
        let b = box(&doc)
        let filleted = try XCTUnwrap(doc.appendStep(.fillet(junction: .selection(node: b, filter: .all), radius: 1)))
        let copy = try XCTUnwrap(doc.duplicateBody(head: filleted))
        XCTAssertEqual(doc.bodies.count, 2)
        XCTAssertEqual(doc.bodies[1].steps.count, 2)
        XCTAssertTrue(Set(doc.bodies[1].steps).isDisjoint(with: doc.bodies[0].steps))
        XCTAssertEqual(doc.bodies[1].name, "Body 2")

        let result = await Evaluator().evaluate(doc)
        let original = try XCTUnwrap(result.shape(for: filleted)), copied = try XCTUnwrap(result.shape(for: copy))
        XCTAssertEqual(copied.volume, original.volume, accuracy: 1e-6)

        // Editing the copy leaves the original alone.
        let copyBase = doc.bodies[1].base
        doc.replaceOperation(of: copyBase, with: .box(origin: .zero, size: Vector3(x: 20, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let after = await Evaluator().evaluate(doc)
        XCTAssertEqual(try XCTUnwrap(after.shape(for: filleted)).volume, original.volume, accuracy: 1e-6)
        XCTAssertGreaterThan(try XCTUnwrap(after.shape(for: copy)).volume, original.volume + 900)
    }

    func testDuplicatingABodyCopiesItsSketchesAndAbsorbedBodies() async throws {
        var doc = Document()
        let b = box(&doc)
        // A boss sketched on the box's top face, joined.
        var sketch = Sketch(plane: .face(FaceRef(node: b, point: Point3(x: 5, y: 5, z: 10), normal: z)))
        let c = sketch.addPoint(.zero)
        sketch.addEntity(.circle(center: c, radius: 2))
        let sketchID = SketchID()
        doc.setSketch(sketch, id: sketchID)
        let boss = doc.addBody(.extrude(sketch: sketchID, region: nil, distance: 5, direction: .positive))
        let joined = try XCTUnwrap(doc.combine(.union, target: b, tool: boss))

        let copy = try XCTUnwrap(doc.duplicateBody(head: joined))
        XCTAssertEqual(doc.sketches.count, 2)
        let copiedSketch = try XCTUnwrap(doc.sketches.values.first { $0 != sketch })
        guard case .face(let face) = copiedSketch.plane else { return XCTFail("still on a face") }
        XCTAssertTrue(doc.bodies[1].steps.contains(face.node), "re-seated on the copy's own box")

        // Moving the copy away and then deleting the original keeps the copy whole.
        let moved = try XCTUnwrap(doc.setMove(.translation(dx: 50, dy: 0, dz: 0), onBody: copy))
        doc.deleteBody(head: joined)
        let shape = try await Evaluator().evaluate(doc, node: moved)
        XCTAssertEqual(shape.volume, 1000 + Double.pi * 4 * 5, accuracy: 1e-3)
        XCTAssertEqual(try shape.boundingBox().min.x, 50, accuracy: 1e-6)
    }

    func testDuplicateRefusesANonBody() {
        var doc = Document()
        let b = box(&doc)
        let head = doc.appendStep(.transform(node: b, matrix: .translation(dx: 1, dy: 0, dz: 0)))!
        XCTAssertNil(doc.duplicateBody(head: b), "an inner step isn't a body")
        XCTAssertNotNil(doc.duplicateBody(head: head))
    }
}
