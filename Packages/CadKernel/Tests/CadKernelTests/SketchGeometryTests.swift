import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U9: arcs, intersections and offsets for the new sketch tools.
final class SketchGeometryTests: XCTestCase {
    private func p(_ x: Double, _ y: Double) -> Point2 { Point2(x: x, y: y) }
    private func close(_ a: Point2, _ b: Point2, _ tol: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: tol, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: tol, file: file, line: line)
    }

    // MARK: Arcs

    func testCircleThroughThreePoints() throws {
        let (c, r) = try XCTUnwrap(SketchGeometry.circle(through: p(10, 0), p(0, 10), p(-10, 0)))
        close(c, p(0, 0))
        XCTAssertEqual(r, 10, accuracy: 1e-12)
        XCTAssertNil(SketchGeometry.circle(through: p(0, 0), p(1, 1), p(2, 2)), "collinear")
    }

    func testThreePointArcRunningAnticlockwise() throws {
        let arc = try XCTUnwrap(SketchGeometry.arc(start: p(10, 0), through: p(0, 10), end: p(-10, 0)))
        XCTAssertFalse(arc.reversed)
        XCTAssertEqual(arc.startAngle, 0, accuracy: 1e-12)
        XCTAssertEqual(arc.endAngle, .pi, accuracy: 1e-12)
    }

    func testThreePointArcRunningClockwiseIsStoredTheOtherWay() throws {
        // Over the bottom: start (10,0), through (0,-10), end (-10,0).
        let arc = try XCTUnwrap(SketchGeometry.arc(start: p(10, 0), through: p(0, -10), end: p(-10, 0)))
        XCTAssertTrue(arc.reversed)
        XCTAssertEqual(SketchGeometry.ccwSweep(from: arc.startAngle, to: arc.endAngle), .pi, accuracy: 1e-9)
        // The stored CCW span (from end to start) passes through the bottom.
        XCTAssertTrue(SketchGeometry.onArc(-.pi / 2, start: arc.startAngle, end: arc.endAngle))
    }

    func testCentreStartEndArc() throws {
        let arc = try XCTUnwrap(SketchGeometry.arc(center: p(0, 0), start: p(5, 0), towards: p(0, 20)))
        XCTAssertEqual(arc.radius, 5, accuracy: 1e-12)
        XCTAssertEqual(arc.endAngle, .pi / 2, accuracy: 1e-12)
    }

    // MARK: Intersections

    func testSegmentsCrossOnlyWithinTheirEnds() {
        let x = SketchGeometry.intersections(.segment(p(0, 0), p(10, 10)), .segment(p(0, 10), p(10, 0)))
        XCTAssertEqual(x.count, 1)
        close(x[0], p(5, 5))
        XCTAssertTrue(SketchGeometry.intersections(.segment(p(0, 0), p(1, 1)), .segment(p(0, 10), p(10, 0))).isEmpty)
    }

    func testSegmentThroughACircle() {
        let x = SketchGeometry.intersections(.segment(p(-20, 0), p(20, 0)), .circle(center: p(0, 0), radius: 5))
        XCTAssertEqual(x.count, 2)
        XCTAssertEqual(Set(x.map { $0.x.rounded() }), [-5, 5])
    }

    func testArcSpanFiltersCrossings() {
        // Only the upper half: a horizontal line at y = 3 crosses it twice, y = -3 not at all.
        let upper = SketchGeometry.Curve.arc(center: p(0, 0), radius: 5, start: 0, end: .pi)
        XCTAssertEqual(SketchGeometry.intersections(.segment(p(-9, 3), p(9, 3)), upper).count, 2)
        XCTAssertEqual(SketchGeometry.intersections(.segment(p(-9, -3), p(9, -3)), upper).count, 0)
    }

    func testTwoCircles() {
        let x = SketchGeometry.intersections(.circle(center: p(0, 0), radius: 5), .circle(center: p(8, 0), radius: 5))
        XCTAssertEqual(x.count, 2)
        for q in x { XCTAssertEqual(q.x, 4, accuracy: 1e-9) }
        XCTAssertTrue(SketchGeometry.intersections(.circle(center: p(0, 0), radius: 1), .circle(center: p(8, 0), radius: 1)).isEmpty)
    }

    // MARK: Offset

    private var square: [SketchGeometry.Piece] {
        [.line(from: p(0, 0), to: p(10, 0)), .line(from: p(10, 0), to: p(10, 10)),
         .line(from: p(10, 10), to: p(0, 10)), .line(from: p(0, 10), to: p(0, 0))]
    }

    func testClosedSquareOffsetsOutward() throws {
        let out = try SketchGeometry.offset(square, by: 2)
        XCTAssertEqual(out.count, 4)
        close(out[0].start, p(-2, -2))
        close(out[0].end, p(12, -2))
        close(out[2].end, p(-2, 12))
        close(out.last!.end, out.first!.start)
    }

    func testOutwardDoesntDependOnWhichWayTheLoopRuns() throws {
        let reversed: [SketchGeometry.Piece] = square.reversed().map {
            guard case .line(let a, let b) = $0 else { fatalError() }
            return .line(from: b, to: a)
        }
        let out = try SketchGeometry.offset(reversed, by: 2)
        let xs = out.flatMap { [$0.start.x, $0.end.x] }
        XCTAssertEqual(xs.min()!, -2, accuracy: 1e-9)
        XCTAssertEqual(xs.max()!, 12, accuracy: 1e-9)
    }

    func testInwardIsNegative() throws {
        let out = try SketchGeometry.offset(square, by: -3)
        close(out[0].start, p(3, 3))
        close(out[1].end, p(7, 7))
    }

    func testOpenChainGoesLeftOfTravel() throws {
        let out = try SketchGeometry.offset([.line(from: p(0, 0), to: p(10, 0)), .line(from: p(10, 0), to: p(10, 10))], by: 1)
        close(out[0].start, p(0, 1))
        close(out[0].end, p(9, 1))
        close(out[1].end, p(9, 10))
    }

    func testCircleOffset() throws {
        XCTAssertEqual(try SketchGeometry.offset([.circle(center: p(1, 1), radius: 4)], by: 1.5),
                       [.circle(center: p(1, 1), radius: 5.5)])
        XCTAssertThrowsError(try SketchGeometry.offset([.circle(center: p(1, 1), radius: 4)], by: -4))
    }

    /// A slot: two lines joined by tangent half circles. Offsetting keeps the
    /// pieces tangent, so the joints need no trimming, and arcs grow outward.
    func testSlotStaysTangent() throws {
        let slot: [SketchGeometry.Piece] = [
            .line(from: p(0, 0), to: p(20, 0)),
            .arc(center: p(20, 5), radius: 5, from: p(20, 0), to: p(20, 10), ccw: true),
            .line(from: p(20, 10), to: p(0, 10)),
            .arc(center: p(0, 5), radius: 5, from: p(0, 10), to: p(0, 0), ccw: true),
        ]
        let out = try SketchGeometry.offset(slot, by: 2)
        guard case .arc(_, let r, let a, let b, _) = out[1] else { return XCTFail() }
        XCTAssertEqual(r, 7, accuracy: 1e-9)
        close(a, p(20, -2))
        close(b, p(20, 12))
        close(out[0].start, p(0, -2))
        let inward = try SketchGeometry.offset(slot, by: -2)
        guard case .arc(_, let ri, _, _, _) = inward[3] else { return XCTFail() }
        XCTAssertEqual(ri, 3, accuracy: 1e-9)
        XCTAssertThrowsError(try SketchGeometry.offset(slot, by: -6), "the ends would turn inside out")
    }

    /// A line meeting an arc at a corner (not tangent) is re-joined where the
    /// offset line crosses the offset arc.
    func testLineArcCornerIsRejoined() throws {
        // Quarter-disc: (0,0)->(10,0), arc to (0,10), back down.
        let piece: [SketchGeometry.Piece] = [
            .line(from: p(0, 0), to: p(10, 0)),
            .arc(center: p(0, 0), radius: 10, from: p(10, 0), to: p(0, 10), ccw: true),
            .line(from: p(0, 10), to: p(0, 0)),
        ]
        let out = try SketchGeometry.offset(piece, by: -1)
        // The bottom line moved up to y = 1; it now meets the radius-9 arc at x = sqrt(80).
        close(out[0].end, p(80.0.squareRoot(), 1), 1e-9)
        close(out[0].start, p(1, 1))
    }
}

final class ConvexHullTests: XCTestCase {
    func testHullOfASquareWithPointsInside() {
        let square = [Point2(x: 0, y: 0), Point2(x: 2, y: 0), Point2(x: 2, y: 2), Point2(x: 0, y: 2)]
        let inside = [Point2(x: 1, y: 1), Point2(x: 0.5, y: 1.5), Point2(x: 1, y: 0)] // the last on an edge
        let hull = SketchGeometry.convexHull(inside + square + square)
        XCTAssertEqual(Set(hull), Set(square))
        XCTAssertEqual(hull.count, 4)
    }

    /// The farthest point from anywhere is on the hull (why the extrude
    /// arrow's clearance needs only the hull).
    func testFarthestPointIsOnTheHull() {
        let points = (0..<400).map { i -> Point2 in
            let t = Double(i) * 0.37, r = 1 + Double(i % 7)
            return Point2(x: r * cos(t), y: r * sin(t) * 0.5)
        }
        let hull = SketchGeometry.convexHull(points)
        let from = Point2(x: 0.3, y: -0.2)
        XCTAssertEqual(hull.map { $0.distance(to: from) }.max()!, points.map { $0.distance(to: from) }.max()!, accuracy: 1e-12)
    }
}
