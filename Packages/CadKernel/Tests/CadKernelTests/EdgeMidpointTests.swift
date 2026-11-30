import XCTest
@testable import CadKernel

/// Adam: "say I wanted to pick all top 4 edges -- I cannot." An edge is named
/// in a selection by its polyline's midpoint; that was the middle *vertex*,
/// which for a straight edge drawn as two points is its end corner -- shared
/// by three edges.
final class EdgeMidpointTests: XCTestCase {
    func testAStraightEdgesMidpointIsHalfwayAlong() {
        let line = EdgePolylines.Polyline(points: [0, 0, 0, 10, 0, 0], edgeIndex: 0)
        XCTAssertEqual(line.midpoint.x, 5, accuracy: 1e-6)
        let bent = EdgePolylines.Polyline(points: [0, 0, 0, 4, 0, 0, 4, 6, 0], edgeIndex: 0)
        XCTAssertEqual(bent.midpoint.x, 4, accuracy: 1e-6, "half of 10 along: 4 across, then 1 up")
        XCTAssertEqual(bent.midpoint.y, 1, accuracy: 1e-6)
    }

    /// Every edge of a box (and of a cylinder) is named by a point that leads
    /// back to it, and no two edges share one.
    func testEveryEdgeIsNamedByAPointOnItAlone() throws {
        for shape in [Shape.box(dx: 40, dy: 30, dz: 20), try Shape.cylinder(base: Point3(x: 0, y: 0, z: 0), axis: Vector3(x: 0, y: 0, z: 1), radius: 10, height: 20)] {
            let polylines = try shape.edgePolylines(deflection: 0.1).polylines
            XCTAssertGreaterThanOrEqual(polylines.count, 2) // a cylinder: its two rims (the seam isn't drawn)
            var named: [Int: Point3] = [:]
            for polyline in polylines {
                let p = polyline.midpoint
                XCTAssertEqual(try shape.nearestEdge(to: p), polyline.edgeIndex, "edge \(polyline.edgeIndex)'s midpoint finds it")
                named[polyline.edgeIndex] = p
            }
            let points = Array(named.values)
            for i in points.indices { for j in points.indices where j > i {
                XCTAssertFalse(points[i].isClose(to: points[j]), "two edges named by the same point")
            } }
        }
    }

    /// HANDOFF 6.1.2: a curved edge's name is the same at any mesh density.
    /// The polyline's middle wasn't -- an r=200 circle's moved 0.025 mm
    /// between deflections 0.1 and 0.05, and the selection matches at 1e-4.
    func testAnEdgesExactMiddleDoesNotDependOnTheMesh() throws {
        let cylinder = try Shape.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 200, height: 20)
        var names: [Int: Point3] = [:]
        for deflection in [0.1, 0.05, 0.02] {
            let mesh = try cylinder.copied()
            for polyline in try mesh.edgePolylines(deflection: deflection).polylines {
                let exact = try mesh.edgeMidpoint(at: polyline.edgeIndex)
                if let earlier = names[polyline.edgeIndex] {
                    XCTAssertTrue(exact.isClose(to: earlier, tolerance: 1e-7), "edge \(polyline.edgeIndex) at \(deflection)")
                }
                names[polyline.edgeIndex] = exact
                XCTAssertEqual(try cylinder.nearestEdge(to: exact), polyline.edgeIndex, "its middle finds it")
            }
        }
        // The polyline's own middle does move: what the bug was.
        let coarse = try cylinder.copied().edgePolylines(deflection: 0.1).polylines[0].midpoint
        let fine = try cylinder.copied().edgePolylines(deflection: 0.02).polylines[0].midpoint
        XCTAssertFalse(coarse.isClose(to: fine, tolerance: 1e-4), "the mesh middle depends on the mesh")
    }

    /// A straight edge's middle is halfway between its corners.
    func testAStraightEdgesExactMiddle() throws {
        let box = Shape.box(dx: 40, dy: 30, dz: 20)
        for index in 0..<box.edgeCount {
            let p = try box.edgeMidpoint(at: index)
            let onX = abs(p.x - 20) < 1e-9, onY = abs(p.y - 15) < 1e-9, onZ = abs(p.z - 10) < 1e-9
            XCTAssertEqual([onX, onY, onZ].filter { $0 }.count, 1, "edge \(index) at \(p): halfway along one axis")
        }
    }

    /// HANDOFF 6.1.6: a fillet whose edge has gone says so (it still rounds
    /// the nearest one); a picked edge found where it was doesn't.
    func testAFilletWhoseEdgeHasGoneWarns() async throws {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 40, y: 30, z: 20), datum: BuiltInDatum.worldXY))
        let topFront = Point3(x: 20, y: 0, z: 20)
        let fillet = try XCTUnwrap(doc.appendStep(.fillet(junction: .selection(node: box, filter: .nearPoint(topFront, tolerance: 1)), radius: 2)))
        var result = await Evaluator().evaluate(doc)
        XCTAssertNil(result.diagnostics[fillet], "the edge is where it was")
        doc.replaceOperation(of: box, with: .box(origin: .zero, size: Vector3(x: 40, y: 30, z: 35), datum: BuiltInDatum.worldXY))
        result = await Evaluator().evaluate(doc)
        XCTAssertNoThrow(try result.shapes[fillet]?.get(), "it still rounds the nearest edge")
        XCTAssertNotNil(result.diagnostics[fillet], "and says the edge it was given has moved")
    }
}
