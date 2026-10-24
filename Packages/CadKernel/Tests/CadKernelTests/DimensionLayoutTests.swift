import XCTest
@testable import CadKernel

/// ROADMAP.md Phase 6l: "if I draw a small circle the UI radius overlaps the
/// entire thing". Scale 0.1 mm/pt throughout (a 40pt label is 4mm).
final class DimensionLayoutTests: XCTestCase {
    private let s = 0.1
    private let width = DimensionLayout.labelWidthPoints(for: "R2.0")

    private func farthest(_ a: DimensionLayout.Annotation, from p: Point2) -> Double {
        a.polylines.flatMap { $0 }.map { $0.distance(to: p) }.max() ?? 0
    }

    func testLargeCircleKeepsLabelInsideOnTheRadius() {
        let c = Point2(x: 0, y: 0)
        let a = DimensionLayout.radial(center: c, radius: 20, labelWidthPoints: width, unitsPerPoint: s)
        XCTAssertEqual(a.label, Point2(x: 10, y: 0))
        XCTAssertEqual(farthest(a, from: c), 20, accuracy: 1e-9, "nothing drawn past the circle")
    }

    func testSmallCircleMovesLabelOutsideClearOfTheCircle() {
        let c = Point2(x: 0, y: 0), r = 2.0
        let a = DimensionLayout.radial(center: c, radius: r, labelWidthPoints: width, unitsPerPoint: s)
        let labelHalfWidth = width / 2 * s
        XCTAssertGreaterThan(a.label.x - labelHalfWidth, r, "the label pill must not overlap the circle")
    }

    func testArrowheadsAreScreenSizedNotFixedMillimetres() {
        let c = Point2(x: 0, y: 0)
        let near = DimensionLayout.radial(center: c, radius: 50, labelWidthPoints: width, unitsPerPoint: 0.05)
        let far = DimensionLayout.radial(center: c, radius: 50, labelWidthPoints: width, unitsPerPoint: 0.5)
        func arrowLength(_ a: DimensionLayout.Annotation) -> Double { a.polylines.last!.first!.distance(to: a.polylines.last!.last!) }
        XCTAssertEqual(arrowLength(near), DimensionLayout.arrowLengthPoints * 0.05, accuracy: 1e-9)
        XCTAssertEqual(arrowLength(far), DimensionLayout.arrowLengthPoints * 0.5, accuracy: 1e-9)
    }

    func testLongLineIsInlineWithLabelOnIt() {
        let a = Point2(x: 0, y: 0), b = Point2(x: 30, y: 0)
        let ann = DimensionLayout.linear(a: a, b: b, labelWidthPoints: width, unitsPerPoint: s)!
        XCTAssertEqual(ann.label, Point2(x: 15, y: 0))
        XCTAssertTrue(ann.polylines.contains([a, b]))
    }

    func testShortLineMovesLabelBesideItAwayFromTheShape() {
        // Bottom edge of a small square centred above it: label goes below.
        let a = Point2(x: 0, y: 0), b = Point2(x: 2, y: 0)
        let ann = DimensionLayout.linear(
            a: a, b: b, labelWidthPoints: width, unitsPerPoint: s, awayFrom: Point2(x: 1, y: 1))!
        XCTAssertLessThan(ann.label.y + DimensionLayout.labelHeightPoints / 2 * s, 0, "label clear of the line, outside the square")
        XCTAssertFalse(ann.polylines.contains([a, b]), "no inline dimension line under a label that doesn't fit")
    }

    func testDraggedOffsetIsHonouredWhenItFits() {
        let a = Point2(x: 0, y: 0), b = Point2(x: 30, y: 0)
        let ann = DimensionLayout.linear(a: a, b: b, offset: 5, alongFraction: 0.25, labelWidthPoints: width, unitsPerPoint: s)!
        XCTAssertEqual(ann.label.x, 7.5, accuracy: 1e-9)
        XCTAssertEqual(ann.label.y, 5, accuracy: 1e-9)
    }

    func testDegenerateLineHasNoAnnotation() {
        XCTAssertNil(DimensionLayout.linear(a: .zero, b: .zero, labelWidthPoints: width, unitsPerPoint: s))
    }
}
