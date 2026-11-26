import XCTest
@testable import CadKernel

/// ROADMAP.md U13 round 4: centring a shape on a point.
final class SketchCentringTests: XCTestCase {
    /// A rectangle drawn off to one side, centred on a fixed point (the
    /// cylinder's projected centre): its middle lands there, and it stays
    /// a rectangle of the same size.
    func testARectangleCentresOnAPoint() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let c = sketch.addPoint(Point2(x: 0, y: 0))
        _ = sketch.addConstraint(.fixed(c))
        let corners = [Point2(x: 10, y: 5), Point2(x: 30, y: 5), Point2(x: 30, y: 15), Point2(x: 10, y: 15)].map { sketch.addPoint($0) }
        var lines: [SketchEntityID] = []
        for i in 0..<4 { lines.append(sketch.addEntity(.line(p1: corners[i], p2: corners[(i + 1) % 4]))) }
        _ = sketch.addConstraint(.horizontal(lines[0])); _ = sketch.addConstraint(.horizontal(lines[2]))
        _ = sketch.addConstraint(.vertical(lines[1])); _ = sketch.addConstraint(.vertical(lines[3]))
        _ = sketch.addConstraint(.distance(.point(corners[0]), .point(corners[1]), 20))
        _ = sketch.addConstraint(.distance(.point(corners[1]), .point(corners[2]), 10))

        let before = try SketchSolver.solve(sketch)
        let constraint = try XCTUnwrap(SketchCentring.constraint(centring: Set(lines), on: .point(c), in: sketch, solved: before))
        guard case .symmetric = constraint else { return XCTFail("a diagonal held symmetric") }
        _ = sketch.addConstraint(constraint)
        let solved = try SketchSolver.solve(sketch)
        let pts = corners.compactMap { solved.points[$0] }
        let mid = Point2(x: pts.map(\.x).reduce(0, +) / 4, y: pts.map(\.y).reduce(0, +) / 4)
        XCTAssertEqual(mid.x, 0, accuracy: 1e-6)
        XCTAssertEqual(mid.y, 0, accuracy: 1e-6)
        XCTAssertEqual(pts[0].distance(to: pts[1]), 20, accuracy: 1e-6, "same size")
        XCTAssertEqual(pts[1].distance(to: pts[2]), 10, accuracy: 1e-6)
    }

    func testCirclesLinesAndOddShapes() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let target = sketch.addPoint(Point2(x: 5, y: 5))
        let cc = sketch.addPoint(Point2(x: 0, y: 0))
        let circle = sketch.addEntity(.circle(center: cc, radius: 3))
        let a = sketch.addPoint(Point2(x: 0, y: 10)), b = sketch.addPoint(Point2(x: 4, y: 10)), d = sketch.addPoint(Point2(x: 2, y: 14))
        let line = sketch.addEntity(.line(p1: a, p2: b))
        let tri = [line, sketch.addEntity(.line(p1: b, p2: d)), sketch.addEntity(.line(p1: d, p2: a))]
        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(SketchCentring.constraint(centring: [circle], on: .point(target), in: sketch, solved: solved),
                       .coincident(.point(cc), .point(target)))
        XCTAssertEqual(SketchCentring.constraint(centring: [line], on: .point(target), in: sketch, solved: solved),
                       .symmetric(.point(a), .point(b), about: .point(target)))
        XCTAssertNil(SketchCentring.constraint(centring: Set(tri), on: .point(target), in: sketch, solved: solved),
                     "a triangle has no corner opposite a corner")
    }
}

/// ROADMAP.md U13 round 4, found centring: a shape inside another is
/// picked by a point inside it -- not the one around it.
final class NestedRegionTests: XCTestCase {
    func testAPointInAnInnerShapeMeansTheInnerShape() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let c = sketch.addPoint(.zero)
        _ = sketch.addEntity(.circle(center: c, radius: 50))
        SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 10, y: 10), width: 20, height: 10)
        let solved = try SketchSolver.solve(sketch)
        let regions = try SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved)
        XCTAssertEqual(regions.count, 2)
        let inner = try XCTUnwrap(SketchProfileBuilder.region(containing: Point2(x: 20, y: 15), in: regions))
        XCTAssertEqual(SketchProfileBuilder.area(inner), 200, accuracy: 1e-6, "the rectangle")
        let outer = try XCTUnwrap(SketchProfileBuilder.region(containing: Point2(x: -20, y: 0), in: regions))
        XCTAssertGreaterThan(SketchProfileBuilder.area(outer), 7000, "the circle")
        let profile = try SketchProfileBuilder.buildProfile(sketch: sketch, solved: solved,
                                                            region: SketchRegionRef(seedPoint: Point2(x: 20, y: 15)))
        XCTAssertEqual(SketchProfileBuilder.area(profile), 200, accuracy: 1e-6, "and extruding there extrudes the rectangle")
    }
}
