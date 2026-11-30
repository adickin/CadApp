import XCTest
import simd
@testable import CadKernel

/// This is the automated half of Phase 1's validation gate (ROADMAP.md) and
/// a headless rehearsal of the M1 go/no-go question in cad-app-design.md
/// SS15: does BRepFilletAPI survive real use? Runs on macOS, no
/// device/simulator required. Phase 2 extends this to the new bridge
/// surface (cylinder, transform, boolean, edge classification/selection,
/// chamfer) added for the full Operation enum and JunctionRef resolution.
final class KernelBridgeTests: XCTestCase {
    func testBoxFilletExportSTEP() throws {
        let box = Shape.box(dx: 40, dy: 30, dz: 20)
        let filleted = try box.filleted(edges: Array(0..<box.edgeCount), radius: 3)

        let mesh = try filleted.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0, "fillet produced no tessellated geometry")
        XCTAssertGreaterThan(mesh.triangleCount, 0)

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cadkernel-test-\(UUID().uuidString).step")
        defer { try? FileManager.default.removeItem(at: outURL) }

        try filleted.exportSTEP(to: outURL.path)

        let attrs = try FileManager.default.attributesOfItem(atPath: outURL.path)
        let size = attrs[.size] as? Int ?? 0
        XCTAssertGreaterThan(size, 0, "STEP file was written but is empty")
        // A trivially small file (a few hundred bytes) would mean the writer
        // emitted a near-empty product, not real B-rep data.
        XCTAssertGreaterThan(size, 500)
    }

    func testBoxFilletExportSTL() throws {
        let box = Shape.box(dx: 40, dy: 30, dz: 20)
        let filleted = try box.filleted(edges: Array(0..<box.edgeCount), radius: 3)

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cadkernel-test-\(UUID().uuidString).stl")
        defer { try? FileManager.default.removeItem(at: outURL) }

        try filleted.exportSTL(to: outURL.path, deflection: 0.1)

        let attrs = try FileManager.default.attributesOfItem(atPath: outURL.path)
        let size = attrs[.size] as? Int ?? 0
        XCTAssertGreaterThan(size, 0, "STL file was written but is empty")
    }

    func testUnfilletedBoxTessellatesToTwelveTriangles() throws {
        // A box has 6 faces, each tessellated as 2 triangles with no
        // curvature to refine -- a cheap sanity check that face winding /
        // triangulation extraction in KernelBridge.mm isn't silently wrong.
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        let mesh = try box.tessellated(deflection: 0.1)
        XCTAssertEqual(mesh.triangleCount, 12)
        XCTAssertEqual(mesh.vertexCount, 24) // BRepMesh doesn't share verts across faces
    }

    func testExcessiveFilletRadiusFailsCleanly() {
        // cad-app-design.md SS8.1: "radius >= half the shortest adjacent
        // edge" is exactly the heuristic-diagnosis case. This asserts the
        // failure comes back as a KernelError, not a crash or a silently
        // wrong shape -- the load-bearing property for the "never lose the
        // user's work" failure UX built on top of this later.
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        XCTAssertThrowsError(try box.filleted(edges: Array(0..<box.edgeCount), radius: 100)) { error in
            XCTAssertTrue(error is KernelError, "expected KernelError, got \(error)")
        }
    }

    func testBoxHasTwelveEdgesAllConvex() throws {
        // A plain box has no concave edges at all -- a strong, cheap sanity
        // check on k_classify_edge_convexity's sign convention, independent
        // of the fused-boxes fixture in JunctionResolutionTests.
        let box = Shape.box(dx: 10, dy: 20, dz: 30)
        XCTAssertEqual(box.edgeCount, 12)
        let (convex, concave) = try box.classifyEdgeConvexity()
        XCTAssertEqual(Set(convex).count, 12)
        XCTAssertTrue(concave.isEmpty, "a plain box should have no concave edges, got \(concave)")
    }

    func testCylinderTessellates() throws {
        let cylinder = try Shape.cylinder(
            base: Point3(x: 0, y: 0, z: 0),
            axis: Vector3(x: 0, y: 0, z: 1),
            radius: 5,
            height: 20
        )
        let mesh = try cylinder.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
        XCTAssertGreaterThan(mesh.triangleCount, 0)
    }

    func testTransformTranslatesShape() throws {
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        let translation = Matrix4(m: [
            1, 0, 0, 100,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        ])
        let moved = try box.transformed(by: translation)
        let mesh = try moved.tessellated(deflection: 0.1)
        // A rough but cheap check that the shape actually moved: every
        // vertex's x should now be >= 100 (box originally sat at x in [0,10]).
        for i in stride(from: 0, to: mesh.vertices.count, by: 3) {
            XCTAssertGreaterThanOrEqual(mesh.vertices[i], 99.9)
        }
    }

    func testBooleanUnionOfOverlappingBoxesProducesSectionEdges() throws {
        // A "chimney": a narrower post overlapping the top of a wider base.
        // Two boxes with matching cross-sections offset only along one axis
        // (e.g. both 10x10 in Y/Z, shifted in X) degenerate to one plain
        // box after fusing -- no seam survives at all, since the shared
        // faces are coplanar and UnifySameDomain merges them away. This
        // fixture's mismatched footprint is what actually leaves a step.
        let boxA = Shape.box(dx: 10, dy: 10, dz: 10)
        let postPlacement = Matrix4(m: [
            1, 0, 0, 3,
            0, 1, 0, 3,
            0, 0, 1, 8,
            0, 0, 0, 1,
        ])
        let boxB = try Shape.box(dx: 4, dy: 4, dz: 10).transformed(by: postPlacement)

        let (fused, sectionEdges, _) = try Shape.boolean(.union, target: boxA, tool: boxB)
        XCTAssertFalse(sectionEdges.isEmpty, "two overlapping boxes should produce section edges at their seam")
        for index in sectionEdges {
            XCTAssertLessThan(index, fused.edgeCount)
        }

        let mesh = try fused.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
    }

    func testBooleanSubtractDrillsAHole() throws {
        // ROADMAP.md Phase 5: subtract is now user-appendable (a cylinder
        // "hole" tool body combined via AppModel.combineWithStagedBody).
        // A cylinder through-drilled along Z should reduce the box to a
        // solid with a hole, but never to nothing.
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        let drill = try Shape.cylinder(base: Point3(x: 5, y: 5, z: -5), axis: Vector3(x: 0, y: 0, z: 1), radius: 2, height: 20)

        let (result, _, fuzzyValueUsed) = try Shape.boolean(.subtract, target: box, tool: drill)
        XCTAssertEqual(fuzzyValueUsed, 0)

        let mesh = try result.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
        // A full through-hole leaves more edges than a plain box's 12 --
        // the drilled bore adds its own circular edges top and bottom.
        XCTAssertGreaterThan(result.edgeCount, 12)
    }

    func testBooleanIntersectKeepsOnlyTheOverlap() throws {
        let boxA = Shape.box(dx: 10, dy: 10, dz: 10)
        let boxB = try Shape.box(dx: 10, dy: 10, dz: 10).transformed(by: Matrix4(m: [
            1, 0, 0, 5,
            0, 1, 0, 5,
            0, 0, 1, 5,
            0, 0, 0, 1,
        ]))

        let (result, _, _) = try Shape.boolean(.intersect, target: boxA, tool: boxB)
        let mesh = try result.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)

        // The overlap of two 10mm cubes offset by 5mm on every axis is a
        // 5x5x5 cube -- bounding box should reflect that, not either
        // original 10mm cube.
        let xValues = stride(from: 0, to: mesh.vertices.count, by: 3).map { mesh.vertices[$0] }
        XCTAssertEqual(xValues.max() ?? 0, 10, accuracy: 0.01)
        XCTAssertEqual(xValues.min() ?? 0, 5, accuracy: 0.01)
    }

    func testChamferSucceedsOnBoxEdges() throws {
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        let chamfered = try box.chamfered(edges: Array(0..<box.edgeCount), distance: 1, angle: nil)
        let mesh = try chamfered.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
    }

    func testBoxTessellationHasSixDistinctFaceIds() throws {
        // Phase 3 (ROADMAP.md): per-vertex faceIds back the renderer's
        // ID-buffer picking. A box has 6 faces, each a self-contained run
        // of vertices since OCCT never shares triangulation nodes across
        // faces -- so this also doubles as a sanity check that faceIds
        // stays parallel to vertices.
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        let mesh = try box.tessellated(deflection: 0.1)
        XCTAssertEqual(mesh.faceIds.count, mesh.vertexCount)
        XCTAssertEqual(Set(mesh.faceIds).count, 6)
        // Every triangle's 3 vertices must carry the same face id.
        for t in stride(from: 0, to: mesh.indices.count, by: 3) {
            let ids = (0..<3).map { mesh.faceIds[Int(mesh.indices[t + $0])] }
            XCTAssertEqual(Set(ids).count, 1, "a triangle's vertices should all share one face id")
        }
    }

    func testBoxEdgePolylinesCoverAllTwelveEdgesWithTwoPointsEach() throws {
        // A box's edges are straight lines -- BRep_Tool::PolygonOnTriangulation
        // pulls exactly the 2 endpoints for a straight edge with no
        // curvature to refine.
        let box = Shape.box(dx: 10, dy: 20, dz: 30)
        let polylines = try box.edgePolylines(deflection: 0.1)
        XCTAssertEqual(polylines.polylines.count, 12)
        XCTAssertEqual(Set(polylines.polylines.map(\.edgeIndex)).count, 12)
        for polyline in polylines.polylines {
            XCTAssertEqual(polyline.pointCount, 2, "a box edge should pull a straight 2-point polyline")
            XCTAssertLessThan(polyline.edgeIndex, box.edgeCount)
        }
    }

    func testCylinderEdgePolylinesStayCurved() throws {
        // Unlike a box, a cylinder's two circular cap edges should pull a
        // polyline with several points (curvature refinement), not a
        // straight 2-point line -- this is SS6.1's "curves stay smooth"
        // requirement, exercised headlessly.
        let cylinder = try Shape.cylinder(
            base: Point3(x: 0, y: 0, z: 0),
            axis: Vector3(x: 0, y: 0, z: 1),
            radius: 5,
            height: 20
        )
        let polylines = try cylinder.edgePolylines(deflection: 0.05)
        XCTAssertFalse(polylines.polylines.isEmpty)
        XCTAssertTrue(
            polylines.polylines.contains { $0.pointCount > 4 },
            "expected at least one curved (many-point) polyline among the cylinder's edges"
        )
    }

    // MARK: - Phase 4: profile -> face -> extrude/revolve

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

    func testRectangleProfileExtrudeMatchesEquivalentBox() throws {
        let profile: [ProfileSegment] = [
            .line(p1: Point2(x: 0, y: 0), p2: Point2(x: 40, y: 0)),
            .line(p1: Point2(x: 40, y: 0), p2: Point2(x: 40, y: 30)),
            .line(p1: Point2(x: 40, y: 30), p2: Point2(x: 0, y: 30)),
            .line(p1: Point2(x: 0, y: 30), p2: Point2(x: 0, y: 0)),
        ]
        let face = try Shape.face(fromProfile: profile)
        let extruded = try face.extruded(by: Vector3(x: 0, y: 0, z: 20))

        XCTAssertEqual(extruded.edgeCount, 12, "a rectangle extrusion should have the same edge topology as a box")

        let mesh = try extruded.tessellated(deflection: 0.1)
        let box = boundingBox(of: mesh)
        XCTAssertEqual(box.min.0, 0, accuracy: 1e-4)
        XCTAssertEqual(box.min.1, 0, accuracy: 1e-4)
        XCTAssertEqual(box.min.2, 0, accuracy: 1e-4)
        XCTAssertEqual(box.max.0, 40, accuracy: 1e-4)
        XCTAssertEqual(box.max.1, 30, accuracy: 1e-4)
        XCTAssertEqual(box.max.2, 20, accuracy: 1e-4)
    }

    func testCircleProfileExtrudeMatchesEquivalentCylinder() throws {
        let face = try Shape.face(fromProfile: [.circle(center: .zero, radius: 5)])
        let extruded = try face.extruded(by: Vector3(x: 0, y: 0, z: 20))

        let cylinder = try Shape.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 5, height: 20)

        let extrudedBox = boundingBox(of: try extruded.tessellated(deflection: 0.05))
        let cylinderBox = boundingBox(of: try cylinder.tessellated(deflection: 0.05))
        XCTAssertEqual(extrudedBox.min.0, cylinderBox.min.0, accuracy: 1e-3)
        XCTAssertEqual(extrudedBox.max.0, cylinderBox.max.0, accuracy: 1e-3)
        XCTAssertEqual(extrudedBox.min.1, cylinderBox.min.1, accuracy: 1e-3)
        XCTAssertEqual(extrudedBox.max.1, cylinderBox.max.1, accuracy: 1e-3)
        XCTAssertEqual(extrudedBox.max.2, cylinderBox.max.2, accuracy: 1e-3)
    }

    func testArcProfileExtrudeSucceeds() throws {
        // A half-disc: one straight diameter edge plus one semicircular arc.
        let profile: [ProfileSegment] = [
            .line(p1: Point2(x: -5, y: 0), p2: Point2(x: 5, y: 0)),
            .arc(center: .zero, radius: 5, startAngle: 0, endAngle: .pi),
        ]
        let face = try Shape.face(fromProfile: profile)
        let extruded = try face.extruded(by: Vector3(x: 0, y: 0, z: 10))
        let mesh = try extruded.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
        XCTAssertGreaterThan(mesh.triangleCount, 0)
    }

    func testOpenProfileFailsToBecomeAFace() {
        // Three of the four sides of a rectangle -- not closed.
        let profile: [ProfileSegment] = [
            .line(p1: Point2(x: 0, y: 0), p2: Point2(x: 40, y: 0)),
            .line(p1: Point2(x: 40, y: 0), p2: Point2(x: 40, y: 30)),
            .line(p1: Point2(x: 40, y: 30), p2: Point2(x: 0, y: 30)),
        ]
        XCTAssertThrowsError(try Shape.face(fromProfile: profile))
    }

    func testRectangleProfileRevolveProducesValidGeometry() throws {
        // A rectangle offset from the Z axis, revolved 360deg -- a torus-
        // like solid (SS9's "dumb solid" case, exercised structurally).
        let profile: [ProfileSegment] = [
            .line(p1: Point2(x: 10, y: -5), p2: Point2(x: 20, y: -5)),
            .line(p1: Point2(x: 20, y: -5), p2: Point2(x: 20, y: 5)),
            .line(p1: Point2(x: 20, y: 5), p2: Point2(x: 10, y: 5)),
            .line(p1: Point2(x: 10, y: 5), p2: Point2(x: 10, y: -5)),
        ]
        let face = try Shape.face(fromProfile: profile)
        let revolved = try face.revolved(
            axisOrigin: .zero, axisDirection: Vector3(x: 0, y: 1, z: 0), angleDegrees: 360
        )
        let mesh = try revolved.tessellated(deflection: 0.2)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
        XCTAssertGreaterThan(mesh.triangleCount, 0)
    }

    // MARK: - Phase 5: failure UX (cad-app-design.md SS8)

    func testOversizedFilletRadiusMentionsRadiusHeuristic() {
        // A single edge of a 10mm box filleted at r=100 -- textbook
        // "radius >= half the shortest adjacent edge."
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        XCTAssertThrowsError(try box.filleted(edges: [0], radius: 100)) { error in
            let message = "\(error)"
            XCTAssertTrue(message.contains("radius may be too large"), "got: \(message)")
        }
    }

    func testCornerBlendFilletMentionsConvergingEdgesHeuristic() {
        // All 12 edges of a box filleted at r=6 (> half the 10mm edge
        // length) -- every vertex has all 3 of its edges requested, so this
        // should trip both heuristics at once.
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        XCTAssertThrowsError(try box.filleted(edges: Array(0..<12), radius: 6)) { error in
            let message = "\(error)"
            XCTAssertTrue(message.contains("corner blends"), "got: \(message)")
        }
    }

    func testBooleanFuzzyRetryLadderOrderAndDefault() throws {
        // cad-app-design.md SS8.1: "retry with SetFuzzyValue() escalating
        // through 1e-6 -> 1e-5 -> 1e-4." A real IsDone()==false boolean
        // failure needing the ladder to actually engage wasn't reproducible
        // with simple primitive geometry against this OCCT build (booleans
        // between boxes/cylinders proved robust even at near-zero
        // gaps/overlaps) -- exercising the ladder actually kicking in is
        // left to manual on-device modeling, same as every other "feel,
        // not correctness" gap this roadmap has flagged. This asserts the
        // two properties that *are* mechanically testable: the escalation
        // order itself, and that a normal (well-posed) boolean doesn't pay
        // for any retries it doesn't need.
        XCTAssertEqual(Shape.fuzzyRetryLadder, [0, 1e-6, 1e-5, 1e-4])

        let boxA = Shape.box(dx: 10, dy: 10, dz: 10)
        let boxB = try Shape.box(dx: 4, dy: 4, dz: 4).transformed(by: Matrix4(m: [
            1, 0, 0, 3,
            0, 1, 0, 3,
            0, 0, 1, 3,
            0, 0, 0, 1,
        ]))
        let (_, _, fuzzyValueUsed) = try Shape.boolean(.union, target: boxA, tool: boxB)
        XCTAssertEqual(fuzzyValueUsed, 0)
    }

    func testMaxToleranceAndFixShapeRoundTrip() throws {
        // cad-app-design.md SS8.2: tolerance tracking + opportunistic fix.
        // A plain box has no accumulated tolerance to speak of; this checks
        // the API round-trips (non-negative reading, `fixed()` returns a
        // still-valid, still-tessellatable shape) rather than asserting a
        // specific numeric inflation, which needs a much longer operation
        // chain to occur at all.
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        XCTAssertGreaterThanOrEqual(box.maxTolerance, 0)

        let filleted = try box.filleted(edges: Array(0..<12), radius: 1)
        let fixed = try filleted.fixed()
        XCTAssertGreaterThanOrEqual(fixed.maxTolerance, 0)
        let mesh = try fixed.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
    }
}

/// HANDOFF 6.4.1: the topology cache and the faster lookups built on it
/// answer as the per-call scans did.
final class TopologyCacheTests: XCTestCase {
    /// A chimney on a block (the fixture `JunctionResolutionTests` uses):
    /// the post's four edges where it meets the block's top are the only
    /// concave ones; every other edge is convex.
    func testConvexityOfAChimney() throws {
        let block = Shape.box(dx: 10, dy: 10, dz: 10)
        let post = try Shape.box(dx: 4, dy: 4, dz: 10).transformed(by: Matrix4(m: [1, 0, 0, 3, 0, 1, 0, 3, 0, 0, 1, 8, 0, 0, 0, 1]))
        let (fused, _, _) = try Shape.boolean(.union, target: block, tool: post)
        let (convex, concave) = try fused.classifyEdgeConvexity()
        XCTAssertEqual(concave.count, 4, "the post meets the top in four concave edges")
        XCTAssertEqual(convex.count + concave.count, fused.edgeCount, "every edge is one or the other")
        for index in concave {
            XCTAssertEqual(try fused.edgeMidpoint(at: index).z, 10, accuracy: 1e-6, "on the block's top")
        }
    }

    /// The nearest edge, found with box pruning, is the nearest by brute
    /// force over finely meshed edges, wherever it's clear which that is.
    func testNearestEdgeMatchesBruteForce() throws {
        let block = Shape.box(dx: 40, dy: 30, dz: 20)
        let hole = try Shape.cylinder(base: Point3(x: 20, y: 15, z: -1), axis: Vector3(x: 0, y: 0, z: 1), radius: 6, height: 22)
        let (body, _, _) = try Shape.boolean(.subtract, target: block, tool: hole)
        let filleted = try body.filleted(edges: [try body.nearestEdge(to: Point3(x: 20, y: 0, z: 20))], radius: 2)
        let polylines = try filleted.copied().edgePolylines(deflection: 0.005).polylines
        func meshDistance(_ p: Point3, _ polyline: EdgePolylines.Polyline) -> Double {
            func v(_ i: Int) -> SIMD3<Double> {
                SIMD3(Double(polyline.points[i * 3]), Double(polyline.points[i * 3 + 1]), Double(polyline.points[i * 3 + 2]))
            }
            let q = SIMD3(p.x, p.y, p.z)
            guard polyline.pointCount > 1 else { return polyline.pointCount == 1 ? simd_distance(q, v(0)) : .infinity }
            return (0..<(polyline.pointCount - 1)).map { i in
                let a = v(i), ab = v(i + 1) - a
                let t = max(0, min(1, simd_dot(q - a, ab) / max(simd_dot(ab, ab), 1e-18)))
                return simd_distance(q, a + ab * t)
            }.min()!
        }
        var generator = SystemRandomNumberGenerator()
        var checked = 0
        for _ in 0..<200 {
            let p = Point3(x: Double.random(in: -5...45, using: &generator), y: Double.random(in: -5...35, using: &generator),
                           z: Double.random(in: -5...25, using: &generator))
            let ranked = polylines.map { (index: $0.edgeIndex, d: meshDistance(p, $0)) }.sorted { $0.d < $1.d }
            guard ranked.count >= 2, ranked[1].d - ranked[0].d > 0.05 else { continue } // too close to call on a mesh
            let found = try filleted.nearestEdgeAndDistance(to: p)
            // A seam (the hole's) isn't drawn, so the mesh can't see it --
            // but it's an edge, and may be the nearest (it always counted).
            if !polylines.contains(where: { $0.edgeIndex == found.index }) {
                XCTAssertLessThan(found.distance, ranked[0].d, "a seam nearer than any drawn edge, at \(p)")
                continue
            }
            XCTAssertEqual(found.index, ranked[0].index, "nearest edge to \(p)")
            XCTAssertEqual(found.distance, ranked[0].d, accuracy: 0.02, "and how far")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 80)
    }
}

/// HANDOFF 6.4.8: STEP export writes named, coloured parts, as AP242.
final class STEPPartsExportTests: XCTestCase {
    func testEachBodyIsANamedColouredPart() throws {
        let a = Shape.box(dx: 10, dy: 10, dz: 10)
        let b = try Shape.box(dx: 5, dy: 5, dz: 5).transformed(by: Matrix4(m: [1, 0, 0, 20, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("parts-\(UUID().uuidString).step")
        defer { try? FileManager.default.removeItem(at: url) }
        try Shape.exportSTEP(parts: [(a, "Body 1"), (b, "Bracket ü")], colour: (0.72, 0.74, 0.78), to: url.path)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("AP242"), "written as AP242")
        XCTAssertTrue(text.contains("'Body 1'"), "the first part is named")
        XCTAssertTrue(text.contains("Bracket"), "and the second")
        XCTAssertTrue(text.contains("COLOUR_RGB"), "with a colour")
        XCTAssertEqual(text.components(separatedBy: "MANIFOLD_SOLID_BREP").count - 1, 2, "two solids")
    }
}
