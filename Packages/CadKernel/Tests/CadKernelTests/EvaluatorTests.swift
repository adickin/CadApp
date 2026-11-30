import XCTest
@testable import CadKernel

/// cad-app-design.md SS4.6: "a node re-evaluates iff its own params or any
/// ancestor's output changed." `Shape` is a class, so object identity
/// (`===`) across two `evaluate()` calls on the *same* `Evaluator` is a
/// clean black-box signal: a cache hit returns the literal cached instance,
/// a recompute allocates a fresh one via a fresh OCCT call.
final class EvaluatorTests: XCTestCase {
    private func chainDocument(boxSize: Vector3, translateX: Double) -> (document: Document, boxID: NodeID, transformID: NodeID) {
        let boxNode = Node(operation: .box(origin: .zero, size: boxSize, datum: BuiltInDatum.worldXY))
        let transformNode = Node(operation: .transform(node: boxNode.id, matrix: Matrix4(m: [
            1, 0, 0, translateX,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        ])))
        var document = Document()
        document.add(boxNode, addAsRoot: false)
        document.add(transformNode)
        return (document, boxNode.id, transformNode.id)
    }

    func testUnchangedUpstreamNodeIsReusedFromCache() async throws {
        let evaluator = Evaluator()
        let (doc1, boxID, transformID) = chainDocument(boxSize: Vector3(x: 10, y: 10, z: 10), translateX: 5)

        let result1 = await evaluator.evaluate(doc1)
        let box1 = try XCTUnwrap(result1.shape(for: boxID))
        let transform1 = try XCTUnwrap(result1.shape(for: transformID))

        // Only the downstream transform's parameter changes; the box's own
        // operation is byte-for-byte identical.
        var doc2 = doc1
        doc2.nodes[transformID]?.operation = .transform(node: boxID, matrix: Matrix4(m: [
            1, 0, 0, 99,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        ]))

        let result2 = await evaluator.evaluate(doc2)
        let box2 = try XCTUnwrap(result2.shape(for: boxID))
        let transform2 = try XCTUnwrap(result2.shape(for: transformID))

        XCTAssertTrue(box1 === box2, "the box node didn't change and should be served from cache")
        XCTAssertFalse(transform1 === transform2, "the transform node's own params changed and must recompute")
    }

    func testChangingUpstreamNodeInvalidatesDownstream() async throws {
        let evaluator = Evaluator()
        let (doc1, boxID, transformID) = chainDocument(boxSize: Vector3(x: 10, y: 10, z: 10), translateX: 5)

        let result1 = await evaluator.evaluate(doc1)
        let transform1 = try XCTUnwrap(result1.shape(for: transformID))

        // Only the upstream box's own size changes; the transform node's
        // operation is untouched, but it depends on the box's output.
        var doc2 = doc1
        doc2.nodes[boxID]?.operation = .box(origin: .zero, size: Vector3(x: 20, y: 10, z: 10), datum: BuiltInDatum.worldXY)

        let result2 = await evaluator.evaluate(doc2)
        let transform2 = try XCTUnwrap(result2.shape(for: transformID))

        XCTAssertFalse(transform1 === transform2, "the transform's upstream box changed, so it must re-evaluate too")
    }

    func testUnrelatedSiblingIsUnaffected() async throws {
        let evaluator = Evaluator()
        let boxA = Node(operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let boxB = Node(operation: .box(origin: .zero, size: Vector3(x: 5, y: 5, z: 5), datum: BuiltInDatum.worldXY))
        var document = Document()
        document.add(boxA)
        document.add(boxB)

        let result1 = await evaluator.evaluate(document)
        let a1 = try XCTUnwrap(result1.shape(for: boxA.id))

        document.nodes[boxB.id]?.operation = .box(origin: .zero, size: Vector3(x: 6, y: 5, z: 5), datum: BuiltInDatum.worldXY)
        let result2 = await evaluator.evaluate(document)
        let a2 = try XCTUnwrap(result2.shape(for: boxA.id))

        XCTAssertTrue(a1 === a2, "an unrelated sibling's change must not invalidate this node's cache entry")
    }

    // MARK: - Phase 4: extrude/revolve golden shapes

    func testExtrudeOfRectangleSketchMatchesEquivalentBox() async throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 40, height: 30)

        var document = Document()
        let sketchID = SketchID()
        document.sketches[sketchID] = sketch
        let node = Node(operation: .extrude(sketch: sketchID, region: nil, distance: 20, direction: .positive))
        document.add(node)

        let evaluator = Evaluator()
        let shape = try await evaluator.evaluate(document, node: node.id)

        let mesh = try shape.tessellated(deflection: 0.1)
        let boxMesh = try Shape.box(dx: 40, dy: 30, dz: 20).tessellated(deflection: 0.1)
        XCTAssertEqual(mesh.vertexCount, boxMesh.vertexCount)
        XCTAssertEqual(mesh.triangleCount, boxMesh.triangleCount)
        XCTAssertEqual(shape.edgeCount, 12)
    }

    func testExtrudeOfCircleSketchMatchesEquivalentCylinder() async throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let center = sketch.addPoint(.zero)
        sketch.addEntity(.circle(center: center, radius: 5))

        var document = Document()
        let sketchID = SketchID()
        document.sketches[sketchID] = sketch
        let node = Node(operation: .extrude(sketch: sketchID, region: nil, distance: 20, direction: .positive))
        document.add(node)

        let evaluator = Evaluator()
        let shape = try await evaluator.evaluate(document, node: node.id)
        let mesh = try shape.tessellated(deflection: 0.05)

        // A swept-circle-profile extrude and a native BRepPrimAPI_MakeCylinder
        // aren't guaranteed to tessellate to the exact same triangle count
        // (different seam/parametrization) even though they're
        // geometrically equivalent -- compare the bounding box instead.
        var minV = (Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude)
        var maxV = (-Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude)
        for i in stride(from: 0, to: mesh.vertices.count, by: 3) {
            let (x, y, z) = (mesh.vertices[i], mesh.vertices[i + 1], mesh.vertices[i + 2])
            minV = (min(minV.0, x), min(minV.1, y), min(minV.2, z))
            maxV = (max(maxV.0, x), max(maxV.1, y), max(maxV.2, z))
        }
        // Tessellation at deflection 0.05 chords the circle -- inscribed
        // polygon vertices fall slightly inside the true radius, so the
        // accuracy here matches the deflection tolerance, not exact geometry.
        XCTAssertEqual(minV.0, -5, accuracy: 0.05)
        XCTAssertEqual(maxV.0, 5, accuracy: 0.05)
        XCTAssertEqual(minV.1, -5, accuracy: 0.05)
        XCTAssertEqual(maxV.1, 5, accuracy: 0.05)
        XCTAssertEqual(minV.2, 0, accuracy: 1e-3)
        XCTAssertEqual(maxV.2, 20, accuracy: 1e-3)
    }

    func testSymmetricExtrudeCentersOnSketchPlane() async throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 10)

        var document = Document()
        let sketchID = SketchID()
        document.sketches[sketchID] = sketch
        let node = Node(operation: .extrude(sketch: sketchID, region: nil, distance: 20, direction: .symmetric))
        document.add(node)

        let evaluator = Evaluator()
        let shape = try await evaluator.evaluate(document, node: node.id)
        let mesh = try shape.tessellated(deflection: 0.1)

        var minZ = Float.greatestFiniteMagnitude
        var maxZ = -Float.greatestFiniteMagnitude
        for i in stride(from: 0, to: mesh.vertices.count, by: 3) {
            minZ = min(minZ, mesh.vertices[i + 2])
            maxZ = max(maxZ, mesh.vertices[i + 2])
        }
        XCTAssertEqual(minZ, -10, accuracy: 1e-4)
        XCTAssertEqual(maxZ, 10, accuracy: 1e-4)
    }

    func testRevolveOfRectangleSketchProducesValidGeometry() async throws {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        // Offset from the world Y axis, matching the revolve axis below --
        // a ring/torus-like solid of revolution.
        SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 10, y: -5), width: 10, height: 10)

        var document = Document()
        let sketchID = SketchID()
        document.sketches[sketchID] = sketch
        let node = Node(operation: .revolve(
            sketch: sketchID,
            region: nil,
            axis: .explicit(origin: .zero, direction: Vector3(x: 0, y: 1, z: 0)),
            angle: 360
        ))
        document.add(node)

        let evaluator = Evaluator()
        let shape = try await evaluator.evaluate(document, node: node.id)
        let mesh = try shape.tessellated(deflection: 0.2)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
        XCTAssertGreaterThan(mesh.triangleCount, 0)
    }

    func testExtrudeOfUnclosedSketchFails() async {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let p0 = sketch.addPoint(Point2(x: 0, y: 0))
        let p1 = sketch.addPoint(Point2(x: 10, y: 0))
        sketch.addEntity(.line(p1: p0, p2: p1)) // just one open edge, not a loop

        var document = Document()
        let sketchID = SketchID()
        document.sketches[sketchID] = sketch
        let node = Node(operation: .extrude(sketch: sketchID, region: nil, distance: 10, direction: .positive))
        document.add(node)

        let evaluator = Evaluator()
        do {
            _ = try await evaluator.evaluate(document, node: node.id)
            XCTFail("expected evaluation of an open profile to fail")
        } catch {
            // Any EvaluationError is acceptable -- the point is that it
            // fails cleanly rather than producing garbage geometry.
        }
    }

    // MARK: - Phase 5: boolean end-to-end + diagnostics channel

    func testBooleanNodeEvaluatesEndToEndWithNoDiagnostic() async throws {
        // ROADMAP.md Phase 5: boolean is now user-appendable via
        // AppModel.combineWithStagedBody, not just kernel-supported --
        // exercise it through a real Document/Evaluator round-trip, the way
        // the app actually builds one.
        let boxNode = Node(operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let cylinderNode = Node(operation: .cylinder(base: Point3(x: 5, y: 5, z: -5), axis: Vector3(x: 0, y: 0, z: 1), radius: 2, height: 20))
        let booleanNode = Node(operation: .boolean(op: .subtract, target: boxNode.id, tool: cylinderNode.id))

        var document = Document()
        document.add(boxNode, addAsRoot: false)
        document.add(cylinderNode, addAsRoot: false)
        document.add(booleanNode)

        let evaluator = Evaluator()
        let result = await evaluator.evaluate(document)

        let shape = try XCTUnwrap(result.shape(for: booleanNode.id))
        let mesh = try shape.tessellated(deflection: 0.2)
        XCTAssertGreaterThan(mesh.vertexCount, 0)

        // A well-posed boolean shouldn't need a fuzzy retry or trip the
        // tolerance-warning threshold -- no diagnostic at all.
        XCTAssertNil(result.diagnostics[booleanNode.id])
    }

    /// A second evaluation of an unchanged document is all cache hits, and
    /// its result still has every step under each body -- a sketch on the
    /// cylinder under a join reopens against the cylinder (Adam couldn't
    /// reopen one from the Outliner: the cached join left it out).
    func testACachedEvaluationStillHasTheStepsUnderEachBody() async throws {
        var doc = Document()
        let cyl = doc.addBody(.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 5, height: 20))
        let box = doc.addBody(.box(origin: Point3(x: -1, y: -1, z: 19), size: Vector3(x: 2, y: 2, z: 3), datum: BuiltInDatum.worldXY))
        let join = try XCTUnwrap(doc.combine(.union, target: cyl, tool: box))
        let evaluator = Evaluator()
        let first = await evaluator.evaluate(doc)
        XCTAssertNotNil(try? first.shapes[cyl]?.get())
        let second = await evaluator.evaluate(doc)
        XCTAssertNotNil(try? second.shapes[join]?.get())
        XCTAssertNotNil(try? second.shapes[cyl]?.get(), "the cylinder under the cached join")
        XCTAssertNotNil(try? second.shapes[box]?.get(), "and the box joined to it")
    }
}

/// HANDOFF 6.2.9: an extrude's cache key is its own profile, not its whole
/// sketch -- editing one shape of a reopened sketch rebuilt every solid made
/// from it.
final class ProfileHashTests: XCTestCase {
    func testEditingOneShapeKeepsAnotherShapesSolid() async throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let own = SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 0, y: 0), width: 10, height: 10)
        let other = SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 30, y: 0), width: 10, height: 10)
        let textPoint = sketch.addPoint(Point2(x: 0, y: 30))
        sketch.texts[SketchTextID()] = SketchText(string: "Hi", height: 5, placement: .atPoint(textPoint, angle: 0))
        let sid = SketchID()
        var doc = Document()
        doc.sketches[sid] = sketch
        let a = doc.addBody(.extrude(sketch: sid, region: SketchRegionRef(seedPoint: Point2(x: 5, y: 5)), distance: 4, direction: .positive))
        let evaluator = Evaluator()
        let before = try await evaluator.evaluate(doc, node: a)

        // The other rectangle moves, and the text changes: not this solid's profile.
        func corners(_ lines: [SketchEntityID]) -> Set<SketchPointID> {
            Set(lines.flatMap { line -> [SketchPointID] in
                guard case .line(let p, let q)? = sketch.entities[line] else { return [] }
                return [p, q]
            })
        }
        for id in corners(other) { sketch.points[id]?.x += 20 }
        for id in sketch.texts.keys { sketch.texts[id]?.string = "Hello" }
        doc.setSketch(sketch, id: sid)
        let after = try await evaluator.evaluate(doc, node: a)
        XCTAssertTrue(after === before, "the same shape, from the cache")

        // Its own rectangle changing does rebuild it.
        for id in corners(own) { sketch.points[id]?.y += 3 }
        doc.setSketch(sketch, id: sid)
        let rebuilt = try await evaluator.evaluate(doc, node: a)
        XCTAssertFalse(rebuilt === before)
    }
}
