import XCTest
@testable import CadKernel

final class SketchRemovalTests: XCTestCase {
    private func rectangle() -> (Sketch, [SketchEntityID]) {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let ids = SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 10, height: 5)
        return (sketch, ids)
    }

    func testRemovingOneRectangleSideKeepsTheSharedCorners() {
        var (sketch, ids) = rectangle()
        sketch.removeEntities([ids[0]])
        XCTAssertEqual(sketch.entities.count, 3)
        // Every corner is still the end of a surviving side.
        XCTAssertEqual(sketch.points.count, 4)
        // The removed side's own horizontal constraint is gone, the others stay.
        XCTAssertEqual(sketch.constraints.count, 3)
        XCTAssertFalse(sketch.constraints.values.contains(.horizontal(ids[0])))
    }

    func testRemovingEveryEntityLeavesAnEmptySketch() {
        var (sketch, ids) = rectangle()
        sketch.removeEntities(Set(ids))
        XCTAssertTrue(sketch.entities.isEmpty)
        XCTAssertTrue(sketch.points.isEmpty)
        XCTAssertTrue(sketch.constraints.isEmpty)
    }

    func testConstraintsBetweenARemovedAndASurvivingEntityAreDropped() {
        var (sketch, ids) = rectangle()
        sketch.addConstraint(.equalLength(ids[0], ids[2]))
        sketch.addConstraint(.parallel(ids[1], ids[3]))
        sketch.removeEntities([ids[0]])
        XCTAssertFalse(sketch.constraints.values.contains(.equalLength(ids[0], ids[2])))
        XCTAssertTrue(sketch.constraints.values.contains(.parallel(ids[1], ids[3])))
    }

    func testCoincidentConstraintToAnOrphanedPointIsDropped() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let a1 = sketch.addPoint(Point2(x: 0, y: 0)), a2 = sketch.addPoint(Point2(x: 10, y: 0))
        let b1 = sketch.addPoint(Point2(x: 10, y: 0)), b2 = sketch.addPoint(Point2(x: 10, y: 10))
        let first = sketch.addEntity(.line(p1: a1, p2: a2))
        let second = sketch.addEntity(.line(p1: b1, p2: b2))
        sketch.addConstraint(.coincident(.point(a2), .point(b1)))

        sketch.removeEntities([second])
        XCTAssertEqual(sketch.entities.keys.map { $0 }, [first])
        XCTAssertEqual(Set(sketch.points.keys), [a1, a2])
        XCTAssertTrue(sketch.constraints.isEmpty)
    }

    func testRemovingACircleDropsItsCentreAndRadiusConstraint() {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let c = sketch.addPoint(.zero)
        let circle = sketch.addEntity(.circle(center: c, radius: 4))
        sketch.addConstraint(.radius(circle, 4))
        sketch.removeEntities([circle])
        XCTAssertTrue(sketch.points.isEmpty)
        XCTAssertTrue(sketch.constraints.isEmpty)
    }
}
