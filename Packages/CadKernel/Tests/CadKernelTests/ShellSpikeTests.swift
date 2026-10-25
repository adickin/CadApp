import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U11 spike: is BRepOffsetAPI_MakeThickSolid (shell) and
/// BRepOffset_MakeSimpleOffset (offset a face) good enough to ship?
final class ShellSpikeTests: XCTestCase {
    private func topFace(_ s: Shape, z: Double) throws -> Int {
        try s.planarFace(nearestTo: Point3(x: 5, y: 5, z: z), facing: Vector3(x: 0, y: 0, z: 1)).faceIndex
    }

    func testShellABoxOpenAtTheTop() throws {
        let box = Shape.box(dx: 20, dy: 20, dz: 10)
        let shelled = try box.shelled(openFaces: [try topFace(box, z: 10)], thickness: 1)
        XCTAssertEqual(shelled.volume, 4000 - 18 * 18 * 9, accuracy: 1e-3)
    }

    /// Measured: a closed shell came back as the cavity alone (volume 2592,
    /// 18x18x8), not the walls -- so it's refused.
    func testAClosedShellIsRefused() {
        XCTAssertThrowsError(try Shape.box(dx: 20, dy: 20, dz: 10).shelled(openFaces: [], thickness: 1))
    }

    func testShellACylinderOpenAtTheTop() throws {
        let cyl = try Shape.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 10, height: 20)
        let top = try cyl.planarFace(nearestTo: Point3(x: 0, y: 0, z: 20), facing: Vector3(x: 0, y: 0, z: 1)).faceIndex
        let shelled = try cyl.shelled(openFaces: [top], thickness: 2)
        XCTAssertEqual(shelled.volume, .pi * (100 * 20 - 64 * 18), accuracy: 1e-2)
    }

    /// The spike's negative result: no MakeThickSolid mode hollows a box whose
    /// edges are filleted -- intersection joins left it solid, arc joins gave
    /// an invalid solid, and ShapeFix "repairs" came back with ~1mm
    /// tolerances poking outside the body. Refused with a clear error rather
    /// than returning any of those.
    func testShellingAFilletedBoxIsRefusedNotWrong() throws {
        let box = Shape.box(dx: 20, dy: 20, dz: 10)
        let filleted = try box.filleted(edges: Array(0..<box.edgeCount), radius: 2)
        let top = try filleted.planarFace(nearestTo: Point3(x: 10, y: 10, z: 10), facing: Vector3(x: 0, y: 0, z: 1)).faceIndex
        XCTAssertThrowsError(try filleted.shelled(openFaces: [top], thickness: 1))
    }

    /// The order that works: shell first, then round the outside edges.
    func testShellThenFillet() throws {
        let box = Shape.box(dx: 20, dy: 20, dz: 10)
        let shelled = try box.shelled(openFaces: [try topFace(box, z: 10)], thickness: 1)
        let vertical = try shelled.edges(parallelTo: Vector3(x: 0, y: 0, z: 1))
        let outer = try vertical.filter { i in
            // The outer corners are the ones at the box's corners.
            let p = try [Point3(x: 0, y: 0, z: 5), Point3(x: 20, y: 0, z: 5), Point3(x: 20, y: 20, z: 5), Point3(x: 0, y: 20, z: 5)]
                .map { try shelled.nearestEdge(to: $0) }
            return p.contains(i)
        }
        XCTAssertEqual(outer.count, 4)
        let rounded = try shelled.filleted(edges: outer, radius: 2)
        XCTAssertLessThan(rounded.volume, shelled.volume)
        XCTAssertEqual(rounded.volume, shelled.volume - 4 * (4 - .pi) * 10, accuracy: 1e-3, "four r=2 corners, 10 tall")
    }

    func testTooThickAShellFailsCleanly() throws {
        let box = Shape.box(dx: 20, dy: 20, dz: 10)
        XCTAssertThrowsError(try box.shelled(openFaces: [try topFace(box, z: 10)], thickness: 11))
    }

    func testThickenAFlatFaceMatchesPushPull() throws {
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        let slab = try box.thickenedFace(at: try topFace(box, z: 10), distance: 3)
        XCTAssertEqual(slab.volume, 300, accuracy: 1e-6)
    }

    /// A hole's wall offset outward (into the material) makes the hole bigger.
    func testThickenAHoleWall() throws {
        let box = Shape.box(dx: 20, dy: 20, dz: 10)
        let pin = try Shape.cylinder(base: Point3(x: 10, y: 10, z: 0), axis: Vector3(x: 0, y: 0, z: 1), radius: 3, height: 10)
        let holed = try Shape.boolean(.subtract, target: box, tool: pin).shape
        var wall: Int?
        for i in 0..<holed.faceCount where (try? holed.planarFace(at: i)) == nil { wall = i }
        let ring = try holed.thickenedFace(at: try XCTUnwrap(wall), distance: -1)
        XCTAssertEqual(ring.volume, .pi * (16 - 9) * 10, accuracy: 1e-2, "between radius 3 and 4")
        let bigger = try Shape.boolean(.subtract, target: holed, tool: ring).shape
        XCTAssertEqual(bigger.volume, 4000 - .pi * 16 * 10, accuracy: 1e-2)
    }
}
