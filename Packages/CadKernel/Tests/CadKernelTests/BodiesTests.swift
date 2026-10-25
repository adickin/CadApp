import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U6: the document as N first-class bodies -- editing,
/// removal with rewiring, garbage collection, and migrating version-1
/// (tip + staged) documents.
final class BodiesTests: XCTestCase {
    private func box(_ x: Double, _ y: Double, _ z: Double, at origin: Point3 = .zero) -> CadKernel.Operation {
        .box(origin: origin, size: Vector3(x: x, y: y, z: z), datum: BuiltInDatum.worldXY)
    }

    private func move(_ node: NodeID, dx: Double) -> CadKernel.Operation {
        .transform(node: node, matrix: .translation(dx: dx, dy: 0, dz: 0))
    }

    private func volume(of head: NodeID, in document: Document) async throws -> Double {
        let result = await Evaluator().evaluate(document)
        return try XCTUnwrap(result.shape(for: head), "\(String(describing: result.shapes[head]))").volume
    }

    func testAddedBodiesAreAllRootsWithNames() {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let b = doc.addBody(box(5, 5, 5))
        XCTAssertEqual(doc.roots, [a, b])
        XCTAssertEqual(doc.bodies.map(\.name), ["Body 1", "Body 2"])
        XCTAssertEqual(doc.stepOrder, [a, b])
    }

    func testAppendingAStepKeepsTheBodysIdentityAndName() throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let moved = try XCTUnwrap(doc.appendStep(move(a, dx: 5)))
        XCTAssertEqual(doc.roots, [moved])
        let body = try XCTUnwrap(doc.bodies.first)
        XCTAssertEqual(body.base, a)
        XCTAssertEqual(body.head, moved)
        XCTAssertEqual(body.steps, [a, moved])
        XCTAssertEqual(body.name, "Body 1")
    }

    func testAppendingOnANonRootIsRefused() {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        _ = doc.appendStep(move(a, dx: 5))
        XCTAssertNil(doc.appendStep(move(a, dx: 9)), "a is no longer the body's head")
    }

    func testCombineTakesTheToolOutOfTheRoots() async throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let b = doc.addBody(box(10, 10, 10, at: Point3(x: 5, y: 0, z: 0)))
        let joined = try XCTUnwrap(doc.combine(.union, target: a, tool: b))
        XCTAssertEqual(doc.roots, [joined])
        XCTAssertEqual(doc.bodies.count, 1)
        XCTAssertEqual(doc.body(containing: b)?.head, joined, "the tool is now part of the target body")
        let v = try await volume(of: joined, in: doc)
        XCTAssertEqual(v, 1500, accuracy: 1e-6)
    }

    func testRemovingABooleanGivesTheToolBackAsABody() throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let b = doc.addBody(box(4, 4, 4))
        let cut = try XCTUnwrap(doc.combine(.subtract, target: a, tool: b))
        doc.removeStep(cut)
        XCTAssertEqual(Set(doc.roots), [a, b])
        XCTAssertNil(doc.nodes[cut])
        XCTAssertEqual(doc.bodies.map(\.name), ["Body 1", "Body 2"], "the tool keeps its name")
    }

    func testRemovingAMidChainStepRewiresWhatBuiltOnIt() async throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let first = try XCTUnwrap(doc.appendStep(move(a, dx: 100)))
        let fillet = try XCTUnwrap(doc.appendStep(.fillet(junction: .selection(node: first, filter: .all), radius: 1)))
        doc.removeStep(first)
        XCTAssertEqual(doc.nodes[fillet]?.operation, .fillet(junction: .selection(node: a, filter: .all), radius: 1))
        XCTAssertEqual(doc.bodies.first?.steps, [a, fillet])
        let result = await Evaluator().evaluate(doc)
        let shape = try XCTUnwrap(result.shape(for: fillet))
        XCTAssertLessThan(try shape.boundingBox().max.x, 11, "the move is gone")
    }

    func testRemovingATheFirstStepOfABooleansToolRemovesTheBoolean() async throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let b = doc.addBody(box(4, 4, 4))
        let cut = try XCTUnwrap(doc.combine(.subtract, target: a, tool: b))
        let moved = try XCTUnwrap(doc.appendStep(move(cut, dx: 1)))
        doc.removeStep(b)
        XCTAssertNil(doc.nodes[b])
        XCTAssertNil(doc.nodes[cut])
        XCTAssertEqual(doc.roots, [moved])
        XCTAssertEqual(doc.nodes[moved]?.operation, move(a, dx: 1))
        let v = try await volume(of: moved, in: doc)
        XCTAssertEqual(v, 1000, accuracy: 1e-6, "no cut any more")
    }

    func testRemovingTheFirstStepOfABodyThatAbsorbedAnotherFreesIt() throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let b = doc.addBody(box(4, 4, 4))
        _ = try XCTUnwrap(doc.combine(.union, target: a, tool: b))
        doc.removeStep(a)
        XCTAssertEqual(doc.roots, [b])
        XCTAssertEqual(doc.bodies.map(\.name), ["Body 2"])
    }

    func testDeletingABodyCollectsWhatOnlyItUsed() throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let b = doc.addBody(box(4, 4, 4))
        let moved = try XCTUnwrap(doc.appendStep(move(b, dx: 20)))
        doc.measurements[MeasurementID()] = ModelMeasurement(
            a: MeasureRef(node: a, kind: .point, point: .zero), b: MeasureRef(node: moved, kind: .point, point: .zero))
        doc.deleteBody(head: moved)
        XCTAssertEqual(Set(doc.nodes.keys), [a])
        XCTAssertEqual(doc.stepOrder, [a])
        XCTAssertTrue(doc.measurements.isEmpty)
        XCTAssertEqual(Array(doc.bodyInfo.keys), [a])
    }

    func testABodyAnotherBodysSketchSitsOnSurvivesGarbageCollection() {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        var sketch = Sketch(plane: .face(FaceRef(node: a, point: Point3(x: 5, y: 5, z: 10), normal: Vector3(x: 0, y: 0, z: 1))))
        SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: -1, y: -1), width: 2, height: 2)
        let sketchID = SketchID()
        doc.setSketch(sketch, id: sketchID)
        let boss = doc.addBody(.extrude(sketch: sketchID, region: nil, distance: 2, direction: .positive))
        doc.roots = [boss] // a is no longer drawn, but the boss still needs it
        doc.collectGarbage()
        XCTAssertNotNil(doc.nodes[a])
        XCTAssertNotNil(doc.sketches[sketchID])
    }

    func testHiddenAndRenamedSurviveJSON() throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        doc.setName("Bracket", ofBody: a)
        doc.setHidden(true, ofBody: a)
        let decoded = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(doc))
        XCTAssertEqual(decoded, doc)
        XCTAssertEqual(decoded.bodies.first?.name, "Bracket")
        XCTAssertEqual(decoded.bodies.first?.isHidden, true)
        XCTAssertTrue(decoded.visibleBodies.isEmpty)
    }

    func testMostRecentBodyFollowsTheLastStep() throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let b = doc.addBody(box(4, 4, 4))
        XCTAssertEqual(doc.mostRecentBody?.base, b)
        _ = doc.appendStep(move(a, dx: 1))
        XCTAssertEqual(doc.mostRecentBody?.base, a)
    }

    func testNextBodyNameSkipsPastTheHighestInUse() {
        var doc = Document()
        let a = doc.addBody(box(1, 1, 1))
        _ = doc.addBody(box(1, 1, 1))
        doc.deleteBody(head: a)
        XCTAssertEqual(doc.nextBodyName(), "Body 3")
    }

    /// A version-1 document: the tip (a box cut by a staged-then-consumed
    /// cylinder) is the only root; a second, still-staged box is unrooted.
    func testVersionOneDocumentMigratesToBodies() async throws {
        let tipBox = Node(operation: box(10, 10, 10))
        let cutter = Node(operation: .cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 2, height: 10))
        let cut = Node(operation: .boolean(op: .subtract, target: tipBox.id, tool: cutter.id))
        let staged = Node(operation: box(3, 3, 3, at: Point3(x: 50, y: 0, z: 0)))
        var v1 = Document(formatVersion: 1)
        for node in [tipBox, cutter, cut, staged] { v1.nodes[node.id] = node }
        v1.roots = [cut.id]
        v1.stepOrder = []
        v1.bodyInfo = [:]

        // Encode as a version-1 file would have been written: no U6 keys.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(v1)) as? [String: Any])
        json["bodyInfo"] = nil
        json["stepOrder"] = nil
        json["sketchOrder"] = nil
        let data = try JSONSerialization.data(withJSONObject: json)

        let migrated = try JSONDecoder().decode(Document.self, from: data)
        XCTAssertEqual(migrated.formatVersion, Document.currentFormatVersion)
        XCTAssertEqual(migrated.roots, [cut.id, staged.id], "tip first, then the staged body")
        XCTAssertEqual(migrated.bodies.map(\.name), ["Body 1", "Body 2"])
        XCTAssertEqual(Set(migrated.stepOrder), Set([tipBox.id, cutter.id, cut.id, staged.id]))
        let order = migrated.stepOrder
        XCTAssertLessThan(order.firstIndex(of: tipBox.id)!, order.firstIndex(of: cut.id)!)
        XCTAssertLessThan(order.firstIndex(of: cutter.id)!, order.firstIndex(of: cut.id)!)
        XCTAssertEqual(migrated.bodies.first?.steps, [tipBox.id, cut.id])

        let result = await Evaluator().evaluate(migrated)
        XCTAssertNotNil(result.shape(for: cut.id))
        XCTAssertNotNil(result.shape(for: staged.id), "the staged body is a root now, so it's evaluated")
    }

    /// ROADMAP.md Phase U7: the steps that matter to one body.
    func testStepsRelevantToABody() throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let b = doc.addBody(box(4, 4, 4))
        let other = doc.addBody(box(1, 1, 1, at: Point3(x: 50, y: 0, z: 0)))
        let cut = try XCTUnwrap(doc.combine(.subtract, target: a, tool: b))
        let moved = try XCTUnwrap(doc.appendStep(move(cut, dx: 1)))
        XCTAssertEqual(doc.steps(relevantTo: moved), [a, b, cut, moved])
        XCTAssertEqual(doc.steps(relevantTo: other), [other])
    }

    func testReplacingReferencesCoversEveryInputKind() {
        let old = NodeID(), new = NodeID(), other = NodeID()
        XCTAssertEqual(
            CadKernel.Operation.boolean(op: .union, target: old, tool: other).replacingReferences(to: old, with: new),
            .boolean(op: .union, target: new, tool: other))
        XCTAssertEqual(
            CadKernel.Operation.chamfer(junction: .between(other, old), distance: 1, angle: nil).replacingReferences(to: old, with: new),
            .chamfer(junction: .between(other, new), distance: 1, angle: nil))
        XCTAssertEqual(move(old, dx: 1).replacingReferences(to: old, with: new), move(new, dx: 1))
    }

    // MARK: - Bridge additions (U1/U5/U6)

    func testVolumeBoundsCentroidCompoundAndFaceExtraction() throws {
        let shape = Shape.box(dx: 10, dy: 20, dz: 30)
        XCTAssertEqual(shape.volume, 6000, accuracy: 1e-6)
        let bounds = try shape.boundingBox()
        XCTAssertEqual(bounds.max.z, 30, accuracy: 1e-6)
        XCTAssertEqual(bounds.min.x, 0, accuracy: 1e-6)

        let top = try (0..<shape.faceCount).first { try shape.planarFace(at: $0).normal.z > 0.9 }!
        let centroid = try shape.faceCentroid(at: top)
        XCTAssertEqual(centroid.x, 5, accuracy: 1e-6)
        XCTAssertEqual(centroid.y, 10, accuracy: 1e-6)
        XCTAssertEqual(centroid.z, 30, accuracy: 1e-6)

        let face = try shape.extractFace(at: top)
        XCTAssertEqual(face.faceCount, 1)
        XCTAssertEqual(try face.extruded(by: Vector3(x: 0, y: 0, z: 2)).volume, 400, accuracy: 1e-6)

        let pair = try Shape.compound([shape, Shape.box(dx: 1, dy: 1, dz: 1)])
        XCTAssertEqual(pair.volume, 6001, accuracy: 1e-6)
    }

    func testCurvedFaceHasACentroid() throws {
        let cylinder = try Shape.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 5, height: 10)
        let side = try (0..<cylinder.faceCount).first { (try? cylinder.planarFace(at: $0)) == nil }!
        XCTAssertEqual(try cylinder.faceCentroid(at: side).z, 5, accuracy: 1e-6)
    }

    func testNearPointsFilletsEveryTappedEdge() async throws {
        var doc = Document()
        let a = doc.addBody(box(10, 10, 10))
        let fillet = try XCTUnwrap(doc.appendStep(.fillet(
            junction: .selection(node: a, filter: .nearPoints([Point3(x: 5, y: 0, z: 10), Point3(x: 5, y: 10, z: 10)])),
            radius: 2)))
        let result = await Evaluator().evaluate(doc)
        let shape = try XCTUnwrap(result.shape(for: fillet))
        XCTAssertEqual(shape.faceCount, 8, "two rounded edges add two faces to a box's six")
    }
}
