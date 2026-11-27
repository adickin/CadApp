import XCTest
@testable import CadKernel

/// ROADMAP.md U13 round 6: lining things up middle to middle.
final class SketchAlignmentTests: XCTestCase {
    /// A fixed circle (a projected cylinder edge), a rectangle centred on it.
    private func circleAndCentredRectangle() throws -> (Sketch, centre: SketchPointID, rect: Set<SketchEntityID>) {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let centre = sketch.addPoint(.zero)
        sketch.addConstraint(.fixed(centre))
        let circle = sketch.addEntity(.circle(center: centre, radius: 20))
        sketch.addConstraint(.radius(circle, 20))
        let rect = Set(SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 3, y: 1), width: 10, height: 6))
        XCTAssertTrue(SketchAlignment.align(.shape(rect), with: .shape([circle]), axis: .centre, in: &sketch, solved: nil))
        return (sketch, centre, rect)
    }

    /// Adam: text 15 mm above the hole, lined up with it -- not centred on it.
    func testTextAboveARectangleLinedUpVertically() throws {
        var (sketch, centre, rect) = try circleAndCentredRectangle()
        let anchor = sketch.addPoint(Point2(x: 6, y: 18))
        let before = sketch.points.count
        XCTAssertTrue(SketchAlignment.align(.point(.point(anchor)), with: .shape(rect), axis: .vertical,
                                            in: &sketch, solved: try SketchSolver.solve(sketch)))
        XCTAssertEqual(sketch.points.count, before, "the rectangle's middle is the circle's centre it's centred on")
        let solved = try SketchSolver.solve(sketch)
        let a = try XCTUnwrap(solved.points[anchor]), c = try XCTUnwrap(solved.points[centre])
        XCTAssertEqual(a.x, c.x, accuracy: 1e-6, "one above the other")
        XCTAssertEqual(a.y, 18, accuracy: 1e-6, "still 18 above -- not centred")
    }

    /// A point lined up with something, then something else lined up with it.
    func testAPointLinedUpThenUsedToLineUpSomethingElse() throws {
        var (sketch, centre, _) = try circleAndCentredRectangle()
        let marker = sketch.addPoint(Point2(x: 25, y: 4))
        XCTAssertTrue(SketchAlignment.align(.point(.point(marker)), with: .point(.point(centre)), axis: .horizontal,
                                            in: &sketch, solved: try SketchSolver.solve(sketch)))
        let square = Set(SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 30, y: 10), width: 4, height: 4))
        XCTAssertTrue(SketchAlignment.align(.shape(square), with: .point(.point(marker)), axis: .centre,
                                            in: &sketch, solved: try SketchSolver.solve(sketch)))
        let solved = try SketchSolver.solve(sketch)
        let m = try XCTUnwrap(solved.points[marker])
        XCTAssertEqual(m.y, solved.points[centre]!.y, accuracy: 1e-6, "the point is level with the centre")
        let corners = square.flatMap { sketch.entities[$0]!.pointIDs }.compactMap { solved.points[$0] }
        let mid = Point2(x: (corners.map(\.x).min()! + corners.map(\.x).max()!) / 2,
                         y: (corners.map(\.y).min()! + corners.map(\.y).max()!) / 2)
        XCTAssertEqual(mid.x, m.x, accuracy: 1e-6)
        XCTAssertEqual(mid.y, m.y, accuracy: 1e-6, "the square is centred on the point")
    }

    /// A shape lined up with another shape: each gets a middle point, made
    /// once and found again after.
    func testAShapesMiddleIsMadeOnceThenReused() throws {
        var (sketch, _, rect) = try circleAndCentredRectangle()
        let other = Set(SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 30, y: -2), width: 6, height: 4))
        let before = sketch.points.count
        XCTAssertTrue(SketchAlignment.align(.shape(other), with: .shape(rect), axis: .horizontal,
                                            in: &sketch, solved: try SketchSolver.solve(sketch)))
        XCTAssertEqual(sketch.points.count, before + 1, "one middle, for the second rectangle")
        let middle = sketch.points.count
        XCTAssertNotNil(SketchAlignment.middle(of: .shape(other), in: &sketch, solved: nil))
        XCTAssertEqual(sketch.points.count, middle, "found again, not made again")
        _ = try SketchSolver.solve(sketch)
    }

    /// Nothing fixed (a sketch on the grid): what's tapped first moves, the
    /// target stays -- the solver alone moved the circle under the text.
    func testTheFirstThingMovesNotTheTarget() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let centre = sketch.addPoint(.zero)
        let circle = sketch.addEntity(.circle(center: centre, radius: 10))
        let anchor = sketch.addPoint(Point2(x: 7, y: 15))
        XCTAssertTrue(SketchAlignment.align(.point(.point(anchor)), with: .shape([circle]), axis: .vertical,
                                            in: &sketch, solved: try SketchSolver.solve(sketch)))
        let solved = try SketchSolver.solve(sketch)
        XCTAssertEqual(solved.points[centre]!.x, 0, accuracy: 1e-6, "the circle stays")
        XCTAssertEqual(solved.points[centre]!.y, 0, accuracy: 1e-6)
        XCTAssertEqual(solved.points[anchor]!.x, 0, accuracy: 1e-6, "the text comes over")
        XCTAssertEqual(solved.points[anchor]!.y, 15, accuracy: 1e-6, "keeping its height")
    }

    func testAFreeRectangleCentredOnAFreeCircleMovesOntoIt() throws {
        var sketch = Sketch(plane: .datum(BuiltInDatum.worldXY))
        let centre = sketch.addPoint(.zero)
        let circle = sketch.addEntity(.circle(center: centre, radius: 30))
        let rect = Set(SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 5, y: -15), width: 15, height: 10))
        XCTAssertTrue(SketchAlignment.align(.shape(rect), with: .shape([circle]), axis: .centre,
                                            in: &sketch, solved: try SketchSolver.solve(sketch)))
        let solved = try SketchSolver.solve(sketch)
        let corners = rect.flatMap { sketch.entities[$0]!.pointIDs }.compactMap { solved.points[$0] }
        XCTAssertEqual(solved.points[centre]!.x, 0, accuracy: 1e-6, "the circle stays")
        XCTAssertEqual((corners.map(\.x).min()! + corners.map(\.x).max()!) / 2, 0, accuracy: 1e-6)
        XCTAssertEqual((corners.map(\.y).min()! + corners.map(\.y).max()!) / 2, 0, accuracy: 1e-6)
        XCTAssertEqual(corners.map(\.x).max()! - corners.map(\.x).min()!, 15, accuracy: 1e-6, "same size")
    }
}
