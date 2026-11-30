import XCTest
@testable import CadKernel

final class MeasurementTests: XCTestCase {
    /// Box A at x 0..10; box B (also 0..10 as built) moved +30 in X.
    private func twoBoxes() -> (doc: Document, a: NodeID, bBuilt: NodeID, bMoved: NodeID) {
        let a = Node(operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let b = Node(operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let moved = Node(operation: .transform(node: b.id, matrix: .translation(dx: 30, dy: 0, dz: 0)))
        var doc = Document()
        doc.add(a)
        doc.add(b, addAsRoot: false)
        doc.add(moved)
        return (doc, a.id, b.id, moved.id)
    }

    private func gap(_ s: (doc: Document, a: NodeID, bBuilt: NodeID, bMoved: NodeID)) -> ModelMeasurement {
        // A's +X face (x=10) to B's -X face, picked *before* B was moved (x=0).
        ModelMeasurement(
            a: MeasureRef(node: s.a, kind: .face, point: Point3(x: 10, y: 5, z: 5), normal: Vector3(x: 1, y: 0, z: 0)),
            b: MeasureRef(node: s.bBuilt, kind: .face, point: Point3(x: 0, y: 5, z: 5), normal: Vector3(x: -1, y: 0, z: 0)))
    }

    func testFaceToFaceFollowsAMovedBody() throws {
        let s = twoBoxes()
        let r = try XCTUnwrap(MeasurementResolver.resolve(gap(s), in: s.doc))
        XCTAssertEqual(r.value, 20, accuracy: 1e-9)   // B's face now at x=30, A's at 10
        XCTAssertFalse(r.isFixed)
        XCTAssertEqual(r.direction, Vector3(x: 1, y: 0, z: 0))
        XCTAssertEqual(r.end.x, 30, accuracy: 1e-9)
    }

    func testEditingMovesTheSecondBodyToTheTarget() throws {
        let s = twoBoxes()
        let m = gap(s)
        let edit = try XCTUnwrap(MeasurementResolver.edit(m, to: 12, in: s.doc))
        XCTAssertEqual(edit.body, s.bMoved)           // the head, not the node it was picked on
        XCTAssertEqual(edit.delta.x, -8, accuracy: 1e-9)

        // Apply it the way the app does and re-measure.
        var doc = s.doc
        doc.nodes[s.bMoved]?.operation = .transform(node: s.bBuilt, matrix: .translation(dx: 30 + edit.delta.x, dy: 0, dz: 0))
        XCTAssertEqual(try XCTUnwrap(MeasurementResolver.resolve(m, in: doc)).value, 12, accuracy: 1e-9)
    }

    func testSameBodyMeasurementIsFixed() throws {
        let s = twoBoxes()
        let m = ModelMeasurement(
            a: MeasureRef(node: s.a, kind: .face, point: Point3(x: 0, y: 5, z: 5), normal: Vector3(x: -1, y: 0, z: 0)),
            b: MeasureRef(node: s.a, kind: .face, point: Point3(x: 10, y: 5, z: 5), normal: Vector3(x: 1, y: 0, z: 0)))
        let r = try XCTUnwrap(MeasurementResolver.resolve(m, in: s.doc))
        XCTAssertTrue(r.isFixed)
        XCTAssertEqual(r.value, 10, accuracy: 1e-9)
        XCTAssertNil(MeasurementResolver.edit(m, to: 5, in: s.doc))
    }

    func testPointToPointIsStraightLineDistance() throws {
        let s = twoBoxes()
        let m = ModelMeasurement(
            a: MeasureRef(node: s.a, kind: .point, point: Point3(x: 0, y: 0, z: 0)),
            b: MeasureRef(node: s.bBuilt, kind: .point, point: Point3(x: 0, y: 0, z: 0)))
        XCTAssertEqual(try XCTUnwrap(MeasurementResolver.resolve(m, in: s.doc)).value, 30, accuracy: 1e-9)
    }

    func testMergingBodiesMakesTheirMeasurementFixed() throws {
        var s = twoBoxes()
        let union = Node(operation: .boolean(op: .union, target: s.bMoved, tool: s.a))
        s.doc.add(union, addAsRoot: false)
        let r = try XCTUnwrap(MeasurementResolver.resolve(gap(s), in: s.doc))
        XCTAssertTrue(r.isFixed)
    }

    func testCodableRoundTripAndOldDocumentsDecode() throws {
        let s = twoBoxes()
        var doc = s.doc
        let m = gap(s)
        doc.measurements[m.id] = m
        let decoded = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(doc))
        XCTAssertEqual(decoded.measurements[m.id], m)

        // A document saved before measurements existed has no such key.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as? [String: Any])
        object.removeValue(forKey: "measurements")
        let old = try JSONDecoder().decode(Document.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(old.measurements.isEmpty)
        XCTAssertEqual(old.nodes.count, doc.nodes.count)
    }
}

/// HANDOFF 6.6.4: mass properties, clearance and interference.
final class BodyPropertiesTests: XCTestCase {
    func testABoxsProperties() throws {
        let p = try Shape.box(dx: 40, dy: 30, dz: 20).massProperties()
        XCTAssertEqual(p.volume, 24000, accuracy: 1e-6)
        XCTAssertEqual(p.area, 5200, accuracy: 1e-6)
        XCTAssertEqual(p.centre.x, 20, accuracy: 1e-6)
        XCTAssertEqual(p.centre.z, 10, accuracy: 1e-6)
    }

    func testClearanceAndInterference() throws {
        let a = Shape.box(dx: 10, dy: 10, dz: 10)
        let apart = try Shape.box(dx: 10, dy: 10, dz: 10).transformed(by: .translation(dx: 13, dy: 0, dz: 0))
        XCTAssertEqual(try a.clearance(to: apart).distance, 3, accuracy: 1e-9)
        XCTAssertEqual(try a.interferenceVolume(with: apart), 0)
        let overlapping = try Shape.box(dx: 10, dy: 10, dz: 10).transformed(by: .translation(dx: 7, dy: 0, dz: 0))
        XCTAssertEqual(try a.clearance(to: overlapping).distance, 0, accuracy: 1e-9)
        XCTAssertEqual(try a.interferenceVolume(with: overlapping), 300, accuracy: 1e-6)
    }
}
