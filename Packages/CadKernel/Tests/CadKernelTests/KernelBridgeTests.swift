import XCTest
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

        let (fused, sectionEdges) = try Shape.boolean(.union, target: boxA, tool: boxB)
        XCTAssertFalse(sectionEdges.isEmpty, "two overlapping boxes should produce section edges at their seam")
        for index in sectionEdges {
            XCTAssertLessThan(index, fused.edgeCount)
        }

        let mesh = try fused.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
    }

    func testChamferSucceedsOnBoxEdges() throws {
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        let chamfered = try box.chamfered(edges: Array(0..<box.edgeCount), distance: 1, angle: nil)
        let mesh = try chamfered.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
    }
}
