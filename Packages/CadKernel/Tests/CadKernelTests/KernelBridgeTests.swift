import XCTest
@testable import CadKernel

/// This is the automated half of Phase 1's validation gate (ROADMAP.md) and
/// a headless rehearsal of the M1 go/no-go question in cad-app-design.md
/// SS15: does BRepFilletAPI survive real use? Runs on macOS, no
/// device/simulator required.
final class KernelBridgeTests: XCTestCase {
    func testBoxFilletExportSTEP() throws {
        let box = Shape.box(dx: 40, dy: 30, dz: 20)
        let filleted = try box.filletingAllEdges(radius: 3)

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
        let filleted = try box.filletingAllEdges(radius: 3)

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
        XCTAssertThrowsError(try box.filletingAllEdges(radius: 100)) { error in
            XCTAssertTrue(error is KernelError, "expected KernelError, got \(error)")
        }
    }
}
