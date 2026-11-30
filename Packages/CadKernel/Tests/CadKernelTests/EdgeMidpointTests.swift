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
}
